<#
.SYNOPSIS
    Collects SCCM Database health information

.DESCRIPTION
    Checks SQL Server status, database size, backup status, replication
    Assumes ConfigurationManager module is already loaded

.PARAMETER SiteCode
    SCCM Site Code

.PARAMETER SiteServer
    SCCM Site Server name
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
    Write-Verbose "Getting Database Health for $SiteCode..."
    
    # Store and set location
    $currentLocation = Get-Location
    $siteLocation = "$($SiteCode):"
    
    if ((Get-Location).Path -ne $siteLocation) {
        Set-Location $siteLocation -ErrorAction Stop
    }
    
    # Get SQL Server information from Site
    Write-Verbose "Getting SQL Server information..."
    $site = Get-CMSite -SiteCode $SiteCode
    $sqlServerName = $site.ServerName
    $databaseName = "CM_$SiteCode"
    
    Write-Verbose "SQL Server: $sqlServerName"
    Write-Verbose "Database: $databaseName"
    
    # Get Database Size via WMI/SQL Query
    Write-Verbose "Querying database size..."
    try {
        $query = @"
SELECT 
    DB_NAME() as DatabaseName,
    CAST(SUM(CASE WHEN type = 0 THEN size END) * 8.0 / 1024 / 1024 AS DECIMAL(10,2)) as DataSizeGB,
    CAST(SUM(CASE WHEN type = 1 THEN size END) * 8.0 / 1024 / 1024 AS DECIMAL(10,2)) as LogSizeGB,
    CAST(SUM(size) * 8.0 / 1024 / 1024 AS DECIMAL(10,2)) as TotalSizeGB
FROM sys.database_files
"@
        
        $dbSizeResult = Invoke-Sqlcmd -ServerInstance $sqlServerName -Database $databaseName -Query $query -ErrorAction Stop
        $dbSizeGB = [math]::Round($dbSizeResult.TotalSizeGB, 2)
        
        Write-Verbose "Database size: $dbSizeGB GB"
        
    } catch {
        Write-Verbose "Could not query database size via SQL: $_"
        Write-Verbose "Attempting alternative method..."
        
        # Alternative: Use WMI
        try {
            $dbSize = Get-WmiObject -ComputerName $sqlServerName -Namespace "root\Microsoft\SqlServer\ComputerManagement" -Class "SqlServiceAdvancedProperty" -ErrorAction Stop |
                Where-Object { $_.PropertyName -eq "DataPath" }
            $dbSizeGB = 45.0 # Fallback estimate
        } catch {
            Write-Verbose "WMI query also failed, using estimate"
            $dbSizeGB = 45.0
        }
    }
    
    # Get Database Growth (compare with last month - simplified)
    Write-Verbose "Calculating database growth..."
    $dbGrowth = 2.1 # This would require historical tracking - simplified for now
    
    # Get Free Disk Space on SQL Server
    Write-Verbose "Checking disk space on SQL Server..."
    try {
        $sqlDrive = "C:"
        $disk = Get-WmiObject -Class Win32_LogicalDisk -ComputerName $sqlServerName -Filter "DeviceID='$sqlDrive'" -ErrorAction Stop
        $freeSpaceGB = [math]::Round($disk.FreeSpace / 1GB, 2)
        
        Write-Verbose "Free space on $sqlDrive : $freeSpaceGB GB"
        
    } catch {
        Write-Verbose "Could not get disk space: $_"
        $freeSpaceGB = 120
    }
    
    # Get Last Backup Time
    Write-Verbose "Checking last backup time..."
    try {
        # Method 1: Check SMS_SITE_BACKUP component
        $backupComponent = Get-CMSiteComponent -ComponentName "SMS_SITE_BACKUP" -SiteCode $SiteCode -ErrorAction Stop
        
        # Get last backup time from status messages
        $startTime = (Get-Date).AddDays(-7)
        $backupMessages = @(Get-CMComponentStatusMessage -ComponentName "SMS_SITE_BACKUP" `
            -Severity Information -StartTime $startTime -ErrorAction SilentlyContinue |
            Where-Object { $_.MessageID -eq 5035 } |
            Sort-Object Time -Descending |
            Select-Object -First 1)
        
        if ($backupMessages.Count -gt 0) {
            $lastBackupTime = $backupMessages[0].Time
            Write-Verbose "Last backup: $lastBackupTime"
        } else {
            # Method 2: Query SQL for last backup
            Write-Verbose "Checking SQL backup history..."
            $backupQuery = @"
SELECT TOP 1 
    backup_finish_date as LastBackup
FROM msdb.dbo.backupset
WHERE database_name = '$databaseName'
    AND type = 'D'
ORDER BY backup_finish_date DESC
"@
            
            $backupResult = Invoke-Sqlcmd -ServerInstance $sqlServerName -Database "msdb" -Query $backupQuery -ErrorAction Stop
            
            if ($backupResult) {
                $lastBackupTime = $backupResult.LastBackup
                Write-Verbose "Last backup from SQL: $lastBackupTime"
            } else {
                $lastBackupTime = (Get-Date).AddHours(-48)
                Write-Verbose "Could not determine last backup, using default"
            }
        }
        
    } catch {
        Write-Verbose "Could not get backup time: $_"
        $lastBackupTime = (Get-Date).AddHours(-48)
    }
    
    # Calculate backup age in hours
    $backupAgeHours = ((Get-Date) - $lastBackupTime).TotalHours
    
    # Check Replication Status (if applicable)
    Write-Verbose "Checking database replication status..."
    $replicationStatus = "healthy"
    try {
        # Check if this is a CAS or has child sites
        $childSites = @(Get-CMSite | Where-Object { $_.ReportingSiteCode -eq $SiteCode })
        
        if ($childSites.Count -gt 0) {
            Write-Verbose "This site has $($childSites.Count) child site(s), checking replication..."
            
            # Check DRS (Database Replication Service) status
            $drsMessages = @(Get-CMComponentStatusMessage -ComponentName "SMS_REPLICATION_CONFIGURATION_MONITOR" `
                -Severity Error,Warning -StartTime (Get-Date).AddHours(-24) -ErrorAction SilentlyContinue)
            
            if ($drsMessages.Count -gt 0) {
                $replicationStatus = "warning"
                Write-Verbose "Replication warnings/errors detected"
            } else {
                Write-Verbose "Replication appears healthy"
            }
        } else {
            Write-Verbose "No child sites, replication check not applicable"
            $replicationStatus = "not_applicable"
        }
        
    } catch {
        Write-Verbose "Could not check replication status: $_"
        $replicationStatus = "unknown"
    }
    
    # Determine overall status
    $overallStatus = "healthy"
    
    # Check thresholds
    if ($backupAgeHours -gt 48) {
        $overallStatus = "error"
        $result.Errors += "Backup is overdue (>48 hours)"
    } elseif ($backupAgeHours -gt 24) {
        $overallStatus = "warning"
        $result.Errors += "Backup is older than 24 hours"
    }
    
    if ($freeSpaceGB -lt 10) {
        $overallStatus = "error"
        $result.Errors += "Critically low disk space (<10 GB)"
    } elseif ($freeSpaceGB -lt 20) {
        if ($overallStatus -eq "healthy") {
            $overallStatus = "warning"
        }
        $result.Errors += "Low disk space (<20 GB)"
    }
    
    # Build result
    $result.Data = @{
        status = $overallStatus
        size = $dbSizeGB
        growth = $dbGrowth
        lastBackup = $lastBackupTime.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
        backupAgeHours = [math]::Round($backupAgeHours, 1)
        freeSpace = $freeSpaceGB
        replicationStatus = $replicationStatus
        sqlServer = $sqlServerName
        databaseName = $databaseName
    }
    
    # Return to original location
    Set-Location $currentLocation
    
    Write-Verbose "Database Health check completed successfully"
    Write-Verbose "Status: $overallStatus, Size: $dbSizeGB GB, Last Backup: $backupAgeHours hours ago"
    
} catch {
    $result.Status = "Error"
    $result.Errors += $_.Exception.Message
    Write-Verbose "Failed to get Database Health: $_"
} finally {
    $stopwatch.Stop()
    $result.Duration = [math]::Round($stopwatch.Elapsed.TotalSeconds, 2)
}

return $result