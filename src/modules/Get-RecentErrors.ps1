<#
.SYNOPSIS
    Collects recent error messages from SCCM

.DESCRIPTION
    Gets error and warning messages from last 24 hours across all components
    Assumes ConfigurationManager module is already loaded
    Compatible with SCCM 2503+

.PARAMETER SiteCode
    SCCM Site Code

.PARAMETER MaxErrors
    Maximum number of errors to return (default: 20)
#>

param(
    [Parameter(Mandatory=$true)]
    [string]$SiteCode,
    
    [Parameter(Mandatory=$false)]
    [int]$MaxErrors = 20
)

$ErrorActionPreference = "Continue"
$result = @{
    Status = "Success"
    Data = @()
    Errors = @()
    Duration = 0
}

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

try {
    Write-Verbose "Getting Recent Errors for $SiteCode (last 24 hours)..."
    
    # Store and set location
    $currentLocation = Get-Location
    $siteLocation = "$($SiteCode):"
    
    if ((Get-Location).Path -ne $siteLocation) {
        Set-Location $siteLocation -ErrorAction Stop
    }
    
    $errorsList = @()
    
    # Get error and warning messages from last 24 hours
    Write-Verbose "Querying status messages..."
    $startTime = (Get-Date).AddHours(-24)
    
    try {
        # HATA DÜZELTMESİ: Get-CMStatusMessage yerine Get-CMComponentStatusMessage kullan
        # SCCM 2503+ versiyonunda Get-CMStatusMessage kaldırıldı
        
        # Method 1: Get-CMComponentStatusMessage ile Error severity
        Write-Verbose "Getting error messages via Get-CMComponentStatusMessage..."
        $errorMessages = @(Get-CMComponentStatusMessage -Severity Error -ViewingPeriod $startTime -ErrorAction SilentlyContinue |
            Sort-Object Time -Descending |
            Select-Object -First $MaxErrors)
        
        Write-Verbose "Found $($errorMessages.Count) error message(s)"
        
        foreach ($msg in $errorMessages) {
            $errorsList += @{
                time = $msg.Time.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                component = $msg.Component
                severity = "Error"
                message = if ($msg.MessageID) { 
                    $msg.MessageID.ToString() 
                } else { 
                    "Component Error" 
                }
            }
        }
        
        # If we have less than MaxErrors, fill with warnings
        if ($errorMessages.Count -lt $MaxErrors) {
            $remainingSlots = $MaxErrors - $errorMessages.Count
            
            Write-Verbose "Getting warning messages to fill remaining slots ($remainingSlots)..."
            $warningMessages = @(Get-CMComponentStatusMessage -Severity Warning -ViewingPeriod $startTime -ErrorAction SilentlyContinue |
                Sort-Object Time -Descending |
                Select-Object -First $remainingSlots)
            
            Write-Verbose "Found $($warningMessages.Count) warning message(s)"
            
            foreach ($msg in $warningMessages) {
                $errorsList += @{
                    time = $msg.Time.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                    component = $msg.Component
                    severity = "Warning"
                    message = if ($msg.MessageID) { 
                        $msg.MessageID.ToString() 
                    } else { 
                        "Component Warning" 
                    }
                }
            }
        }
        
    } catch {
        Write-Verbose "Error querying status messages: $_"
        $result.Errors += "Could not query status messages: $($_.Exception.Message)"
    }
    
    # Alternative: Get errors from critical components if no messages found
    if ($errorsList.Count -eq 0) {
        Write-Verbose "No status messages found, checking critical components..."
        
        $criticalComponents = @(
            "SMS_EXECUTIVE",
            "SMS_DISTRIBUTION_MANAGER",
            "SMS_MP_CONTROL_MANAGER",
            "SMS_WSUS_SYNC_MANAGER",
            "SMS_SITE_COMPONENT_MANAGER",
            "SMS_DATABASE_NOTIFICATION_MONITOR"
        )
        
        foreach ($component in $criticalComponents) {
            try {
                $compErrors = @(Get-CMComponentStatusMessage `
                    -ComponentName $component `
                    -Severity Error `
                    -ViewingPeriod $startTime `
                    -ErrorAction SilentlyContinue |
                    Sort-Object Time -Descending |
                    Select-Object -First 3)
                
                foreach ($msg in $compErrors) {
                    if ($errorsList.Count -lt $MaxErrors) {
                        $errorsList += @{
                            time = $msg.Time.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                            component = $component
                            severity = "Error"
                            message = if ($msg.MessageID) { 
                                $msg.MessageID.ToString() 
                            } else { 
                                "Error in $component" 
                            }
                        }
                    }
                }
            } catch {
                Write-Verbose "Could not get errors for $component : $_"
            }
        }
    }
    
    # If still no errors found, create a placeholder
    if ($errorsList.Count -eq 0) {
        Write-Verbose "No errors or warnings found in last 24 hours"
        # Return empty array - this is actually good!
        $errorsList = @()
    }
    
    # Sort by time (most recent first)
    if ($errorsList.Count -gt 0) {
        $errorsList = $errorsList | Sort-Object { [DateTime]$_.time } -Descending
    }
    
    $result.Data = $errorsList
    
    # Return to original location
    Set-Location $currentLocation
    
    Write-Verbose "Recent Errors check completed successfully"
    Write-Verbose "Found $($errorsList.Count) error/warning message(s)"
    
} catch {
    $result.Status = "Error"
    $result.Errors += $_.Exception.Message
    Write-Verbose "Failed to get Recent Errors: $_"
} finally {
    $stopwatch.Stop()
    $result.Duration = [math]::Round($stopwatch.Elapsed.TotalSeconds, 2)
}

return $result