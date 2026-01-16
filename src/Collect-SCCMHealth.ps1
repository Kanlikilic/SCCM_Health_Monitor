<#
.SYNOPSIS
    SCCM Health Monitor - Main Data Collection Script

.DESCRIPTION
    Collects health data from SCCM infrastructure and outputs to JSON

.NOTES
    Version: 2.0
    Author: SCCM Health Monitor
    Run this script every 5 minutes via Task Scheduler
    Compatible with SCCM 2503+
#>

param(
    [string]$ConfigPath = "C:\SCCMHealthMonitor\config\config.json"
)

$ErrorActionPreference = "Continue"
$scriptStartTime = Get-Date

# Get script directory
$script:ScriptRoot = if ($PSScriptRoot) { 
    $PSScriptRoot 
} elseif ($MyInvocation.MyCommand.Path) {
    Split-Path -Parent $MyInvocation.MyCommand.Path
} else {
    "C:\SCCMHealthMonitor\src"
}

Write-Host "Script directory: $script:ScriptRoot" -ForegroundColor Cyan

# ============================================================================
# Functions
# ============================================================================

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO','WARNING','ERROR')]
        [string]$Level = 'INFO'
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logMessage = "[$timestamp] [$Level] $Message"
    
    # Console output
    switch ($Level) {
        'ERROR'   { Write-Host $logMessage -ForegroundColor Red }
        'WARNING' { Write-Host $logMessage -ForegroundColor Yellow }
        default   { Write-Host $logMessage -ForegroundColor Cyan }
    }
    
    # File output
    if ($script:config.logging.enabled) {
        try {
            $logFile = Join-Path $script:config.paths.logDirectory "collection-$(Get-Date -Format 'yyyy-MM-dd').log"
            Add-Content -Path $logFile -Value $logMessage -ErrorAction SilentlyContinue
        } catch {
            # Silently fail if log write fails
        }
    }
}

function Get-AutoSiteCode {
    try {
        # Method 1: Check if we're already in SCCM PSDrive
        $currentLocation = Get-Location
        if ($currentLocation.Path -match '^([A-Z]{3}):') {
            $siteCode = $matches[1]
            Write-Log "Site Code found from current PSDrive: $siteCode"
            return $siteCode
        }
        
        # Method 2: WMI Query
        Write-Log "Attempting to detect site code via WMI..."
        $smsProvider = Get-WmiObject -Namespace "root\sms" -Class "SMS_ProviderLocation" -ErrorAction Stop
        if ($smsProvider.SiteCode) {
            Write-Log "Site Code detected via WMI: $($smsProvider.SiteCode)"
            return $smsProvider.SiteCode
        }
        
        # Method 3: Registry (Site Server)
        Write-Log "Attempting to detect site code via Registry..."
        $regPath = "HKLM:\SOFTWARE\Microsoft\SMS\Identification"
        if (Test-Path $regPath) {
            $siteCode = (Get-ItemProperty -Path $regPath -ErrorAction Stop)."Site Code"
            if ($siteCode) {
                Write-Log "Site Code detected via Registry: $siteCode"
                return $siteCode
            }
        }
        
        # Method 4: Check existing PSDrives
        Write-Log "Checking for existing SCCM PSDrives..."
        $sccmDrives = Get-PSDrive -PSProvider CMSite -ErrorAction SilentlyContinue
        if ($sccmDrives) {
            $siteCode = $sccmDrives[0].Name
            Write-Log "Site Code found from PSDrive: $siteCode"
            return $siteCode
        }
        
        Write-Log "Could not auto-detect site code" -Level WARNING
        return $null
        
    } catch {
        Write-Log "Failed to auto-detect site code: $_" -Level WARNING
        return $null
    }
}

function Test-SCCMModule {
    try {
        # Check if ConfigurationManager module is already loaded
        if (Get-Module -Name ConfigurationManager) {
            Write-Log "ConfigurationManager module is already loaded"
            return $true
        }
        
        # Check if we already have SCCM PSDrive
        $sccmDrives = Get-PSDrive -PSProvider CMSite -ErrorAction SilentlyContinue
        if ($sccmDrives) {
            Write-Log "SCCM PSDrive already exists, module is loaded"
            return $true
        }
        
        Write-Log "Attempting to load ConfigurationManager module..."
        
        # Method 1: Try standard module import (SCCM 2509+)
        try {
            Import-Module ConfigurationManager -ErrorAction Stop
            Write-Log "ConfigurationManager module loaded via standard import"
            return $true
        } catch {
            Write-Log "Standard module import failed, trying alternative methods..." -Level WARNING
        }
        
        # Method 2: Find via SMS_ADMIN_UI_PATH environment variable
        if ($env:SMS_ADMIN_UI_PATH) {
            $modulePath = Join-Path (Split-Path $env:SMS_ADMIN_UI_PATH) "ConfigurationManager.psd1"
            if (Test-Path $modulePath) {
                Import-Module $modulePath -Force -ErrorAction Stop
                Write-Log "ConfigurationManager module loaded from: $modulePath"
                return $true
            }
        }
        
        # Method 3: Search common SCCM installation paths
        $commonPaths = @(
            "${env:ProgramFiles(x86)}\Microsoft Endpoint Manager\AdminConsole\bin\ConfigurationManager.psd1",
            "${env:ProgramFiles(x86)}\Microsoft Configuration Manager\AdminConsole\bin\ConfigurationManager.psd1",
            "C:\Program Files (x86)\Microsoft Endpoint Manager\AdminConsole\bin\ConfigurationManager.psd1",
            "C:\Program Files (x86)\Microsoft Configuration Manager\AdminConsole\bin\ConfigurationManager.psd1"
        )
        
        foreach ($path in $commonPaths) {
            if (Test-Path $path) {
                Write-Log "Found ConfigurationManager module at: $path"
                Import-Module $path -Force -ErrorAction Stop
                Write-Log "ConfigurationManager module loaded successfully"
                return $true
            }
        }
        
        Write-Log "Failed to find and load ConfigurationManager module" -Level ERROR
        return $false
        
    } catch {
        Write-Log "Failed to load SCCM module: $_" -Level ERROR
        return $false
    }
}

function Set-SCCMLocation {
    param(
        [string]$SiteCode
    )
    
    try {
        # Check if we're already in the correct location
        $currentLocation = Get-Location
        if ($currentLocation.Path -eq "$($SiteCode):") {
            Write-Log "Already at SCCM site location: $SiteCode"
            return $true
        }
        
        # Try to set location
        $siteLocation = "$($SiteCode):"
        
        if (Test-Path $siteLocation) {
            Set-Location $siteLocation -ErrorAction Stop
            Write-Log "Successfully set location to: $siteLocation"
            return $true
        } else {
            Write-Log "Site PSDrive not found: $siteLocation" -Level ERROR
            
            # Try to create PSDrive if module is loaded
            if (Get-Module -Name ConfigurationManager) {
                Write-Log "Attempting to create SCCM PSDrive..." -Level WARNING
                $siteServer = if ($script:config.siteServer -ne "localhost") {
                    $script:config.siteServer
                } else {
                    $env:COMPUTERNAME
                }
                New-PSDrive -Name $SiteCode -PSProvider CMSite -Root $siteServer -ErrorAction Stop
                Set-Location $siteLocation -ErrorAction Stop
                Write-Log "Successfully created and set location to: $siteLocation"
                return $true
            }
            
            return $false
        }
        
    } catch {
        Write-Log "Failed to set SCCM location: $_" -Level ERROR
        return $false
    }
}

function Invoke-HealthModule {
    param(
        [string]$ModuleName,
        [hashtable]$Parameters
    )
    
    try {
        $modulePath = Join-Path $script:ScriptRoot "modules\$ModuleName.ps1"
        
        if (-not (Test-Path $modulePath)) {
            Write-Log "Module not found: $modulePath" -Level ERROR
            return @{
                Status = "Error"
                Data = @{}
                Errors = @("Module file not found: $modulePath")
                Duration = 0
            }
        }
        
        Write-Log "Executing module: $ModuleName"
        $result = & $modulePath @Parameters -Verbose:$VerbosePreference
        
        Write-Log "Module $ModuleName completed in $($result.Duration)s with status: $($result.Status)"
        
        if ($result.Errors.Count -gt 0) {
            Write-Log "Module $ModuleName reported errors: $($result.Errors -join ', ')" -Level WARNING
        }
        
        return $result
        
    } catch {
        Write-Log "Failed to execute module $ModuleName : $_" -Level ERROR
        return @{
            Status = "Error"
            Data = @{}
            Errors = @($_.Exception.Message)
            Duration = 0
        }
    }
}

# ============================================================================
# Main Script
# ============================================================================

Write-Log "================================================"
Write-Log "SCCM Health Monitor - Data Collection Started"
Write-Log "================================================"

# Load Configuration
try {
    Write-Log "Loading configuration from: $ConfigPath"
    
    if (-not (Test-Path $ConfigPath)) {
        throw "Configuration file not found: $ConfigPath"
    }
    
    $script:config = Get-Content $ConfigPath -Raw | ConvertFrom-Json
    Write-Log "Configuration loaded successfully"
    
} catch {
    Write-Log "Failed to load configuration: $_" -Level ERROR
    exit 1
}

# Test SCCM Module first
if (-not (Test-SCCMModule)) {
    Write-Log "Cannot proceed without SCCM PowerShell module" -Level ERROR
    Write-Log "Please run this script from SCCM PowerShell console or ensure ConfigurationManager module is available" -Level ERROR
    exit 1
}

# Auto-detect Site Code if needed
if ($config.siteCode -eq "AUTO") {
    Write-Log "Auto-detecting SCCM Site Code..."
    $detectedSiteCode = Get-AutoSiteCode
    
    if ($detectedSiteCode) {
        $config.siteCode = $detectedSiteCode
        Write-Log "Site Code detected: $detectedSiteCode"
    } else {
        Write-Log "Failed to auto-detect Site Code. Please set it in config.json" -Level ERROR
        exit 1
    }
}

# Set location to SCCM site
if (-not (Set-SCCMLocation -SiteCode $config.siteCode)) {
    Write-Log "Failed to connect to SCCM site: $($config.siteCode)" -Level ERROR
    exit 1
}

# Store current location for modules
$script:originalLocation = Get-Location

# Initialize data collection
$collectionData = @{
    timestamp = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    overview = @{
        siteHealth = "healthy"
        clientHealthPercent = 0
        distributionPoints = @{
            total = 0
            online = 0
        }
        criticalIssues = 0
    }
    criticalAlerts = @()
}

# ============================================================================
# Site Server Health
# ============================================================================

if ($config.checks.siteServer) {
    $siteServerResult = Invoke-HealthModule -ModuleName "Get-SiteServerHealth" -Parameters @{
        SiteCode = $config.siteCode
        SiteServer = $config.siteServer
    }
    
    if ($siteServerResult.Status -eq "Success") {
        $collectionData.site = $siteServerResult.Data.site
        $collectionData.siteServer = $siteServerResult.Data
        
        # Check for critical issues
        if ($siteServerResult.Data.components.error -gt 0) {
            $collectionData.overview.criticalIssues++
            $collectionData.criticalAlerts += @{
                severity = "critical"
                message = "Site Server has $($siteServerResult.Data.components.error) component error(s)"
                component = "Site Server"
                time = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
            }
        }
    } else {
        Write-Log "Site Server Health check failed" -Level ERROR
        $collectionData.overview.siteHealth = "error"
    }
}

# ============================================================================
# Client Health
# ============================================================================

if ($config.checks.clients) {
    $clientResult = Invoke-HealthModule -ModuleName "Get-ClientHealth" -Parameters @{
        SiteCode = $config.siteCode
    }
    
    if ($clientResult.Status -eq "Success") {
        $collectionData.clients = $clientResult.Data
        $collectionData.overview.clientHealthPercent = $clientResult.Data.healthPercent
        
        # Check for critical issues
        if ($clientResult.Data.healthPercent -lt $config.thresholds.clientHealthMinimum) {
            $collectionData.overview.criticalIssues++
            $collectionData.criticalAlerts += @{
                severity = "warning"
                message = "Client health below threshold: $($clientResult.Data.healthPercent)% (minimum: $($config.thresholds.clientHealthMinimum)%)"
                component = "Client Health"
                time = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
            }
        }
    } else {
        Write-Log "Client Health check failed" -Level ERROR
    }
}

# ============================================================================
# Database Health
# ============================================================================

if ($config.checks.database) {
    $databaseResult = Invoke-HealthModule -ModuleName "Get-DatabaseHealth" -Parameters @{
        SiteCode = $config.siteCode
        SiteServer = $config.siteServer
    }
    
    if ($databaseResult.Status -eq "Success") {
        $collectionData.database = $databaseResult.Data
        
        # CRITICAL: Database Backup Age Check
        if ($databaseResult.Data.lastBackup) {
            try {
                $backupDate = [DateTime]::Parse($databaseResult.Data.lastBackup)
                $backupAgeHours = ((Get-Date) - $backupDate).TotalHours
                
                Write-Log "Database last backup: $($databaseResult.Data.lastBackup) ($([math]::Round($backupAgeHours, 1)) hours ago)"
                
                # Use config threshold
                $backupThresholdHours = $config.thresholds.backupMaxAgeHours
                
                if ($backupAgeHours -gt $backupThresholdHours) {
                    Write-Log "Database backup is older than threshold ($backupThresholdHours hours)" -Level WARNING
                    
                    # Critical alert ekle
                    $collectionData.overview.criticalIssues++
                    $collectionData.criticalAlerts += @{
                        severity = "critical"
                        message = "Database backup is $([math]::Round($backupAgeHours, 1)) hours old (threshold: $backupThresholdHours hours)"
                        component = "Database"
                        time = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                    }
                    
                    # Database status'u warning'e çek
                    if ($collectionData.database.status -eq "healthy") {
                        $collectionData.database.status = "warning"
                    }
                }
            } catch {
                Write-Log "Could not parse database backup date: $_" -Level WARNING
            }
        } else {
            Write-Log "No database backup date found" -Level WARNING
            
            # Backup bilgisi yoksa critical alert
            $collectionData.overview.criticalIssues++
            $collectionData.criticalAlerts += @{
                severity = "critical"
                message = "Database backup information not available"
                component = "Database"
                time = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
            }
        }
        
        # Check for critical issues
        if ($databaseResult.Data.status -eq "error") {
            $collectionData.overview.criticalIssues++
            foreach ($error in $databaseResult.Errors) {
                $collectionData.criticalAlerts += @{
                    severity = "critical"
                    message = $error
                    component = "Database"
                    time = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                }
            }
        }
    } else {
        Write-Log "Database Health check failed" -Level ERROR
        # Fallback to mock data
        $collectionData.database = @{
            status = "error"
            size = 0
            lastBackup = $null
            freeSpace = 0
        }
        
        # Failed health check için alert
        $collectionData.overview.criticalIssues++
        $collectionData.criticalAlerts += @{
            severity = "critical"
            message = "Database health check failed"
            component = "Database"
            time = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        }
    }
}

# ============================================================================
# Distribution Points Health
# ============================================================================

if ($config.checks.distributionPoints) {
    $dpResult = Invoke-HealthModule -ModuleName "Get-DPHealth" -Parameters @{
        SiteCode = $config.siteCode
    }
    
    if ($dpResult.Status -eq "Success") {
        $collectionData.distributionPoints = $dpResult.Data
        
        # Calculate overview stats
        $collectionData.overview.distributionPoints.total = $dpResult.Data.Count
        $collectionData.overview.distributionPoints.online = ($dpResult.Data | Where-Object { $_.status -eq "healthy" }).Count
        
        # Check for critical issues
        $offlineDPs = @($dpResult.Data | Where-Object { $_.status -eq "offline" })
        if ($offlineDPs.Count -gt 0) {
            $collectionData.overview.criticalIssues++
            foreach ($offlineDP in $offlineDPs) {
                $collectionData.criticalAlerts += @{
                    severity = "warning"
                    message = "Distribution Point offline: $($offlineDP.name)"
                    component = "Distribution Point"
                    time = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                }
            }
        }
        
        # Check for low content sync
        $lowSyncDPs = @($dpResult.Data | Where-Object { $_.contentPercent -lt $config.thresholds.dpContentSyncMinimum })
        if ($lowSyncDPs.Count -gt 0) {
            foreach ($lowSyncDP in $lowSyncDPs) {
                $collectionData.criticalAlerts += @{
                    severity = "warning"
                    message = "Low content sync on $($lowSyncDP.name): $($lowSyncDP.contentPercent)%"
                    component = "Distribution Point"
                    time = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                }
            }
        }
    } else {
        Write-Log "Distribution Point Health check failed" -Level ERROR
        $collectionData.distributionPoints = @()
    }
}

# ============================================================================
# Software Updates
# ============================================================================

if ($config.checks.softwareUpdates) {
    # Mock data for now - replace with real module later
    $collectionData.softwareUpdates = @{
        status = "healthy"
        lastSync = (Get-Date).AddHours(-2).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        syncStatus = "Successful"
    }
}

# ============================================================================
# Deployments
# ============================================================================

if ($config.checks.deployments) {
    $deploymentResult = Invoke-HealthModule -ModuleName "Get-DeploymentHealth" -Parameters @{
        SiteCode = $config.siteCode
    }
    
    if ($deploymentResult.Status -eq "Success") {
        $collectionData.deployments = $deploymentResult.Data
        
        # Check for failed deployments
        $totalFailed = $deploymentResult.Data.applications.failed + 
                       $deploymentResult.Data.packages.failed + 
                       $deploymentResult.Data.taskSequences.failed
        
        if ($totalFailed -gt 0) {
            $collectionData.criticalAlerts += @{
                severity = "warning"
                message = "Total failed deployments: $totalFailed"
                component = "Deployments"
                time = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
            }
        }
    } else {
        Write-Log "Deployment Health check failed" -Level ERROR
        $collectionData.deployments = @{
            applications = @{ active = 0; failed = 0 }
            packages = @{ active = 0; failed = 0 }
            taskSequences = @{ running = 0; failed = 0 }
        }
    }
}

# ============================================================================
# Inboxes
# ============================================================================

if ($config.checks.inboxes) {
    # Mock data for now - replace with real module later
    $collectionData.inboxes = @{
        totalFiles = 245
        oldestFileAge = 2
        backlog = $false
    }
}

# ============================================================================
# Recent Errors
# ============================================================================

if ($config.checks.recentErrors) {
    $errorsResult = Invoke-HealthModule -ModuleName "Get-RecentErrors" -Parameters @{
        SiteCode = $config.siteCode
        MaxErrors = 20
    }
    
    if ($errorsResult.Status -eq "Success") {
        $collectionData.recentErrors = $errorsResult.Data
    } else {
        Write-Log "Recent Errors check failed" -Level ERROR
        $collectionData.recentErrors = @()
    }
}

# ============================================================================
# Write Output
# ============================================================================

try {
    # Return to normal location before writing file
    Pop-Location -ErrorAction SilentlyContinue
    Set-Location C:\ -ErrorAction SilentlyContinue
    
    $outputPath = $config.paths.outputJson
    $outputDir = Split-Path $outputPath -Parent
    
    if (-not (Test-Path $outputDir)) {
        New-Item -Path $outputDir -ItemType Directory -Force | Out-Null
    }
    
    # Convert to JSON and write
    $jsonOutput = $collectionData | ConvertTo-Json -Depth 10
    Set-Content -Path $outputPath -Value $jsonOutput -Encoding UTF8
    
    Write-Log "Data written successfully to: $outputPath"
    
} catch {
    Write-Log "Failed to write output JSON: $_" -Level ERROR
    exit 1
}

# ============================================================================
# Summary
# ============================================================================

$scriptDuration = ((Get-Date) - $scriptStartTime).TotalSeconds
Write-Log "================================================"
Write-Log "Data Collection Completed in $([math]::Round($scriptDuration, 2))s"
Write-Log "Critical Issues: $($collectionData.overview.criticalIssues)"
Write-Log "Critical Alerts: $($collectionData.criticalAlerts.Count)"
Write-Log "Client Health: $($collectionData.overview.clientHealthPercent)%"
Write-Log "Distribution Points: $($collectionData.overview.distributionPoints.online)/$($collectionData.overview.distributionPoints.total)"
Write-Log "================================================"

# Return to original location if needed
if ($script:originalLocation) {
    Set-Location $script:originalLocation -ErrorAction SilentlyContinue
}

exit 0