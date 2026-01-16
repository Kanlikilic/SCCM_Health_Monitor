<#
.SYNOPSIS
    Sends email alerts for SCCM Health Monitor

.DESCRIPTION
    Reads dashboard data and sends email alerts based on configured thresholds
    Can send critical alerts, warnings, or daily summary

.PARAMETER ConfigPath
    Path to config.json file

.PARAMETER Type
    Type of email to send: Critical, Warning, or DailySummary

.PARAMETER TestMode
    Send test email to verify configuration
#>

param(
    [string]$ConfigPath = "C:\SCCMHealthMonitor\config\config.json",
    
    [ValidateSet('Critical','Warning','DailySummary','Test')]
    [string]$Type = "Critical",
    
    [switch]$TestMode
)

$ErrorActionPreference = "Continue"

# ============================================================================
# Functions
# ============================================================================

function Write-Log {
    param(
        [string]$Message,
        [string]$Level = 'INFO'
    )
    
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $logMessage = "[$timestamp] [$Level] $Message"
    Write-Host $logMessage
}

function Get-EmailBody {
    param(
        [Parameter(Mandatory=$true)]
        $Data,
        
        [Parameter(Mandatory=$true)]
        [string]$EmailType,
        
        [Parameter(Mandatory=$true)]
        $Config
    )
    
    $siteCode = $Data.site.code
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    
    # HTML Header
    $html = @"
<!DOCTYPE html>
<html>
<head>
    <meta charset="UTF-8">
    <style>
        body { font-family: 'Segoe UI', Arial, sans-serif; background: #f5f5f5; margin: 0; padding: 20px; }
        .container { max-width: 800px; margin: 0 auto; background: white; border-radius: 8px; overflow: hidden; box-shadow: 0 2px 10px rgba(0,0,0,0.1); }
        .header { background: linear-gradient(135deg, #0078d4 0%, #005a9e 100%); color: white; padding: 30px; text-align: center; }
        .header h1 { margin: 0; font-size: 28px; }
        .header p { margin: 10px 0 0 0; opacity: 0.9; }
        .content { padding: 30px; }
        .status-good { color: #10b981; font-weight: bold; }
        .status-warning { color: #f59e0b; font-weight: bold; }
        .status-critical { color: #ef4444; font-weight: bold; }
        .metric { padding: 15px; margin: 10px 0; background: #f8f9fa; border-left: 4px solid #0078d4; border-radius: 4px; }
        .metric-label { font-size: 12px; color: #666; text-transform: uppercase; margin-bottom: 5px; }
        .metric-value { font-size: 24px; font-weight: bold; }
        .alert-box { background: #fef2f2; border: 1px solid #fecaca; padding: 15px; margin: 15px 0; border-radius: 4px; border-left: 4px solid #ef4444; }
        .alert-box.warning { background: #fffbeb; border-color: #fde68a; border-left-color: #f59e0b; }
        .alert-title { font-weight: bold; margin-bottom: 8px; }
        .alert-message { color: #333; }
        .section { margin: 20px 0; }
        .section-title { font-size: 18px; font-weight: bold; color: #0078d4; margin-bottom: 15px; padding-bottom: 10px; border-bottom: 2px solid #e5e7eb; }
        .stats-grid { display: grid; grid-template-columns: repeat(2, 1fr); gap: 15px; margin: 15px 0; }
        .stat-box { background: #f8f9fa; padding: 15px; border-radius: 4px; text-align: center; }
        .stat-value { font-size: 28px; font-weight: bold; color: #0078d4; }
        .stat-label { font-size: 12px; color: #666; text-transform: uppercase; margin-top: 5px; }
        .footer { background: #f8f9fa; padding: 20px; text-align: center; color: #666; font-size: 12px; }
        .btn { display: inline-block; padding: 12px 24px; background: #0078d4; color: white; text-decoration: none; border-radius: 4px; margin: 10px 5px; }
        table { width: 100%; border-collapse: collapse; margin: 10px 0; }
        th { background: #f8f9fa; padding: 10px; text-align: left; font-size: 12px; color: #666; border-bottom: 2px solid #e5e7eb; }
        td { padding: 10px; border-bottom: 1px solid #e5e7eb; }
    </style>
</head>
<body>
    <div class="container">
"@

    # Header based on type
    if ($EmailType -eq "Critical" -or ($EmailType -eq "DailySummary" -and $Data.overview.criticalIssues -gt 0)) {
        $html += @"
        <div class="header" style="background: linear-gradient(135deg, #ef4444 0%, #dc2626 100%);">
            <h1>SCCM Health Alert</h1>
            <p>Site: $siteCode | $timestamp</p>
        </div>
"@
    } elseif ($EmailType -eq "Warning") {
        $html += @"
        <div class="header" style="background: linear-gradient(135deg, #f59e0b 0%, #d97706 100%);">
            <h1>SCCM Health Warning</h1>
            <p>Site: $siteCode | $timestamp</p>
        </div>
"@
    } else {
        $html += @"
        <div class="header">
            <h1>SCCM Daily Health Summary</h1>
            <p>Site: $siteCode | $timestamp</p>
        </div>
"@
    }

    $html += "<div class='content'>"

    # Critical Alerts Section
    if ($Data.criticalAlerts -and $Data.criticalAlerts.Count -gt 0) {
        $html += "<div class='section'>"
        $html += "<div class='section-title'>Issues Requiring Attention</div>"
        
        foreach ($alert in $Data.criticalAlerts) {
            $alertClass = if ($alert.severity -eq "critical") { "alert-box" } else { "alert-box warning" }
            $icon = if ($alert.severity -eq "critical") { "[CRITICAL]" } else { "[WARNING]" }
            
            $html += "<div class='$alertClass'>"
            $html += "<div class='alert-title'>$icon $($alert.message)</div>"
            $html += "<div class='alert-message'>Component: $($alert.component)</div>"
            $html += "</div>"
        }
        
        $html += "</div>"
    }

    # Overview Stats - Better formatted
    $html += "<div class='section'>"
    $html += "<div class='section-title'>Infrastructure Status</div>"
    
    # Site Server Status
    $siteStatusText = if ($Data.siteServer.status -eq "healthy") { "Operational" } else { "Issues Detected" }
    $siteStatusClass = if ($Data.siteServer.status -eq "healthy") { "status-good" } else { "status-critical" }
    $siteStatusIcon = if ($Data.siteServer.status -eq "healthy") { "&#x2713;" } else { "&#x2717;" }
    
    $html += @"
    <div class='metric'>
        <div class='metric-label'>Site Server Status</div>
        <div class='metric-value'><span class='$siteStatusClass'>$siteStatusIcon $siteStatusText</span></div>
    </div>
"@
    
    # Client Health
    $clientHealthMin = if ($Config.thresholds.clientHealthMinimum) { $Config.thresholds.clientHealthMinimum } else { 95 }
    $clientStatusClass = if ($Data.clients.healthPercent -ge $clientHealthMin) { "status-good" } else { "status-warning" }
    $clientStatusIcon = if ($Data.clients.healthPercent -ge $clientHealthMin) { "&#x2713;" } else { "&#x26A0;" }
    
    $html += @"
    <div class='metric'>
        <div class='metric-label'>Client Health</div>
        <div class='metric-value'>
            <span class='$clientStatusClass'>$clientStatusIcon $($Data.clients.healthPercent)%</span>
        </div>
        <div style='font-size: 13px; color: #666; margin-top: 8px;'>
            $($Data.clients.active) of $($Data.clients.total) clients active
        </div>
    </div>
"@
    
    # Distribution Points
    $dpOnline = $Data.overview.distributionPoints.online
    $dpTotal = $Data.overview.distributionPoints.total
    $dpStatusClass = if ($dpOnline -eq $dpTotal) { "status-good" } else { "status-warning" }
    $dpStatusIcon = if ($dpOnline -eq $dpTotal) { "&#x2713;" } else { "&#x26A0;" }
    $dpStatusText = if ($dpOnline -eq $dpTotal) { "All Online" } else { "Issues Detected" }
    
    $html += @"
    <div class='metric'>
        <div class='metric-label'>Distribution Points</div>
        <div class='metric-value'>
            <span class='$dpStatusClass'>$dpStatusIcon $dpOnline / $dpTotal</span>
        </div>
        <div style='font-size: 13px; color: #666; margin-top: 8px;'>$dpStatusText</div>
    </div>
"@
    
    # Database Status
    $dbStatusText = if ($Data.database.status -eq "healthy") { "Healthy" } elseif ($Data.database.status -eq "warning") { "Attention Required" } else { "Critical" }
    $dbStatusClass = if ($Data.database.status -eq "healthy") { "status-good" } elseif ($Data.database.status -eq "warning") { "status-warning" } else { "status-critical" }
    $dbStatusIcon = if ($Data.database.status -eq "healthy") { "&#x2713;" } elseif ($Data.database.status -eq "warning") { "&#x26A0;" } else { "&#x2717;" }
    
    # Calculate backup age in hours
    $backupAgeHours = 0
    if ($Data.database.lastBackup) {
        try {
            $backupDate = [DateTime]::Parse($Data.database.lastBackup)
            $backupAgeHours = [math]::Round(((Get-Date) - $backupDate).TotalHours, 1)
        } catch {
            $backupAgeHours = 0
        }
    }
    
    $dbSize = $Data.database.size
    $html += @"
    <div class='metric'>
        <div class='metric-label'>Database</div>
        <div class='metric-value'>
            <span class='$dbStatusClass'>$dbStatusIcon $dbStatusText</span>
        </div>
        <div style='font-size: 13px; color: #666; margin-top: 8px;'>
            Size: $dbSize GB | Last Backup: ${backupAgeHours}h ago
        </div>
    </div>
"@
    
    $html += "</div>"

    # Deployments Summary
    if ($Data.deployments) {
        $totalFailed = $Data.deployments.applications.failed + $Data.deployments.packages.failed + $Data.deployments.taskSequences.failed
        
        if ($totalFailed -gt 0) {
            $html += "<div class='section'>"
            $html += "<div class='section-title'>Deployment Status</div>"
            $html += @"
            <table>
                <tr><th>Type</th><th>Active</th><th>Failed</th></tr>
                <tr><td>Applications</td><td>$($Data.deployments.applications.active)</td><td class='status-warning'>$($Data.deployments.applications.failed)</td></tr>
                <tr><td>Packages</td><td>$($Data.deployments.packages.active)</td><td>$($Data.deployments.packages.failed)</td></tr>
                <tr><td>Task Sequences</td><td>$($Data.deployments.taskSequences.running)</td><td>$($Data.deployments.taskSequences.failed)</td></tr>
            </table>
"@
            $html += "</div>"
        }
    }

    # Dashboard Link
    $siteServer = $Config.siteServer
    $dashboardUrl = "http://${siteServer}/SCCMHealthMonitor"
    $html += @"
    <div class='section' style='text-align: center; margin-top: 30px;'>
        <a href='$dashboardUrl' class='btn'>View Full Dashboard</a>
    </div>
"@

    # Footer
    $html += @"
        </div>
        <div class='footer'>
            <p><strong>SCCM Health Monitor</strong> | Automated Alert System</p>
            <p>Report Generated: $timestamp</p>
            <p style='margin-top: 10px; font-size: 10px;'>This is an automated message. Please do not reply.</p>
        </div>
    </div>
</body>
</html>
"@

    return $html
}

# ============================================================================
# Main Script
# ============================================================================

Write-Log "SCCM Health Email - Starting..."

# Load Configuration
try {
    if (-not (Test-Path $ConfigPath)) {
        throw "Configuration file not found: $ConfigPath"
    }
    
    $config = Get-Content $ConfigPath -Raw | ConvertFrom-Json
    Write-Log "Configuration loaded"
    
    if (-not $config.email.enabled -and -not $TestMode) {
        Write-Log "Email is disabled in configuration. Exiting."
        exit 0
    }
    
} catch {
    Write-Log "Failed to load configuration: $_" -Level "ERROR"
    exit 1
}

# Load Dashboard Data
try {
    $dataPath = $config.paths.outputJson
    
    if (-not (Test-Path $dataPath)) {
        throw "Dashboard data file not found: $dataPath"
    }
    
    $data = Get-Content $dataPath -Raw | ConvertFrom-Json
    Write-Log "Dashboard data loaded"
    
} catch {
    Write-Log "Failed to load dashboard data: $_" -Level "ERROR"
    exit 1
}

# Determine if we should send email
$shouldSend = $false
$subject = ""

if ($TestMode) {
    $shouldSend = $true
    $subject = "[TEST] SCCM Health Monitor - Email Test"
    $Type = "DailySummary"
} else {
    switch ($Type) {
        "Critical" {
            $criticalAlerts = @($data.criticalAlerts | Where-Object { $_.severity -eq "critical" })
            if ($criticalAlerts.Count -gt 0) {
                $shouldSend = $true
                $subject = "[CRITICAL] SCCM Health Alert - Site $($data.site.code)"
            }
        }
        "Warning" {
            $warningAlerts = @($data.criticalAlerts | Where-Object { $_.severity -eq "warning" })
            if ($warningAlerts.Count -gt 0 -and $config.email.alerts.sendWarnings) {
                $shouldSend = $true
                $subject = "[WARNING] SCCM Health Alert - Site $($data.site.code)"
            }
        }
        "DailySummary" {
            if ($config.email.dailySummary.enabled) {
                if ($config.email.dailySummary.sendOnlyIfIssues) {
                    $shouldSend = $data.overview.criticalIssues -gt 0
                } else {
                    $shouldSend = $true
                }
                
                if ($shouldSend) {
                    if ($data.overview.criticalIssues -gt 0) {
                        $subject = "[ALERT] SCCM Daily Summary - $($data.overview.criticalIssues) Issue(s) - Site $($data.site.code)"
                    } else {
                        $subject = "[OK] SCCM Daily Summary - All Clear - Site $($data.site.code)"
                    }
                }
            }
        }
    }
}

if (-not $shouldSend) {
    Write-Log "No email needed for type: $Type"
    exit 0
}

# Generate Email Body
Write-Log "Generating email body..."
$emailBody = Get-EmailBody -Data $data -EmailType $Type -Config $config

# Send Email
try {
    Write-Log "Sending email: $subject"
    
    $mailParams = @{
        From       = $config.email.from
        To         = $config.email.to
        Subject    = $subject
        Body       = $emailBody
        BodyAsHtml = $true
        SmtpServer = $config.email.smtpServer
        Port       = $config.email.smtpPort
    }
    
    # Add CC if configured
    if ($config.email.cc -and $config.email.cc.Count -gt 0) {
        $mailParams.Cc = $config.email.cc
    }
    
    # Add credentials if configured
    if ($config.email.username -and $config.email.password) {
        $securePassword = ConvertTo-SecureString $config.email.password -AsPlainText -Force
        $credential = New-Object System.Management.Automation.PSCredential($config.email.username, $securePassword)
        $mailParams.Credential = $credential
    }
    
    # Add SSL if configured
    if ($config.email.useSsl) {
        $mailParams.UseSsl = $true
    }
    
    Send-MailMessage @mailParams -ErrorAction Stop
    
    Write-Log "Email sent successfully!"
    
    if ($TestMode) {
        Write-Host ""
        Write-Host "========================================================" -ForegroundColor Green
        Write-Host "  TEST EMAIL SENT SUCCESSFULLY" -ForegroundColor Green
        Write-Host "========================================================" -ForegroundColor Green
        Write-Host "  To: $($config.email.to -join ', ')" -ForegroundColor Cyan
        Write-Host "  Subject: $subject" -ForegroundColor Cyan
        Write-Host "========================================================" -ForegroundColor Green
        Write-Host ""
    }
    
} catch {
    Write-Log "Failed to send email: $_" -Level "ERROR"
    Write-Host ""
    Write-Host "========================================================" -ForegroundColor Red
    Write-Host "  EMAIL SEND FAILED" -ForegroundColor Red
    Write-Host "========================================================" -ForegroundColor Red
    Write-Host "  Error: $_" -ForegroundColor Yellow
    Write-Host ""
    Write-Host "  Please check:" -ForegroundColor White
    Write-Host "  - SMTP server address and port" -ForegroundColor Gray
    Write-Host "  - Email credentials (if required)" -ForegroundColor Gray
    Write-Host "  - Network connectivity" -ForegroundColor Gray
    Write-Host "  - Firewall settings" -ForegroundColor Gray
    Write-Host "========================================================" -ForegroundColor Red
    Write-Host ""
    exit 1
}

exit 0