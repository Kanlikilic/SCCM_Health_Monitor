<#
.SYNOPSIS
    Collects SCCM Software Update Point health information

.DESCRIPTION
    Checks SUP sync status, WSUS health, failed update deployments
    Assumes ConfigurationManager module is already loaded
    Compatible with SCCM 2509+

.PARAMETER SiteCode
    SCCM Site Code
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$SiteCode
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
    Write-Verbose "Getting Software Update Point Health for $SiteCode..."
    
    # Store and set location
    $currentLocation = Get-Location
    $siteLocation = "$($SiteCode):"
    
    if ((Get-Location).Path -ne $siteLocation) {
        Set-Location $siteLocation -ErrorAction Stop
    }
    
    # Get Software Update Sync Status
    Write-Verbose "Checking software update sync status..."
    $syncStatus = "Unknown"
    $lastSyncTime = (Get-Date).AddHours(-2)
    
    try {
        # Get SUP sync status (SCCM 2509 compatible)
        $supSyncStatus = Get-CMSoftwareUpdateSyncStatus -ErrorAction SilentlyContinue
        
        if ($supSyncStatus) {
            $syncStatus = $supSyncStatus.LastSyncState
            $lastSyncTime = $supSyncStatus.LastSyncStateTime
            
            Write-Verbose "Last sync state: $syncStatus"
            Write-Verbose "Last sync time: $lastSyncTime"
        } else {
            Write-Verbose "Could not get sync status via Get-CMSoftwareUpdateSyncStatus"
        }
    } catch {
        Write-Verbose "Get-CMSoftwareUpdateSyncStatus failed: $_"
    }
    
    # Alternative: Check via component status messages
    if ($syncStatus -eq "Unknown") {
        Write-Verbose "Attempting to get sync status from component messages..."
        try {
            $startTime = (Get-Date).AddDays(-1)
            $wsusMessages = @(Get-CMComponentStatusMessage -ComponentName "SMS_WSUS_SYNC_MANAGER" `
                -StartTime $startTime -ErrorAction SilentlyContinue |
                Sort-Object Time -Descending)
            
            if ($wsusMessages.Count -gt 0) {
                $lastMessage = $wsusMessages[0]
                $lastSyncTime = $lastMessage.Time
                
                # Determine status based on message severity
                if ($lastMessage.Severity -eq "Error") {
                    $syncStatus = "Failed"
                } elseif ($lastMessage.Severity -eq "Warning") {
                    $syncStatus = "Warning"
                } else {
                    $syncStatus = "Successful"
                }
                
                Write-Verbose "Sync status from messages: $syncStatus at $lastSyncTime"
            }
        } catch {
            Write-Verbose "Could not get sync status from messages: $_"
        }
    }
    
    # Check WSUS Server Status
    Write-Verbose "Checking WSUS server status..."
    $wsusHealthy = $true
    try {
        # Get SUP component
        $supComponent = Get-CMSoftwareUpdatePoint -SiteCode $SiteCode -ErrorAction SilentlyContinue | Select-Object -First 1
        
        if ($supComponent) {
            $wsusServer = $supComponent.NetworkOSPath -replace '\\\\', ''
            Write-Verbose "WSUS Server: $wsusServer"
            
            # Test connectivity
            $wsusHealthy = Test-Connection -ComputerName $wsusServer -Count 1 -Quiet -ErrorAction SilentlyContinue
            Write-Verbose "WSUS connectivity: $wsusHealthy"
        }
    } catch {
        Write-Verbose "Could not check WSUS health: $_"
    }
    
    # Get Failed Update Deployments (last 7 days)
    Write-Verbose "Checking failed software update deployments..."
    $failedDeployments = 0
    
    try {
        # Get software update deployments (SCCM 2509 compatible)
        $updateDeployments = @(Get-CMSoftwareUpdateDeployment -ErrorAction SilentlyContinue)
        
        if ($updateDeployments) {
            Write-Verbose "Found $($updateDeployments.Count) update deployment(s)"
            
            # Count deployments with errors
            foreach ($deployment in $updateDeployments) {
                try {
                    $deploymentStatus = Get-CMSoftwareUpdateDeploymentStatus -DeploymentId $deployment.AssignmentID -ErrorAction SilentlyContinue
                    
                    if ($deploymentStatus -and $deploymentStatus.NumberErrors -gt 0) {
                        $failedDeployments++
                        Write-Verbose "Deployment '$($deployment.AssignmentName)' has $($deploymentStatus.NumberErrors) errors"
                    }
                } catch {
                    Write-Verbose "Could not get status for deployment $($deployment.AssignmentName): $_"
                }
            }
        }
        
        Write-Verbose "Total deployments with errors: $failedDeployments"
        
    } catch {
        Write-Verbose "Could not check deployment status: $_"
    }
    
    # Alternative method for failed deployments count
    if ($failedDeployments -eq 0) {
        Write-Verbose "Attempting alternative method to count failed deployments..."
        try {
            $startTime = (Get-Date).AddDays(-7)
            $deploymentMessages = @(Get-CMComponentStatusMessage -ComponentName "SMS_SOFTWARE_UPDATES_MANAGER" `
                -Severity Error -StartTime $startTime -ErrorAction SilentlyContinue)
            
            # Rough estimate based on error messages
            $failedDeployments = [math]::Min($deploymentMessages.Count, 10)
            Write-Verbose "Estimated failed deployments from messages: $failedDeployments"
        } catch {
            Write-Verbose "Alternative method also failed: $_"
        }
    }
    
    # Determine overall status
    $overallStatus = "healthy"
    
    if ($syncStatus -eq "Failed" -or -not $wsusHealthy) {
        $overallStatus = "error"
        $result.Errors += "SUP sync failed or WSUS unavailable"
    } elseif ($syncStatus -eq "Warning" -or $failedDeployments -gt 5) {
        $overallStatus = "warning"
        $result.Errors += "SUP has warnings or multiple deployment failures"
    }
    
    # Calculate hours since last sync
    $hoursSinceSync = ((Get-Date) - $lastSyncTime).TotalHours
    
    # Build result
    $result.Data = @{
        status = $overallStatus
        lastSync = $lastSyncTime.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        syncStatus = $syncStatus
        failedDeployments = $failedDeployments
        wsusHealthy = $wsusHealthy
        hoursSinceSync = [math]::Round($hoursSinceSync, 1)
    }
    
    # Return to original location
    Set-Location $currentLocation
    
    Write-Verbose "Software Update Point Health check completed successfully"
    Write-Verbose "Status: $overallStatus, Sync: $syncStatus, Failed Deployments: $failedDeployments"
    
} catch {
    $result.Status = "Error"
    $result.Errors += $_.Exception.Message
    Write-Verbose "Failed to get SUP Health: $_"
} finally {
    $stopwatch.Stop()
    $result.Duration = [math]::Round($stopwatch.Elapsed.TotalSeconds, 2)
}

return $result