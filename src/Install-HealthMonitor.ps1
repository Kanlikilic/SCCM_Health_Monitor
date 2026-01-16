<#
.SYNOPSIS
    Installs SCCM Health Monitor scheduled tasks

.DESCRIPTION
    Creates scheduled tasks for automatic data collection
    Must be run as Administrator on SCCM Site Server

.PARAMETER InstallPath
    Installation directory (default: C:\SCCMHealthMonitor)

.PARAMETER CollectionIntervalMinutes
    How often to collect data in minutes (default: 5)

.PARAMETER DailySummaryTime
    Time to send daily summary email (format: HH:mm, default: 08:00)

.PARAMETER EnableEmail
    Enable email notifications

.PARAMETER Force
    Force reinstall without prompting

.EXAMPLE
    .\Install-HealthMonitor.ps1
    
.EXAMPLE
    .\Install-HealthMonitor.ps1 -CollectionIntervalMinutes 10 -EnableEmail

.EXAMPLE
    .\Install-HealthMonitor.ps1 -Force -DailySummaryTime "09:00"

.NOTES
    Version: 1.1
    Run this once to set up automatic monitoring
    Requires Administrator privileges
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory=$false)]
    [string]$InstallPath = "C:\SCCMHealthMonitor",
    
    [Parameter(Mandatory=$false)]
    [ValidateRange(1, 1440)]
    [int]$CollectionIntervalMinutes = 5,
    
    [Parameter(Mandatory=$false)]
    [ValidatePattern('^\d{2}:\d{2}$')]
    [string]$DailySummaryTime = "08:00",
    
    [Parameter(Mandatory=$false)]
    [switch]$EnableEmail,
    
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

function Test-IsSCCMServer {
    try {
        $smsProvider = Get-WmiObject -Namespace "root\sms" -Class "SMS_ProviderLocation" -ErrorAction Stop
        return ($null -ne $smsProvider)
    } catch {
        return $false
    }
}

# ============================================================================
# Pre-flight Checks
# ============================================================================

Write-Host ""
Write-Host "========================================================" -ForegroundColor Cyan
Write-Host "  SCCM Health Monitor - Installation" -ForegroundColor Cyan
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

# Check SCCM Server
Write-Status "Checking if this is an SCCM Site Server..."
if (-not (Test-IsSCCMServer)) {
    Write-Status "This does not appear to be an SCCM Site Server!" -Type Warning
    
    if (-not $Force) {
        $continue = Read-Host "Continue anyway? (y/n)"
        if ($continue -ne 'y') {
            Write-Status "Installation cancelled" -Type Warning
            Write-Host ""
            exit 0
        }
    } else {
        Write-Status "Continuing due to -Force parameter" -Type Info
    }
} else {
    Write-Status "SCCM Site Server detected" -Type Success
}

# Check installation path
Write-Status "Checking installation path: $InstallPath"
if (-not (Test-Path $InstallPath)) {
    Write-Status "Installation path not found!" -Type Error
    Write-Host ""
    Write-Host "Please ensure SCCM Health Monitor files are at: $InstallPath" -ForegroundColor Yellow
    Write-Host ""
    exit 1
}
Write-Status "Installation path found" -Type Success

# Check required files
Write-Status "Checking required files..."
$requiredFiles = @(
    "$InstallPath\src\Collect-SCCMHealth.ps1",
    "$InstallPath\config\config.json",
    "$InstallPath\web\index.html"
)

$missingFiles = @()
foreach ($file in $requiredFiles) {
    if (-not (Test-Path $file)) {
        $missingFiles += $file
    }
}

if ($missingFiles.Count -gt 0) {
    Write-Status "Missing required files!" -Type Error
    Write-Host ""
    foreach ($file in $missingFiles) {
        Write-Host "  - $file" -ForegroundColor Red
    }
    Write-Host ""
    exit 1
}
Write-Status "All required files present" -Type Success

Write-Host ""

# ============================================================================
# Check Existing Tasks
# ============================================================================

Write-Status "Checking for existing tasks..."

$taskName = "SCCM-HealthMonitor-DataCollection"
$existingTask = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue

if ($existingTask -and -not $Force) {
    Write-Status "Task already exists!" -Type Warning
    Write-Host ""
    Write-Host "Found existing task: $taskName" -ForegroundColor Yellow
    Write-Host "State: $($existingTask.State)" -ForegroundColor Yellow
    if ($existingTask.LastRunTime) {
        Write-Host "Last run: $($existingTask.LastRunTime)" -ForegroundColor Yellow
    }
    Write-Host ""
    
    $response = Read-Host "Do you want to recreate it? (y/n)"
    if ($response -ne 'y') {
        Write-Status "Installation cancelled" -Type Warning
        Write-Host ""
        exit 0
    }
    
    Write-Status "Removing existing task..."
    try {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
        Write-Status "Existing task removed" -Type Success
    } catch {
        Write-Status "Failed to remove existing task: $_" -Type Error
        exit 1
    }
} elseif ($existingTask -and $Force) {
    Write-Status "Removing existing task (Force mode)..."
    try {
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
        Write-Status "Existing task removed" -Type Success
    } catch {
        Write-Status "Failed to remove existing task: $_" -Type Error
        exit 1
    }
}

Write-Host ""

# ============================================================================
# Create Scheduled Tasks
# ============================================================================

Write-Status "Creating scheduled tasks..."

$tasksCreated = 0
$tasksFailed = 0

# ===== Task 1: Data Collection (Every X minutes) =====
Write-Host ""
Write-Status "Creating data collection task..."

$taskName1 = "SCCM-HealthMonitor-DataCollection"

try {
    $scriptPath = "$InstallPath\src\Collect-SCCMHealth.ps1"
    
    if (-not (Test-Path $scriptPath)) {
        throw "Collection script not found: $scriptPath"
    }
    
    $action = New-ScheduledTaskAction -Execute 'PowerShell.exe' `
        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$scriptPath`""
    
    $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) `
        -RepetitionInterval (New-TimeSpan -Minutes $CollectionIntervalMinutes)
    
    $principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" `
        -LogonType ServiceAccount -RunLevel Highest
    
    $settings = New-ScheduledTaskSettingsSet `
        -AllowStartIfOnBatteries `
        -DontStopIfGoingOnBatteries `
        -StartWhenAvailable `
        -RunOnlyIfNetworkAvailable `
        -MultipleInstances IgnoreNew `
        -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    
    Register-ScheduledTask -TaskName $taskName1 `
        -Action $action `
        -Trigger $trigger `
        -Principal $principal `
        -Settings $settings `
        -Description "SCCM Health Monitor - Collects infrastructure health data every $CollectionIntervalMinutes minutes" `
        -Force | Out-Null
    
    Write-Status "Data collection task created!" -Type Success
    Write-Host "  Interval: Every $CollectionIntervalMinutes minutes" -ForegroundColor Gray
    $tasksCreated++
    
} catch {
    Write-Status "Failed to create data collection task!" -Type Error
    Write-Host "  Error: $_" -ForegroundColor Red
    $tasksFailed++
}

# ===== Task 2: Daily Summary Email (if enabled) =====
if ($EnableEmail) {
    Write-Host ""
    Write-Status "Creating daily summary email task..."
    
    $taskName2 = "SCCM-HealthMonitor-DailySummary"
    
    try {
        $emailScript = "$InstallPath\src\Send-HealthEmail.ps1"
        
        if (-not (Test-Path $emailScript)) {
            throw "Email script not found: $emailScript"
        }
        
        $action = New-ScheduledTaskAction -Execute 'PowerShell.exe' `
            -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$emailScript`" -Type DailySummary"
        
        # Parse time (e.g., "08:00")
        try {
            $timeObj = [datetime]::ParseExact($DailySummaryTime, "HH:mm", $null)
        } catch {
            throw "Invalid time format: $DailySummaryTime (expected HH:mm)"
        }
        
        $trigger = New-ScheduledTaskTrigger -Daily -At $timeObj
        
        $principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" `
            -LogonType ServiceAccount -RunLevel Highest
        
        $settings = New-ScheduledTaskSettingsSet `
            -AllowStartIfOnBatteries `
            -DontStopIfGoingOnBatteries `
            -StartWhenAvailable `
            -RunOnlyIfNetworkAvailable `
            -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        
        Register-ScheduledTask -TaskName $taskName2 `
            -Action $action `
            -Trigger $trigger `
            -Principal $principal `
            -Settings $settings `
            -Description "SCCM Health Monitor - Sends daily summary email at $DailySummaryTime" `
            -Force | Out-Null
        
        Write-Status "Daily summary email task created!" -Type Success
        Write-Host "  Send time: $DailySummaryTime daily" -ForegroundColor Gray
        $tasksCreated++
        
    } catch {
        Write-Status "Failed to create email task!" -Type Error
        Write-Host "  Error: $_" -ForegroundColor Red
        $tasksFailed++
    }
    
    # ===== Task 3: Alert Check (Every 15 minutes) =====
    Write-Host ""
    Write-Status "Creating alert check task..."
    
    $taskName3 = "SCCM-HealthMonitor-AlertCheck"
    
    try {
        $emailScript = "$InstallPath\src\Send-HealthEmail.ps1"
        $action = New-ScheduledTaskAction -Execute 'PowerShell.exe' `
            -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$emailScript`" -Type Critical"
        
        $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) `
            -RepetitionInterval (New-TimeSpan -Minutes 15)
        
        $principal = New-ScheduledTaskPrincipal -UserId "SYSTEM" `
            -LogonType ServiceAccount -RunLevel Highest
        
        $settings = New-ScheduledTaskSettingsSet `
            -AllowStartIfOnBatteries `
            -DontStopIfGoingOnBatteries `
            -StartWhenAvailable `
            -RunOnlyIfNetworkAvailable `
            -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        
        Register-ScheduledTask -TaskName $taskName3 `
            -Action $action `
            -Trigger $trigger `
            -Principal $principal `
            -Settings $settings `
            -Description "SCCM Health Monitor - Checks for critical alerts every 15 minutes" `
            -Force | Out-Null
        
        Write-Status "Alert check task created!" -Type Success
        Write-Host "  Interval: Every 15 minutes" -ForegroundColor Gray
        $tasksCreated++
        
    } catch {
        Write-Status "Failed to create alert task!" -Type Error
        Write-Host "  Error: $_" -ForegroundColor Red
        $tasksFailed++
    }
}

Write-Host ""

# ============================================================================
# Initial Run
# ============================================================================

if ($tasksCreated -gt 0) {
    Write-Status "Performing initial data collection..."
    Write-Host ""
    
    try {
        # Run the collection script
        $scriptPath = "$InstallPath\src\Collect-SCCMHealth.ps1"
        & $scriptPath
        
        Write-Host ""
        Write-Status "Initial data collection completed!" -Type Success
        
        # Check if JSON was created
        $jsonPath = "$InstallPath\web\data\dashboard-data.json"
        if (Test-Path $jsonPath) {
            $jsonSize = (Get-Item $jsonPath).Length
            Write-Host "  Output file: $jsonPath" -ForegroundColor Gray
            Write-Host "  File size: $([math]::Round($jsonSize/1KB, 2)) KB" -ForegroundColor Gray
        } else {
            Write-Status "Warning: JSON output file not created!" -Type Warning
        }
        
    } catch {
        Write-Status "Initial collection failed!" -Type Error
        Write-Host "  Error: $_" -ForegroundColor Red
        Write-Host ""
        Write-Status "Task is still scheduled, but manual troubleshooting may be needed" -Type Warning
    }
    
    Write-Host ""
}

# ============================================================================
# Verification
# ============================================================================

Write-Status "Verifying installation..."

# Check task is registered
$taskName1 = "SCCM-HealthMonitor-DataCollection"
$verifyTask = Get-ScheduledTask -TaskName $taskName1 -ErrorAction SilentlyContinue
if ($verifyTask) {
    Write-Status "Task registered: $taskName1" -Type Success
    
    # Check task is enabled
    if ($verifyTask.State -eq "Ready" -or $verifyTask.State -eq "Running") {
        Write-Status "Task is enabled and ready (State: $($verifyTask.State))" -Type Success
    } else {
        Write-Status "Task state: $($verifyTask.State)" -Type Warning
    }
} else {
    Write-Status "Task verification failed!" -Type Error
}

# Check email tasks if enabled
if ($EnableEmail) {
    $taskName2 = "SCCM-HealthMonitor-DailySummary"
    $taskName3 = "SCCM-HealthMonitor-AlertCheck"
    
    $emailTask1 = Get-ScheduledTask -TaskName $taskName2 -ErrorAction SilentlyContinue
    $emailTask2 = Get-ScheduledTask -TaskName $taskName3 -ErrorAction SilentlyContinue
    
    if ($emailTask1) {
        Write-Status "Email task registered: $taskName2" -Type Success
    } else {
        Write-Status "Email task not found: $taskName2" -Type Warning
    }
    
    if ($emailTask2) {
        Write-Status "Email task registered: $taskName3" -Type Success
    } else {
        Write-Status "Email task not found: $taskName3" -Type Warning
    }
}

# Check output file
$jsonPath = "$InstallPath\web\data\dashboard-data.json"
if (Test-Path $jsonPath) {
    $lastWrite = (Get-Item $jsonPath).LastWriteTime
    $minutesOld = ((Get-Date) - $lastWrite).TotalMinutes
    
    if ($minutesOld -lt 5) {
        Write-Status "Output file is current (updated $([math]::Round($minutesOld, 1)) minutes ago)" -Type Success
    } else {
        Write-Status "Output file exists but may be stale (updated $([math]::Round($minutesOld, 1)) minutes ago)" -Type Warning
    }
} else {
    Write-Status "Output file not found" -Type Info
}

Write-Host ""

# ============================================================================
# Summary
# ============================================================================

Write-Host "========================================================" -ForegroundColor Green
Write-Host "  Installation Complete!" -ForegroundColor Green
Write-Host "========================================================" -ForegroundColor Green
Write-Host ""

if ($tasksCreated -gt 0) {
    Write-Host "[OK] Scheduled tasks created: $tasksCreated" -ForegroundColor Green
    Write-Host "[OK] Data collection configured (every $CollectionIntervalMinutes minutes)" -ForegroundColor Green
    if ($EnableEmail) {
        Write-Host "[OK] Email alerts configured" -ForegroundColor Green
    }
    Write-Host "[OK] Dashboard ready" -ForegroundColor Green
} else {
    Write-Host "[!] No tasks were created successfully" -ForegroundColor Yellow
}

if ($tasksFailed -gt 0) {
    Write-Host "[!] Failed to create $tasksFailed task(s)" -ForegroundColor Yellow
}

Write-Host ""
Write-Host "========================================================" -ForegroundColor Cyan
Write-Host "  Next Steps:" -ForegroundColor Cyan
Write-Host "========================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "1. Open Dashboard:" -ForegroundColor White
Write-Host "   http://localhost/SCCMHealthMonitor" -ForegroundColor Yellow
Write-Host ""

if ($EnableEmail) {
    Write-Host "2. Configure Email Settings:" -ForegroundColor White
    Write-Host "   Edit: $InstallPath\config\config.json" -ForegroundColor Yellow
    Write-Host "   Update: smtpServer, from, to addresses" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "3. Test Email:" -ForegroundColor White
    Write-Host "   & '$InstallPath\src\Send-HealthEmail.ps1' -TestMode" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "4. View Logs:" -ForegroundColor White
} else {
    Write-Host "2. Enable Email Alerts (Optional):" -ForegroundColor White
    Write-Host "   Edit: $InstallPath\config\config.json" -ForegroundColor Yellow
    Write-Host "   Set email.enabled = true" -ForegroundColor Yellow
    Write-Host "   Then run: .\Install-HealthMonitor.ps1 -EnableEmail -Force" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "3. View Logs:" -ForegroundColor White
}

Write-Host "   $InstallPath\logs\" -ForegroundColor Yellow
Write-Host ""

if ($EnableEmail) {
    Write-Host "5. Manage Tasks:" -ForegroundColor White
} else {
    Write-Host "4. Manage Tasks:" -ForegroundColor White
}
Write-Host "   taskschd.msc -> Task Scheduler Library" -ForegroundColor Yellow
Write-Host "   Look for: SCCM-HealthMonitor-*" -ForegroundColor Yellow
Write-Host ""

if ($EnableEmail) {
    Write-Host "6. Uninstall:" -ForegroundColor White
} else {
    Write-Host "5. Uninstall:" -ForegroundColor White
}
Write-Host "   & '$InstallPath\src\Uninstall-HealthMonitor.ps1'" -ForegroundColor Yellow
Write-Host ""
Write-Host "========================================================" -ForegroundColor Cyan
Write-Host ""

# Open dashboard
if ($tasksCreated -gt 0) {
    $openDashboard = Read-Host "Open dashboard now? (y/n)"
    if ($openDashboard -eq 'y') {
        try {
            Start-Process "http://localhost/SCCMHealthMonitor"
        } catch {
            Write-Status "Could not open browser: $_" -Type Warning
            Write-Host "Please manually navigate to: http://localhost/SCCMHealthMonitor" -ForegroundColor Yellow
        }
    }
}

Write-Host ""

if ($tasksCreated -gt 0 -and $tasksFailed -eq 0) {
    Write-Host "Installation completed successfully!" -ForegroundColor Green
} elseif ($tasksCreated -gt 0) {
    Write-Host "Installation completed with warnings!" -ForegroundColor Yellow
} else {
    Write-Host "Installation failed!" -ForegroundColor Red
}

Write-Host ""

# Exit with appropriate code
if ($tasksFailed -gt 0 -and $tasksCreated -eq 0) {
    exit 1
} else {
    exit 0
}