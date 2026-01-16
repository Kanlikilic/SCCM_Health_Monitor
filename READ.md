# SCCM Health Monitor

![Version](https://img.shields.io/badge/version-1.0-blue)
![SCCM](https://img.shields.io/badge/SCCM-2509%2B-green)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-blue)
![License](https://img.shields.io/badge/license-MIT-green)

**Modern, real-time health monitoring dashboard for Microsoft SCCM (System Center Configuration Manager)**

Monitor your SCCM infrastructure with a beautiful dark-mode dashboard that provides instant visibility into your environment's health status.

---

##  Features

### Real-Time Monitoring
- **Site Server Health** - Services, components, and overall site status
- **Client Health** - Active/inactive clients, inventory compliance, health percentage
- **Database Status** - Size, growth, backup status, replication health
- **Distribution Points** - Online/offline status, content sync, disk space
- **Software Updates** - SUP sync status, WSUS health, failed deployments
- **Deployments** - Applications, packages, and task sequence status
- **Inbox Monitoring** - File backlog detection and alerts
- **Error Tracking** - Recent errors and warnings from last 24 hours

### Modern Dashboard
-  Dark mode design optimized for NOC/monitoring screens
-  Grid-based layout utilizing full screen real estate
-  Auto-refresh every 60 seconds
-  Responsive design (desktop, tablet, mobile)
-  Real-time status indicators with color coding
-  Clean, professional UI with gradient accents

### Automated Alerts
-  Email notifications for critical issues
-  Daily summary reports
-  Configurable alert thresholds
-  Multiple recipients support
-  HTML-formatted email templates

### Easy Deployment
-  One-click installation script
-  Automatic IIS configuration
-  Scheduled task setup
-  JSON-based configuration
-  Comprehensive logging

---

##  Requirements

### System Requirements
- **Operating System**: Windows Server 2016 or later
- **PowerShell**: 5.1 or later
- **SCCM Version**: 2509 or later (tested on 2509)
- **IIS**: Already installed (comes with SCCM Site Server)

### Permissions
- Administrator rights on SCCM Site Server
- SCCM Full Administrator role
- Access to SCCM WMI namespace
- Access to SCCM database (read-only sufficient)

---

##  Quick Start

### 1. Download and Extract
```powershell
# Download the latest release
# Extract to C:\SCCMHealthMonitor\
```

### 2. Run Installation Wizard
```powershell
# Open PowerShell as Administrator
cd C:\SCCMHealthMonitor
.\Install.ps1
```

The installer will:
- ✅ Verify prerequisites
- ✅ Configure IIS application
- ✅ Set up scheduled tasks
- ✅ Perform initial data collection
- ✅ Open dashboard in browser

### 3. Access Dashboard
```
http://localhost/SCCMHealthMonitor
```

**That's it!** The dashboard will automatically update every 5 minutes.

---

##  Detailed Installation

### Manual Installation Steps

If you prefer manual installation or need to troubleshoot:

#### Step 1: Extract Files
```powershell
# Extract to C:\SCCMHealthMonitor\
# Final structure should be:
C:\SCCMHealthMonitor\
├── src\
│   ├── modules\
│   ├── Collect-SCCMHealth.ps1
│   ├── Send-HealthEmail.ps1
│   └── Install-HealthMonitor.ps1
├── web\
│   ├── data\
│   ├── index.html
│   ├── dashboard.css
│   └── dashboard.js
├── config\
│   └── config.json
├── Install.ps1
└── README.md
```

#### Step 2: Configure IIS
```powershell
# Import WebAdministration module
Import-Module WebAdministration

# Create IIS Application
New-WebApplication -Site "Default Web Site" -Name "SCCMHealthMonitor" `
    -PhysicalPath "C:\SCCMHealthMonitor\web"

# Set permissions
$path = "C:\SCCMHealthMonitor\web"
$acl = Get-Acl $path
$permission = "IIS_IUSRS","Read,ReadAndExecute,ListDirectory","ContainerInherit,ObjectInherit","None","Allow"
$accessRule = New-Object System.Security.AccessControl.FileSystemAccessRule $permission
$acl.SetAccessRule($accessRule)
Set-Acl $path $acl
```

#### Step 3: Create Scheduled Task
```powershell
cd C:\SCCMHealthMonitor\src
.\Install-HealthMonitor.ps1
```

---

##  Configuration

### Basic Configuration

Edit `C:\SCCMHealthMonitor\config\config.json`:

```json
{
  "siteCode": "PS1",
  "siteServer": "localhost",
  "refreshInterval": 300,
  
  "thresholds": {
    "clientHealthMinimum": 95,
    "diskSpaceMinimumGB": 20,
    "backupMaxAgeHours": 24,
    "inboxFileLimit": 1000,
    "dpContentSyncMinimum": 95
  }
}
```

### Email Alerts Configuration

To enable email alerts:

```json
{
  "email": {
    "enabled": true,
    "smtpServer": "smtp.yourcompany.com",
    "smtpPort": 25,
    "useSsl": false,
    "from": "sccm-monitor@yourcompany.com",
    "to": [
      "admin@yourcompany.com"
    ],
    
    "dailySummary": {
      "enabled": true,
      "time": "08:00"
    },
    
    "alerts": {
      "sendCritical": true,
      "sendWarnings": true
    }
  }
}
```

#### Test Email Configuration
```powershell
cd C:\SCCMHealthMonitor\src
.\Send-HealthEmail.ps1 -TestMode
```

#### Enable Email Tasks
```powershell
.\Install-HealthMonitor.ps1 -EnableEmail -Force
```

---

##  Scheduled Tasks

The installation creates these scheduled tasks:

| Task Name | Frequency | Purpose |
|-----------|-----------|---------|
| SCCM-HealthMonitor-DataCollection | Every 5 minutes | Collects health data |
| SCCM-HealthMonitor-DailySummary | Daily at 08:00 | Sends daily report |
| SCCM-HealthMonitor-AlertCheck | Every 15 minutes | Checks for critical alerts |

### Manage Tasks
```powershell
# View tasks
Get-ScheduledTask | Where-Object { $_.TaskName -like "SCCM-HealthMonitor-*" }

# Run data collection manually
cd C:\SCCMHealthMonitor\src
.\Collect-SCCMHealth.ps1 -Verbose

# Send test email
.\Send-HealthEmail.ps1 -TestMode
```

---

##  Dashboard Overview

### Main Screen Sections

1. **Overview Cards** (Top)
   - Site Server status
   - Client Health percentage
   - Distribution Points online/total
   - Critical issues count

2. **Critical Alerts** (Left)
   - Active warnings and errors
   - Requires immediate attention
   - Auto-refreshes

3. **Metrics Grid** (Center)
   - Site, Database, DPs, Clients, SUP, Deployments
   - Color-coded status indicators
   - Real-time sync status

4. **Component Status** (Right)
   - SMS service status
   - Component health
   - Running/stopped indicators

5. **Distribution Points Table** (Bottom Left)
   - DP names and status
   - Content sync percentage
   - Free disk space
   - Last sync time

6. **Client Statistics** (Bottom Center)
   - Total, active, inactive counts
   - HW/SW inventory compliance
   - Failed push installations

7. **Recent Errors** (Bottom Right)
   - Last 24 hours errors/warnings
   - Component name
   - Error messages

8. **Mini Sections** (Bottom Row)
   - Inboxes status
   - Application deployments
   - Package deployments
   - Task sequences

### Status Indicators

- 🟢 **Green**: Healthy, no action needed
- 🟡 **Yellow**: Warning, attention required
- 🔴 **Red**: Critical, immediate action needed
- ⚪ **Gray**: Unknown or offline

---

##  Logs

### Log Locations
- **Collection Logs**: `C:\SCCMHealthMonitor\logs\collection-YYYY-MM-DD.log`
- **Dashboard Data**: `C:\SCCMHealthMonitor\web\data\dashboard-data.json`

### View Recent Logs
```powershell
# View today's collection log
Get-Content "C:\SCCMHealthMonitor\logs\collection-$(Get-Date -Format 'yyyy-MM-dd').log" -Tail 50

# View JSON data
Get-Content "C:\SCCMHealthMonitor\web\data\dashboard-data.json" | ConvertFrom-Json | Format-List
```

---

## Troubleshooting

### Dashboard Not Loading

**Problem**: Browser shows 404 or blank page

**Solution**:
```powershell
# Check IIS application exists
Get-WebApplication -Site "Default Web Site" -Name "SCCMHealthMonitor"

# Verify files exist
Test-Path "C:\SCCMHealthMonitor\web\index.html"

# Check IIS is running
Get-Service -Name W3SVC
```

### No Data in Dashboard

**Problem**: Dashboard loads but shows "Loading..." or mock data

**Solution**:
```powershell
# Check JSON file exists and is recent
$json = "C:\SCCMHealthMonitor\web\data\dashboard-data.json"
if (Test-Path $json) {
    $lastWrite = (Get-Item $json).LastWriteTime
    Write-Host "Last updated: $lastWrite"
}

# Run collection manually
cd C:\SCCMHealthMonitor\src
.\Collect-SCCMHealth.ps1 -Verbose

# Check scheduled task
Get-ScheduledTask -TaskName "SCCM-HealthMonitor-DataCollection" | Get-ScheduledTaskInfo
```

### Email Not Sending

**Problem**: Email alerts not received

**Solution**:
```powershell
# Test SMTP connectivity
Test-NetConnection -ComputerName "smtp.yourcompany.com" -Port 25

# Test PowerShell email
Send-MailMessage -From "test@yourcompany.com" -To "you@yourcompany.com" `
    -Subject "Test" -Body "Test" -SmtpServer "smtp.yourcompany.com"

# Send test email via dashboard
cd C:\SCCMHealthMonitor\src
.\Send-HealthEmail.ps1 -TestMode
```

### Slow Data Collection

**Problem**: Collection takes too long (>5 minutes)

**Solution**:
- Reduce client count query complexity
- Check SCCM database performance
- Verify network connectivity to SQL Server
- Increase task execution timeout in Task Scheduler

---

## Updating

### To Update to New Version

```powershell
# 1. Backup current config
Copy-Item "C:\SCCMHealthMonitor\config\config.json" "C:\config-backup.json"

# 2. Stop scheduled tasks
Get-ScheduledTask -TaskName "SCCM-HealthMonitor-*" | Disable-ScheduledTask

# 3. Extract new files (overwrite old)

# 4. Restore config
Copy-Item "C:\config-backup.json" "C:\SCCMHealthMonitor\config\config.json"

# 5. Reinstall
cd C:\SCCMHealthMonitor
.\Install.ps1 -Force
```

---

## Uninstallation

```powershell
cd C:\SCCMHealthMonitor\src
.\Uninstall-HealthMonitor.ps1
```

This will:
- Remove all scheduled tasks
- Optionally delete log files
- Keep installation files for potential reinstall

To completely remove:
```powershell
# Remove IIS application
Remove-WebApplication -Site "Default Web Site" -Name "SCCMHealthMonitor"

# Delete files
Remove-Item "C:\SCCMHealthMonitor" -Recurse -Force
```

---

##  Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

### Development Setup
1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Test thoroughly
5. Submit a pull request

---

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

---

## Support

- **Issues**: [GitHub Issues](https://github.com/yourusername/sccm-health-monitor/issues)
- **Discussions**: [GitHub Discussions](https://github.com/yourusername/sccm-health-monitor/discussions)

---

##  Acknowledgments

- Built for SCCM administrators by SCCM administrators
- Inspired by the need for better infrastructure visibility
- Thanks to the SCCM community for feedback and testing

---

## Performance

- Data collection: ~30-60 seconds (depending on environment size)
- Dashboard load time: <1 second
- Memory usage: ~50-100 MB
- CPU usage: Minimal (<5% during collection)

---

**Made with ❤️ for the SCCM Community**