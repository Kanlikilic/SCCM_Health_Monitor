<#
.SYNOPSIS
    Uninstalls SCCM Health Monitor scheduled tasks

.DESCRIPTION
    Removes all scheduled tasks created by SCCM Health Monitor
    Does NOT delete files - only removes scheduled tasks

.PARAMETER KeepLogs
    If specified, log files will not be deleted

.PARAMETER Force
    Skip confirmation prompt

.EXAMPLE
    .\Uninstall-HealthMonitor.ps1
    
.EXAMPLE
    .\Uninstall-HealthMonitor.ps1 -KeepLogs -Force

.NOTES
    Version: 1.1
    Run this to stop automatic monitoring
    Requires Administrator privileges
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory=$false)]
    [switch]$KeepLogs,
    
    [Parameter(Mandatory=$false)]
    [switch]$Force
)

$ErrorActionPreference = "Stop"

# ============================================================================
# Functions
# ============================================================================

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
        'Warning' { '[!]' }
        'Error'   { '[X]' }
        default   { '[>]' }
    }
    
    Write-Host "$icon $Message" -ForegroundColor $color
}

function Test-IsAdmin {
    $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($currentUser)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# ============================================================================
# Pre-flight Checks
# ============================================================================

Write-Host ""
Write-Host "========================================================" -ForegroundColor Cyan
Write-Host "  SCCM Health Monitor - Uninstall" -ForegroundColor Cyan
Write-Host "========================================================" -ForegroundColor Cyan
Write-Host ""

# Check Administrator
Write-Status "Checking administrator privileges..."
if (-not (Test-IsAdmin)) {
    Write-Status "This script must be run as Administrator!" -Type Error
    Write-Host ""
    Write-Host "Please run PowerShell as Administrator and try again." -ForegroundColor Yellow
    Write-Host ""
    exit 1
}
Write-Status "Running as Administrator" -Type Success

Write-Host ""

# Confirmation
if (-not $Force) {
    Write-Host "This will remove all SCCM Health Monitor scheduled tasks." -ForegroundColor Yellow
    Write-Host "Files will NOT be deleted, only scheduled tasks will be removed." -ForegroundColor Yellow
    Write-Host ""
    $confirm = Read-Host "Continue? (y/n)"
    if ($confirm -ne 'y') {
        Write-Status "Uninstall cancelled by user" -Type Warning
        Write-Host ""
        exit 0
    }
    Write-Host ""
}

# ============================================================================
# Remove Scheduled Tasks
# ============================================================================

Write-Status "Removing scheduled tasks..."
Write-Host ""

$taskNames = @(
    "SCCM-HealthMonitor-DataCollection",
    "SCCM-HealthMonitor",
    "SCCMHealthMonitor"
)

$removed = 0
$notFound = 0

foreach ($taskName in $taskNames) {
    try {
        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        
        if ($task) {
            Write-Status "Found task: $taskName"
            
            # Stop task if running
            if ($task.State -eq "Running") {
                Write-Status "  Stopping running task..." -Type Info
                Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 1
            }
            
            # Unregister task
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
            Write-Status "  Removed task: $taskName" -Type Success
            $removed++
        } else {
            Write-Status "Task not found: $taskName" -Type Info
            $notFound++
        }
        
    } catch {
        Write-Status "Error removing task '$taskName': $_" -Type Error
    }
}

Write-Host ""

if ($removed -eq 0) {
    Write-Status "No scheduled tasks were found to remove" -Type Warning
}

# ============================================================================
# Optional: Clean Logs
# ============================================================================

if (-not $KeepLogs) {
    $logPath = "C:\SCCMHealthMonitor\logs"
    
    if (Test-Path $logPath) {
        Write-Status "Checking log files..."
        
        try {
            $logFiles = Get-ChildItem -Path $logPath -Filter "*.log" -File -ErrorAction SilentlyContinue
            
            if ($logFiles -and $logFiles.Count -gt 0) {
                $totalSize = ($logFiles | Measure-Object -Property Length -Sum).Sum
                $sizeMB = [math]::Round($totalSize / 1MB, 2)
                
                Write-Host ""
                Write-Host "Found $($logFiles.Count) log file(s) ($sizeMB MB) in: $logPath" -ForegroundColor Yellow
                
                if (-not $Force) {
                    $deleteLogs = Read-Host "Delete log files? (y/n)"
                } else {
                    $deleteLogs = 'n'
                }
                
                if ($deleteLogs -eq 'y') {
                    try {
                        Remove-Item -Path "$logPath\*.log" -Force -ErrorAction Stop
                        Write-Status "Log files deleted successfully" -Type Success
                    } catch {
                        Write-Status "Could not delete log files: $_" -Type Warning
                    }
                } else {
                    Write-Status "Log files kept" -Type Info
                }
            } else {
                Write-Status "No log files found" -Type Info
            }
        } catch {
            Write-Status "Error checking log files: $_" -Type Warning
        }
    } else {
        Write-Status "Log directory not found: $logPath" -Type Info
    }
} else {
    Write-Status "Log files will be kept (--KeepLogs specified)" -Type Info
}

Write-Host ""

# ============================================================================
# Verification
# ============================================================================

Write-Status "Verifying uninstall..."

$allRemoved = $true
foreach ($taskName in $taskNames) {
    $remainingTask = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if ($remainingTask) {
        Write-Status "Warning: Task still exists: $taskName" -Type Warning
        $allRemoved = $false
    }
}

if ($allRemoved -and $removed -gt 0) {
    Write-Status "All tasks removed successfully" -Type Success
} elseif ($removed -eq 0) {
    Write-Status "No tasks were removed (none found)" -Type Info
}

Write-Host ""

# ============================================================================
# Summary
# ============================================================================

Write-Host "========================================================" -ForegroundColor Green
Write-Host "  Uninstall Complete!" -ForegroundColor Green
Write-Host "========================================================" -ForegroundColor Green
Write-Host ""
Write-Host "[OK] Scheduled tasks removed: $removed" -ForegroundColor Green

if ($notFound -gt 0) {
    Write-Host "[!]  Tasks not found: $notFound" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "Note: Installation files have NOT been deleted." -ForegroundColor Yellow
Write-Host "Location: C:\SCCMHealthMonitor\" -ForegroundColor Yellow
Write-Host ""
Write-Host "To completely remove SCCM Health Monitor:" -ForegroundColor Cyan
Write-Host "  1. Remove IIS application (if created)" -ForegroundColor White
Write-Host "  2. Delete folder: C:\SCCMHealthMonitor\" -ForegroundColor White
Write-Host ""
Write-Host "To reinstall:" -ForegroundColor Cyan
Write-Host "  Run: C:\SCCMHealthMonitor\src\Install-HealthMonitor.ps1" -ForegroundColor White
Write-Host ""

if ($removed -gt 0) {
    Write-Host "Uninstall completed successfully!" -ForegroundColor Green
} else {
    Write-Host "Uninstall completed (no tasks found to remove)" -ForegroundColor Yellow
}

Write-Host ""