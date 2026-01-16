<#
.SYNOPSIS
    SCCM Health Monitor - Master Installer

.DESCRIPTION
    Complete installation wizard for SCCM Health Monitor
    - Checks prerequisites
    - Configures IIS
    - Sets up scheduled tasks
    - Configures email (optional)
    - Tests installation

.NOTES
    Version: 1.0
    Author: SCCM Health Monitor
    Must be run as Administrator on SCCM Site Server
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory=$false)]
    [string]$InstallPath = "C:\SCCMHealthMonitor",
    
    [Parameter(Mandatory=$false)]
    [switch]$Silent,
    
    [Parameter(Mandatory=$false)]
    [switch]$SkipIIS,
    
    [Parameter(Mandatory=$false)]
    [switch]$SkipEmail
)

$ErrorActionPreference = "Stop"
$script:InstallationErrors = @()

# ============================================================================
# Functions
# ============================================================================

function Write-Header {
    param([string]$Text)
    Write-Host ""
    Write-Host "═══════════════════════════════════════════════════════" -ForegroundColor Cyan
    Write-Host "  $Text" -ForegroundColor Cyan
    Write-Host "═══════════════════════════════════════════════════════" -ForegroundColor Cyan
    Write-Host ""
}

function Write-Status {
    param(
        [string]$Message,
        [ValidateSet('Info','Success','Warning','Error')]
        [string]$Type = 'Info'
    )
    
    $color = switch ($Type) {
        'Success' { 'Green' }
        'Warning' { 'Yellow' }
        'Error'   { 'Red' }
        default   { 'Cyan' }
    }
    
    $icon = switch ($Type) {
        'Success' { '[OK]' }
        'Warning' { '[WARN]' }
        'Error'   { '[ERROR]' }
        default   { '[INFO]' }
    }
    
    Write-Host "$icon $Message" -ForegroundColor $color
}

function Test-Administrator {
    $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($currentUser)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-SCCMServer {
    try {
        $smsProvider = Get-WmiObject -Namespace "root\sms" -Class "SMS_ProviderLocation" -ErrorAction Stop
        return @{
            IsValid = $true
            SiteCode = $smsProvider.SiteCode
            SiteServer = $env:COMPUTERNAME
        }
    } catch {
        return @{
            IsValid = $false
            SiteCode = $null
            SiteServer = $null
        }
    }
}

function Install-IISConfiguration {
    Write-Header "IIS Configuration"
    
    try {
        # Check if IIS is installed
        $iisFeature = Get-WindowsFeature -Name "Web-Server" -ErrorAction SilentlyContinue
        
        if (-not $iisFeature.Installed) {
            Write-Status "IIS is not installed!" -Type Error
            Write-Host "SCCM Site Server should have IIS installed." -ForegroundColor Yellow
            $script:InstallationErrors += "IIS not installed"
            return $false
        }
        
        Write-Status "IIS is installed" -Type Success
        
        # Import WebAdministration module
        Import-Module WebAdministration -ErrorAction Stop
        Write-Status "WebAdministration module loaded" -Type Success
        
        # Check if application already exists
        $existingApp = Get-WebApplication -Site "Default Web Site" -Name "SCCMHealthMonitor" -ErrorAction SilentlyContinue
        
        if ($existingApp) {
            Write-Status "IIS Application already exists" -Type Warning
            
            if (-not $Silent) {
                $recreate = Read-Host "Recreate IIS application? (y/n)"
                if ($recreate -eq 'y') {
                    Remove-WebApplication -Site "Default Web Site" -Name "SCCMHealthMonitor"
                    Write-Status "Existing application removed" -Type Success
                } else {
                    Write-Status "Keeping existing IIS application" -Type Info
                    return $true
                }
            }
        }
        
        # Create IIS Application
        $physicalPath = "$InstallPath\web"
        
        if (-not (Test-Path $physicalPath)) {
            Write-Status "Web directory not found: $physicalPath" -Type Error
            $script:InstallationErrors += "Web directory missing"
            return $false
        }
        
        New-WebApplication -Site "Default Web Site" -Name "SCCMHealthMonitor" `
            -PhysicalPath $physicalPath -ErrorAction Stop | Out-Null
        
        Write-Status "IIS Application created successfully!" -Type Success
        Write-Host "  URL: http://localhost/SCCMHealthMonitor" -ForegroundColor Gray
        
        # Set permissions
        Write-Status "Setting directory permissions..."
        $acl = Get-Acl $physicalPath
        $permission = "IIS_IUSRS","Read,ReadAndExecute,ListDirectory","ContainerInherit,ObjectInherit","None","Allow"
        $accessRule = New-Object System.Security.AccessControl.FileSystemAccessRule $permission
        $acl.SetAccessRule($accessRule)
        Set-Acl $physicalPath $acl
        
        Write-Status "Permissions configured" -Type Success
        
        return $true
        
    } catch {
        Write-Status "IIS configuration failed: $_" -Type Error
        $script:InstallationErrors += "IIS configuration error: $_"
        return $false
    }
}

function Update-Configuration {
    param(
        [string]$SiteCode,
        [string]$SiteServer
    )
    
    Write-Header "Configuration"
    
    try {
        $configPath = "$InstallPath\config\config.json"
        
        if (-not (Test-Path $configPath)) {
            Write-Status "Config file not found!" -Type Error
            return $false
        }
        
        $config = Get-Content $configPath -Raw | ConvertFrom-Json
        
        # Update site information
        $config.siteCode = $SiteCode
        $config.siteServer = $SiteServer
        
        # Save config
        $config | ConvertTo-Json -Depth 10 | Set-Content $configPath -Encoding UTF8
        
        Write-Status "Configuration updated" -Type Success
        Write-Host "  Site Code: $SiteCode" -ForegroundColor Gray
        Write-Host "  Site Server: $SiteServer" -ForegroundColor Gray
        
        return $true
        
    } catch {
        Write-Status "Configuration update failed: $_" -Type Error
        $script:InstallationErrors += "Config update error"
        return $false
    }
}

function Install-ScheduledTasks {
    Write-Header "Scheduled Tasks"
    
    try {
        $installScript = "$InstallPath\src\Install-HealthMonitor.ps1"
        
        if (-not (Test-Path $installScript)) {
            Write-Status "Install script not found!" -Type Error
            return $false
        }
        
        # Run the task installer
        & $installScript -InstallPath $InstallPath -CollectionIntervalMinutes 5 -Force
        
        return $true
        
    } catch {
        Write-Status "Task installation failed: $_" -Type Error
        $script:InstallationErrors += "Task installation error"
        return $false
    }
}

function Test-EmailConfiguration {
    Write-Header "Email Configuration Test"
    
    $configPath = "$InstallPath\config\config.json"
    $config = Get-Content $configPath -Raw | ConvertFrom-Json
    
    if (-not $config.email.enabled) {
        Write-Status "Email is disabled in configuration" -Type Warning
        Write-Host ""
        Write-Host "To enable email alerts:" -ForegroundColor Yellow
        Write-Host "1. Edit: $configPath" -ForegroundColor White
        Write-Host "2. Set email.enabled = true" -ForegroundColor White
        Write-Host "3. Configure SMTP settings" -ForegroundColor White
        Write-Host "4. Run: .\Install-HealthMonitor.ps1 -EnableEmail -Force" -ForegroundColor White
        Write-Host ""
        return $false
    }
    
    Write-Host "Email is enabled in configuration" -ForegroundColor Green
    Write-Host "SMTP Server: $($config.email.smtpServer)" -ForegroundColor Gray
    Write-Host "From: $($config.email.from)" -ForegroundColor Gray
    Write-Host "To: $($config.email.to -join ', ')" -ForegroundColor Gray
    Write-Host ""
    
    if (-not $Silent) {
        $testEmail = Read-Host "Send test email? (y/n)"
        
        if ($testEmail -eq 'y') {
            try {
                $emailScript = "$InstallPath\src\Send-HealthEmail.ps1"
                & $emailScript -TestMode
                Write-Status "Test email sent!" -Type Success
                return $true
            } catch {
                Write-Status "Test email failed: $_" -Type Error
                return $false
            }
        }
    }
    
    return $true
}

function Show-Summary {
    param(
        [bool]$Success,
        [string]$SiteCode,
        [string]$DashboardUrl
    )
    
    Write-Host ""
    
    if ($Success) {
        Write-Host "============================================================" -ForegroundColor Green
        Write-Host "  Installation Complete!" -ForegroundColor Green
        Write-Host "============================================================" -ForegroundColor Green
    } else {
        Write-Host "============================================================" -ForegroundColor Red
        Write-Host "  Installation Completed with Errors" -ForegroundColor Red
        Write-Host "============================================================" -ForegroundColor Red
    }
    
    Write-Host ""
    Write-Host "Dashboard URL:" -ForegroundColor Cyan
    Write-Host "   $DashboardUrl" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Installation Path:" -ForegroundColor Cyan
    Write-Host "   $InstallPath" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Logs:" -ForegroundColor Cyan
    Write-Host "   $InstallPath\logs\" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Configuration:" -ForegroundColor Cyan
    Write-Host "   $InstallPath\config\config.json" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "Task Scheduler:" -ForegroundColor Cyan
    Write-Host "   taskschd.msc -> SCCM-HealthMonitor-*" -ForegroundColor Yellow
    Write-Host ""
    
    if ($script:InstallationErrors.Count -gt 0) {
        Write-Host "Errors encountered:" -ForegroundColor Red
        foreach ($error in $script:InstallationErrors) {
            Write-Host "   - $error" -ForegroundColor Red
        }
        Write-Host ""
    }
    
    Write-Host "============================================================" -ForegroundColor Cyan
}

# ============================================================================
# Main Installation Process
# ============================================================================

Clear-Host

Write-Host ""
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host "       SCCM HEALTH MONITOR - INSTALLATION WIZARD           " -ForegroundColor Cyan
Write-Host "                    Version 1.0                             " -ForegroundColor Cyan
Write-Host "============================================================" -ForegroundColor Cyan
Write-Host ""

# ============================================================================
# Pre-flight Checks
# ============================================================================

Write-Header "Pre-flight Checks"

# Check 1: Administrator
Write-Status "Checking administrator privileges..."
if (-not (Test-Administrator)) {
    Write-Status "ERROR: Must be run as Administrator!" -Type Error
    Write-Host ""
    Write-Host "Please run PowerShell as Administrator and try again." -ForegroundColor Yellow
    exit 1
}
Write-Status "Running as Administrator" -Type Success

# Check 2: Installation Path
Write-Status "Checking installation path..."
if (-not (Test-Path $InstallPath)) {
    Write-Status "ERROR: Installation path not found: $InstallPath" -Type Error
    Write-Host ""
    Write-Host "Please extract files to $InstallPath first." -ForegroundColor Yellow
    exit 1
}
Write-Status "Installation path found" -Type Success

# Check 3: Required Files
Write-Status "Checking required files..."
$requiredFiles = @(
    "$InstallPath\src\Collect-SCCMHealth.ps1",
    "$InstallPath\config\config.json",
    "$InstallPath\web\index.html",
    "$InstallPath\web\dashboard.css",
    "$InstallPath\web\dashboard.js"
)

$missingFiles = @()
foreach ($file in $requiredFiles) {
    if (-not (Test-Path $file)) {
        $missingFiles += $file
    }
}

if ($missingFiles.Count -gt 0) {
    Write-Status "ERROR: Missing required files!" -Type Error
    foreach ($file in $missingFiles) {
        Write-Host "  - $file" -ForegroundColor Red
    }
    exit 1
}
Write-Status "All required files present" -Type Success

# Check 4: SCCM Site Server
Write-Status "Checking SCCM Site Server..."
$sccmInfo = Test-SCCMServer

if (-not $sccmInfo.IsValid) {
    Write-Status "WARNING: This does not appear to be an SCCM Site Server!" -Type Warning
    
    if (-not $Silent) {
        Write-Host ""
        $continue = Read-Host "Continue anyway? (y/n)"
        if ($continue -ne 'y') {
            Write-Host "Installation cancelled." -ForegroundColor Yellow
            exit 0
        }
    }
    
    $sccmInfo.SiteCode = "UNK"
    $sccmInfo.SiteServer = $env:COMPUTERNAME
} else {
    Write-Status "SCCM Site Server detected" -Type Success
    Write-Host "  Site Code: $($sccmInfo.SiteCode)" -ForegroundColor Gray
    Write-Host "  Server: $($sccmInfo.SiteServer)" -ForegroundColor Gray
}

Write-Host ""
Start-Sleep -Seconds 2

# ============================================================================
# Installation Steps
# ============================================================================

$installSuccess = $true

# Step 1: Update Configuration
if (Update-Configuration -SiteCode $sccmInfo.SiteCode -SiteServer $sccmInfo.SiteServer) {
    Write-Status "Configuration updated" -Type Success
} else {
    $installSuccess = $false
}

Start-Sleep -Seconds 1

# Step 2: IIS Configuration
if (-not $SkipIIS) {
    if (Install-IISConfiguration) {
        Write-Status "IIS configured" -Type Success
    } else {
        $installSuccess = $false
    }
} else {
    Write-Status "IIS configuration skipped" -Type Warning
}

Start-Sleep -Seconds 1

# Step 3: Scheduled Tasks
if (Install-ScheduledTasks) {
    Write-Status "Scheduled tasks created" -Type Success
} else {
    $installSuccess = $false
}

Start-Sleep -Seconds 1

# Step 4: Email Configuration (Optional)
if (-not $SkipEmail) {
    Test-EmailConfiguration | Out-Null
}

# ============================================================================
# Final Summary
# ============================================================================

$dashboardUrl = "http://localhost/SCCMHealthMonitor"

Show-Summary -Success $installSuccess -SiteCode $sccmInfo.SiteCode -DashboardUrl $dashboardUrl

# Open Dashboard
if ($installSuccess -and -not $Silent) {
    Write-Host ""
    $openDashboard = Read-Host "Open dashboard now? (y/n)"
    if ($openDashboard -eq 'y') {
        Start-Process $dashboardUrl
    }
}

Write-Host ""
Write-Host "Installation wizard completed!" -ForegroundColor Green
Write-Host ""

if ($installSuccess) {
    exit 0
} else {
    exit 1
}