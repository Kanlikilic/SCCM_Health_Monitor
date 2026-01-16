<#
.SYNOPSIS
    Collects SCCM Client Health information

.DESCRIPTION
    Gathers client statistics, active/inactive counts, inventory compliance
    Assumes ConfigurationManager module is already loaded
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
    Write-Verbose "Getting Client Health for $SiteCode..."
    
    # Store and set location
    $currentLocation = Get-Location
    $siteLocation = "$($SiteCode):"
    
    if ((Get-Location).Path -ne $siteLocation) {
        Set-Location $siteLocation -ErrorAction Stop
    }
    
    # Get all devices
    Write-Verbose "Querying all devices..."
    $allDevices = @(Get-CMDevice)
    $totalClients = $allDevices.Count
    
    Write-Verbose "Total devices found: $totalClients"
    
    if ($totalClients -eq 0) {
        Write-Verbose "No devices found, returning zero values"
        $result.Data = @{
            total = 0
            active = 0
            inactive = 0
            healthPercent = 0
            hwInventoryCompliance = 0
            swInventoryCompliance = 0
            failedPush = 0
        }
        return $result
    }
    
    # Active clients (last 3 days heartbeat)
    Write-Verbose "Calculating active clients (last 3 days)..."
    $threeDaysAgo = (Get-Date).AddDays(-3)
    $activeClients = @($allDevices | Where-Object { 
        $_.LastActiveTime -and $_.LastActiveTime -ge $threeDaysAgo 
    }).Count
    
    $inactiveClients = $totalClients - $activeClients
    
    Write-Verbose "Active clients: $activeClients / $totalClients"
    
    # Calculate health percentage
    $healthPercent = if ($totalClients -gt 0) {
        [math]::Round(($activeClients / $totalClients) * 100, 1)
    } else {
        0
    }
    
    # Hardware Inventory Compliance (last 7 days)
    Write-Verbose "Checking hardware inventory compliance..."
    $sevenDaysAgo = (Get-Date).AddDays(-7)
    $hwInventoryCompliant = @($allDevices | Where-Object {
        $_.LastHardwareScan -and $_.LastHardwareScan -ge $sevenDaysAgo
    }).Count
    
    $hwInventoryPercent = if ($totalClients -gt 0) {
        [math]::Round(($hwInventoryCompliant / $totalClients) * 100, 1)
    } else {
        0
    }
    
    Write-Verbose "HW Inventory compliance: $hwInventoryPercent%"
    
    # Software Inventory Compliance (last 7 days)
    Write-Verbose "Checking software inventory compliance..."
    $swInventoryCompliant = @($allDevices | Where-Object {
        $_.LastSoftwareScan -and $_.LastSoftwareScan -ge $sevenDaysAgo
    }).Count
    
    $swInventoryPercent = if ($totalClients -gt 0) {
        [math]::Round(($swInventoryCompliant / $totalClients) * 100, 1)
    } else {
        0
    }
    
    Write-Verbose "SW Inventory compliance: $swInventoryPercent%"
    
    # Failed Client Push (from Status Messages - last 24h)
    Write-Verbose "Checking failed client push installations..."
    $failedPush = 0
    try {
        $startTime = (Get-Date).AddDays(-1)
        $failedPushMessages = @(Get-CMStatusMessage -Severity Error `
            -ComponentName "SMS_CLIENT_CONFIG_MANAGER" `
            -StartTime $startTime -ErrorAction SilentlyContinue)
        $failedPush = $failedPushMessages.Count
        Write-Verbose "Failed push installations: $failedPush"
    } catch {
        Write-Verbose "Could not get failed push count: $_"
    }
    
    # Build result
    $result.Data = @{
        total = $totalClients
        active = $activeClients
        inactive = $inactiveClients
        healthPercent = $healthPercent
        hwInventoryCompliance = $hwInventoryPercent
        swInventoryCompliance = $swInventoryPercent
        failedPush = $failedPush
    }
    
    # Return to original location
    Set-Location $currentLocation
    
    Write-Verbose "Client Health check completed successfully"
    
} catch {
    $result.Status = "Error"
    $result.Errors += $_.Exception.Message
    Write-Verbose "Failed to get Client Health: $_"
} finally {
    $stopwatch.Stop()
    $result.Duration = [math]::Round($stopwatch.Elapsed.TotalSeconds, 2)
}

return $result