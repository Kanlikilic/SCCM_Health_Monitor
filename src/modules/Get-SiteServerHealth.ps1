<#
.SYNOPSIS
    Collects SCCM Site Server health information

.DESCRIPTION
    Checks site services, components, and overall site health
    Assumes ConfigurationManager module is already loaded
    Compatible with SCCM 2503+

.PARAMETER SiteCode
    SCCM Site Code

.PARAMETER SiteServer
    SCCM Site Server hostname
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$SiteCode,
    
    [Parameter(Mandatory=$true)]
    [string]$SiteServer
)

$ErrorActionPreference = "Continue"
$result = @{
    Status = "Success"
    Data = @{}
    Errors = @()
    Duration = 0
}

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

try {
    Write-Verbose "Getting Site Server Health for $SiteCode..."
    
    # Store and set location
    $currentLocation = Get-Location
    $siteLocation = "$($SiteCode):"
    
    if ((Get-Location).Path -ne $siteLocation) {
        Set-Location $siteLocation -ErrorAction Stop
    }
    
    # ============================================================================
    # 1. Get Site Information
    # ============================================================================
    Write-Verbose "Getting site information..."
    $site = Get-CMSite -SiteCode $SiteCode -ErrorAction Stop
    
    # EDIT-1: Version Parse with Build Number Mapping
    $fullVersion = $site.Version
    $friendlyVersion = $fullVersion
    
    try {
        # SCCM version format: 5.00.BUILD.MINOR
        # Build number determines marketing version
        if ($fullVersion -match '5\.00\.(\d+)\.') {
            $buildNumber = [int]$matches[1]
            
            # Build to Marketing Version mapping
            $versionMap = @{
                9141 = "2509"
                9136 = "2507"
                9106 = "2503"
                9088 = "2412"
                9078 = "2411"
                9068 = "2410"
                9058 = "2409"
                9049 = "2407"
                9040 = "2403"
                9036 = "2309"
                9022 = "2303"
                9012 = "2211"
                9008 = "2207"
            }
            
            # Check exact match first
            if ($versionMap.ContainsKey($buildNumber)) {
                $friendlyVersion = $versionMap[$buildNumber]
                Write-Verbose "Build $buildNumber mapped to: $friendlyVersion"
            } else {
                # Try to find closest match
                $closestBuild = $versionMap.Keys | Where-Object { $_ -le $buildNumber } | 
                    Sort-Object -Descending | Select-Object -First 1
                
                if ($closestBuild) {
                    $friendlyVersion = $versionMap[$closestBuild] + " (Build $buildNumber)"
                    Write-Verbose "Approximate mapping: $friendlyVersion"
                } else {
                    $friendlyVersion = "Build $buildNumber"
                    Write-Verbose "Unknown build, showing as: $friendlyVersion"
                }
            }
        }
    } catch {
        Write-Verbose "Error parsing version: $_"
        $friendlyVersion = $fullVersion
    }
    
    Write-Verbose "Version: $fullVersion -> Display: $friendlyVersion"
    
    # ============================================================================
    # 2. Get SMS Services
    # ============================================================================
    Write-Verbose "Checking SMS services..."
    $services = Get-Service -ComputerName $SiteServer -Name "SMS_*" -ErrorAction SilentlyContinue
    
    $servicesData = @()
    foreach ($service in $services) {
        $servicesData += @{
            name = $service.Name
            status = if ($service.Status -eq 'Running') { 'running' } else { 'stopped' }
            displayName = $service.DisplayName
        }
    }
    
    Write-Verbose "Found $($servicesData.Count) SMS services"
    
    # ============================================================================
    # EDIT-2: Critical Components List (Expanded & Organized)
    # ============================================================================
    Write-Verbose "Defining critical components to monitor..."
    
    # Critical components to monitor (expanded list)
    $criticalComponents = @(
        # Core System
        "SMS_EXECUTIVE",
        "SMS_SITE_COMPONENT_MANAGER",
        "SMS_SITE_CONTROL_MANAGER",
        "SMS_DATABASE_NOTIFICATION_MONITOR",
        
        # Backup & Recovery
        "SMS_SITE_BACKUP",
        "SMS_SITE_SQL_BACKUP*",  # Wildcard for site-specific
        "SMS_SITE_VSS_WRITER",
        
        # Management Point
        "SMS_MP_CONTROL_MANAGER",
        "SMS_MP_FILE_DISPATCH_MANAGER",
        "SMS_MP_DEVICE_MANAGER",
        
        # Distribution
        "SMS_DISTRIBUTION_MANAGER",
        "SMS_PACKAGE_TRANSFER_MANAGER",
        "SMS_DESPOOLER",
        
        # Client Management
        "SMS_CLIENT_CONFIG_MANAGER",
        "SMS_CLIENT_HEALTH",
        "SMS_POLICY_PROVIDER",
        
        # Discovery Methods
        "SMS_AD_SYSTEM_DISCOVERY_AGENT",
        "SMS_AD_USER_DISCOVERY_AGENT",
        "SMS_AD_SECURITY_GROUP_DISCOVERY_AGENT",
        "SMS_NETWORK_DISCOVERY",
        "SMS_DISCOVERY_DATA_MANAGER",
        
        # Inventory
        "SMS_INVENTORY_PROCESSOR",
        "SMS_INVENTORY_DATA_LOADER",
        "SMS_SOFTWARE_INVENTORY_PROCESSOR",
        
        # Software Updates
        "SMS_WSUS_SYNC_MANAGER",
        "SMS_WSUS_CONTROL_MANAGER",
        "SMS_WSUS_CONFIGURATION_MANAGER",
        
        # Collections & Deployments
        "SMS_COLLECTION_EVALUATOR",
        "SMS_OFFER_MANAGER",
        "SMS_SCHEDULER",
        
        # Status & Monitoring
        "SMS_STATUS_MANAGER",
        "SMS_STATE_SYSTEM",
        "SMS_COMPONENT_MONITOR",
        
        # Hierarchy & Replication
        "SMS_HIERARCHY_MANAGER",
        "SMS_REPLICATION_MANAGER",
        "SMS_REPLICATION_CONFIGURATION_MONITOR",
        "SMS_OBJECT_REPLICATION_MANAGER",
        
        # Inbox Management
        "SMS_INBOX_MONITOR",
        "SMS_INBOX_MANAGER",
        "SMS_OUTBOX_MONITOR",
        
        # Cloud & Modern Management
        "SMS_CLOUDCONNECTION",
        "SMS_CLOUD_SERVICES_MANAGER",
        "SMS_DMP_DOWNLOADER",
        "SMS_DMP_UPLOADER",
        
        # Alerts & Notifications
        "SMS_NOTIFICATION_SERVER",
        "SMS_ALERT_NOTIFICATION",
        
        # Reporting
        "SMS_SRS_REPORTING_POINT",
        
        # Additional Critical
        "SMS_LAN_SENDER",
        "SMS_SOFTWARE_METERING_PROCESSOR",
        "SMS_AI_UPDATE_SERVICE_POINT",
        "SMS_REPORTING_POINT",
        "SMS_CLOUD_PROXYCONNECTOR"
    )
    
    # ============================================================================
    # EDIT-3: Component Filtering with WMI Query
    # ============================================================================
    Write-Verbose "Getting critical components..."
    
    $componentNames = @()
    
    try {
        # Get component status from WMI
        $namespace = "root\SMS\site_$SiteCode"
        
        $allComponents = Get-WmiObject -Namespace $namespace -Class SMS_ComponentSummarizer -ErrorAction Stop
        
        if ($allComponents) {
            Write-Verbose "Found $($allComponents.Count) total component records"
            
            # Get unique component names
            $uniqueComponents = $allComponents | 
                Select-Object -ExpandProperty ComponentName -Unique | 
                Sort-Object
            
            Write-Verbose "Unique components: $($uniqueComponents.Count)"
            
            # Filter to critical components only
            foreach ($component in $uniqueComponents) {
                foreach ($critical in $criticalComponents) {
                    if ($critical -like "*`*") {
                        # Wildcard match (e.g., SMS_SITE_SQL_BACKUP*)
                        if ($component -like $critical) {
                            $componentNames += $component
                            break
                        }
                    } else {
                        # Exact match
                        if ($component -eq $critical) {
                            $componentNames += $component
                            break
                        }
                    }
                }
            }
            
            Write-Verbose "Filtered to $($componentNames.Count) critical components"
            
        } else {
            throw "No components found"
        }
        
    } catch {
        Write-Verbose "WMI query failed: $_"
        # Fallback to minimal list
        $componentNames = @(
            "SMS_EXECUTIVE",
            "SMS_SITE_COMPONENT_MANAGER",
            "SMS_DISTRIBUTION_MANAGER",
            "SMS_MP_CONTROL_MANAGER",
            "SMS_WSUS_SYNC_MANAGER",
            "SMS_DATABASE_NOTIFICATION_MONITOR"
        )
    }
    
    Write-Verbose "Components to check: $($componentNames.Count)"
    
    # ============================================================================
    # EDIT-4: Component Details Loop with Status Messages
    # ============================================================================
    Write-Verbose "Checking component status messages..."
    
    $componentDetails = @()
    $errorCount = 0
    $warningCount = 0
    
    foreach ($compName in $componentNames) {
        try {
            # Get component status messages from last 24 hours
            # DÜZELTME: -StartTime yerine -ViewingPeriod kullan (SCCM 2503+)
            $startTime = (Get-Date).AddDays(-1)
            
            $errors = @(Get-CMComponentStatusMessage -ComponentName $compName `
                -Severity Error -ViewingPeriod $startTime -ErrorAction SilentlyContinue)
            
            $warnings = @(Get-CMComponentStatusMessage -ComponentName $compName `
                -Severity Warning -ViewingPeriod $startTime -ErrorAction SilentlyContinue)
            
            $status = "healthy"
            if ($errors.Count -gt 0) {
                $status = "error"
                $errorCount++
            } elseif ($warnings.Count -gt 0) {
                $status = "warning"
                $warningCount++
            }
            
            $componentDetails += @{
                name = $compName
                status = $status
                errors = $errors.Count
                warnings = $warnings.Count
            }
            
        } catch {
            Write-Verbose "Could not get status for component $compName : $_"
        }
    }
    
    # Sort: Errors first, then warnings, then healthy
    $componentDetails = $componentDetails | Sort-Object @{
        Expression = {
            switch ($_.status) {
                'error' { 1 }
                'warning' { 2 }
                'healthy' { 3 }
            }
        }
    }, name
    
    Write-Verbose "Component summary: $($componentDetails.Count) total, $errorCount errors, $warningCount warnings"
    
    # Calculate totals
    $totalComponents = $componentDetails.Count
    $healthyComponents = $totalComponents - $errorCount - $warningCount
    
    # ============================================================================
    # Determine Overall Status
    # ============================================================================
    $overallStatus = "healthy"
    if ($errorCount -gt 0) {
        $overallStatus = "error"
    } elseif ($warningCount -gt 0 -or ($servicesData | Where-Object { $_.status -eq 'stopped' })) {
        $overallStatus = "warning"
    }
    
    Write-Verbose "Overall status: $overallStatus"
    
    # ============================================================================
    # Build Result
    # ============================================================================
    $result.Data = @{
        status = $overallStatus
        site = @{
            code = $site.SiteCode
            name = $site.SiteName
            version = $friendlyVersion
            fullVersion = $fullVersion
            buildNumber = if ($fullVersion -match '5\.00\.(\d+)\.') { $matches[1] } else { "" }
            status = if ($errorCount -eq 0) { "healthy" } else { "error" }
        }
        services = $servicesData
        components = @{
            total = $totalComponents
            healthy = $healthyComponents
            warning = $warningCount
            error = $errorCount
            details = $componentDetails
        }
    }
    
    # Return to original location
    Set-Location $currentLocation
    
    Write-Verbose "Site Server Health check completed successfully"
    Write-Verbose "Summary: Status=$overallStatus, Components=$totalComponents ($healthyComponents healthy, $warningCount warning, $errorCount error)"
    
} catch {
    $result.Status = "Error"
    $result.Errors += $_.Exception.Message
    Write-Verbose "Failed to get Site Server Health: $_"
} finally {
    $stopwatch.Stop()
    $result.Duration = [math]::Round($stopwatch.Elapsed.TotalSeconds, 2)
}

return $result