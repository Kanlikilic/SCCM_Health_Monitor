// SCCM Operations Dashboard JavaScript

let autoRefreshInterval = null;
let countdownInterval = null;
let clockInterval = null;
let refreshIntervalSeconds = 60;
let countdownSeconds = refreshIntervalSeconds;
let currentData = null;

// Initialize
document.addEventListener('DOMContentLoaded', function() {
    console.log('SCCM Operations Dashboard initialized');
    updateClock();
    startClock();
    loadData();
    startAutoRefresh();
});

// Update clock
function updateClock() {
    const now = new Date();
    const timeString = now.toLocaleTimeString('en-US', { 
        hour12: false,
        hour: '2-digit',
        minute: '2-digit',
        second: '2-digit'
    });
    document.getElementById('currentTime').textContent = timeString;
}

function startClock() {
    clockInterval = setInterval(updateClock, 1000);
}

// Load data
async function loadData() {
    try {
        const response = await fetch('data/dashboard-data.json?t=' + new Date().getTime());
        
        if (!response.ok) {
            throw new Error('Failed to fetch data');
        }
        
        const data = await response.json();
        updateDashboard(data);
        
    } catch (error) {
        console.error('Error loading data:', error);
        showError();
    }
}

// Update dashboard
function updateDashboard(data) {
    currentData = data; // Store for modals
    updateSiteInfo(data.site);
    updateSystemStatus(data.overview);
    updateMetrics(data);
    updateCriticalAlerts(data.criticalAlerts);
    updateComponents(data.siteServer);
    updateDistributionPoints(data.distributionPoints);
    updateClientStats(data.clients);
    updateRecentErrors(data.recentErrors);
    updateMiniSections(data);
    updateLastUpdate(data.timestamp);
}

// Update site info
function updateSiteInfo(site) {
    document.getElementById('siteCode').textContent = site.code;
    const displayVersion = site.version || '...';
    document.getElementById('siteVersion').textContent = displayVersion;
}

// Update system status
function updateSystemStatus(overview) {
    const statusElement = document.getElementById('systemStatus');
    const statusDot = document.getElementById('statusDot');
    
    if (overview.criticalIssues > 0) {
        statusElement.textContent = 'DEGRADED';
        statusDot.style.background = 'var(--warning)';
        statusDot.style.boxShadow = '0 0 10px var(--warning)';
    } else {
        statusElement.textContent = 'OPERATIONAL';
        statusDot.style.background = 'var(--success)';
        statusDot.style.boxShadow = '0 0 10px var(--success)';
    }
}

// Update metrics cards
function updateMetrics(data) {
    // Site Server
    const siteHealthy = data.siteServer.components.error === 0;
    updateMetricCard('siteStatus', siteHealthy ? 'HEALTHY' : 'ERROR', siteHealthy);
    document.getElementById('componentsStatus').textContent = 
        `${data.siteServer.components.healthy}/${data.siteServer.components.total} Components`;
    
    // Database
    const dbHealthy = data.database.status === 'healthy';
    updateMetricCard('dbStatus', dbHealthy ? 'HEALTHY' : 'WARNING', dbHealthy);
    document.getElementById('dbSize').textContent = `${data.database.size} GB`;
    const backupHours = Math.floor((new Date() - new Date(data.database.lastBackup)) / 3600000);
    document.getElementById('lastBackup').textContent = `${backupHours} hrs ago`;
    
    // Distribution Points
    const dpOnline = data.distributionPoints.filter(dp => dp.status === 'healthy').length;
    const dpTotal = data.distributionPoints.length;
    const dpHealthy = dpOnline === dpTotal;
    updateMetricCard('dpStatus', `${dpOnline}/${dpTotal}`, dpHealthy);
    document.getElementById('dpCount').textContent = `${dpOnline}/${dpTotal}`;
    const avgSync = Math.floor(data.distributionPoints.reduce((sum, dp) => sum + dp.contentPercent, 0) / dpTotal);
    document.getElementById('dpSync').textContent = `Sync: ${avgSync}%`;
    
    // Clients
    const clientHealthy = data.clients.healthPercent >= 95;
    updateMetricCard('clientStatus', `${data.clients.healthPercent}%`, clientHealthy);
    document.getElementById('clientHealth').textContent = `${data.clients.healthPercent}%`;
    document.getElementById('clientCount').textContent = 
        `${data.clients.active.toLocaleString()} / ${data.clients.total.toLocaleString()}`;
    
    // Software Updates
    const supHealthy = data.softwareUpdates.status === 'healthy';
    updateMetricCard('supStatus', 'SYNCED', supHealthy);
    const supHours = Math.floor((new Date() - new Date(data.softwareUpdates.lastSync)) / 3600000);
    document.getElementById('supLastSync').textContent = `${supHours} hrs ago`;
    
    // Deployments
    const deployFailed = data.deployments.applications.failed;
    const deployHealthy = deployFailed === 0;
    updateMetricCard('deploymentStatus', deployFailed > 0 ? `${deployFailed} FAILED` : 'ALL OK', deployHealthy);
    document.getElementById('deploymentCount').textContent = deployFailed > 0 ? `${deployFailed} FAILED` : 'ALL OK';
    document.getElementById('deploymentActive').textContent = `${data.deployments.applications.active} Active`;
}

function updateMetricCard(statusId, text, isHealthy) {
    const element = document.getElementById(statusId);
    const dot = element.querySelector('.status-dot');
    const textSpan = element.querySelector('span:last-child');
    
    if (textSpan) textSpan.textContent = text;
    
    if (dot) {
        dot.className = 'status-dot ' + (isHealthy ? 'status-green' : 'status-red');
    }
}

// Update critical alerts
function updateCriticalAlerts(alerts) {
    const container = document.getElementById('criticalAlerts');
    
    if (!alerts || alerts.length === 0) {
        container.innerHTML = '<div class="alert-placeholder">✓ No critical alerts</div>';
        return;
    }
    
    let html = '';
    alerts.forEach(alert => {
        const time = new Date(alert.time).toLocaleString('en-US', {
            month: 'short',
            day: 'numeric',
            hour: '2-digit',
            minute: '2-digit'
        });
        
        const className = alert.severity === 'critical' ? 'alert-item' : 'alert-item warning';
        const icon = alert.severity === 'critical' ? '⚠️' : '⚡';
        
        html += `
            <div class="${className}">
                <div class="alert-message">${icon} ${alert.message}</div>
                <div class="alert-time">${alert.component} • ${time}</div>
            </div>
        `;
    });
    
    container.innerHTML = html;
}

// Update components
function updateComponents(siteServer) {
    const container = document.getElementById('componentsTable');
    
    if (!siteServer.services || siteServer.services.length === 0) {
        container.innerHTML = '<div class="component-row"><span class="component-name">Loading...</span></div>';
        return;
    }
    
    // Store all components for modal
    window.allComponents = siteServer.components.details || [];
    
    // Show first 12 components
    const displayComponents = window.allComponents.slice(0, 12);
    
    let html = '';
    displayComponents.forEach(component => {
        const statusClass = component.status === 'healthy' ? 'component-row' : 
                           component.status === 'warning' ? 'component-row warning' : 
                           'component-row error';
        const statusIcon = component.status === 'healthy' ? '✓' : 
                          component.status === 'warning' ? '⚠' : '✗';
        
        html += `
            <div class="${statusClass}">
                <span class="component-name">${component.name}</span>
                <span class="component-status">${statusIcon}</span>
            </div>
        `;
    });
    
    container.innerHTML = html;
}

// Update distribution points table
function updateDistributionPoints(dps) {
    const tbody = document.getElementById('dpTableBody');
    
    if (!dps || dps.length === 0) {
        tbody.innerHTML = '<tr><td colspan="5" class="loading">No data</td></tr>';
        return;
    }
    
    let html = '';
    dps.forEach(dp => {
        const statusClass = dp.status === 'healthy' ? 'status-online' : 'status-offline';
        const statusText = dp.status === 'healthy' ? '✓ ONLINE' : '✗ OFFLINE';
        const syncMinutes = Math.floor((new Date() - new Date(dp.lastSync)) / 60000);
        const syncText = syncMinutes < 60 ? `${syncMinutes}m` : `${Math.floor(syncMinutes / 60)}h`;
        
        html += `
            <tr>
                <td>${dp.name}</td>
                <td class="${statusClass}">${statusText}</td>
                <td>${dp.contentPercent}%</td>
                <td>${dp.freeSpace} GB</td>
                <td>${syncText}</td>
            </tr>
        `;
    });
    
    tbody.innerHTML = html;
}

// Update client stats
function updateClientStats(clients) {
    document.getElementById('totalClients').textContent = clients.total.toLocaleString();
    document.getElementById('activeClients').textContent = clients.active.toLocaleString();
    document.getElementById('inactiveClients').textContent = clients.inactive.toLocaleString();
    document.getElementById('hwInventory').textContent = `${clients.hwInventoryCompliance}%`;
    document.getElementById('swInventory').textContent = `${clients.swInventoryCompliance}%`;
    document.getElementById('failedPush').textContent = clients.failedPush;
}

// Update recent errors
function updateRecentErrors(errors) {
    const container = document.getElementById('recentErrors');
    
    if (!errors || errors.length === 0) {
        container.innerHTML = '<div class="log-entry"><span class="log-time">--:--</span><span class="log-message">No errors in last 24h</span></div>';
        return;
    }
    
    let html = '';
    errors.forEach(error => {
        const time = new Date(error.time).toLocaleTimeString('en-US', {
            hour: '2-digit',
            minute: '2-digit'
        });
        
        const className = error.severity === 'Error' ? 'log-entry' : 'log-entry warning';
        
        html += `
            <div class="${className}">
                <span class="log-time">${time}</span>
                <span class="log-component">${error.component}</span>
                <span class="log-message">${error.message}</span>
            </div>
        `;
    });
    
    container.innerHTML = html;
}

// Update mini sections
function updateMiniSections(data) {
    // Inboxes
    document.getElementById('inboxFiles').textContent = data.inboxes.totalFiles;
    document.getElementById('inboxOldest').textContent = `${data.inboxes.oldestFileAge}h`;
    document.getElementById('inboxBacklog').textContent = data.inboxes.backlog ? 'YES' : 'NO';
    
    // Deployments
    document.getElementById('appsActive').textContent = data.deployments.applications.active;
    document.getElementById('appsFailed').textContent = data.deployments.applications.failed;
    document.getElementById('pkgsActive').textContent = data.deployments.packages.active;
    document.getElementById('pkgsFailed').textContent = data.deployments.packages.failed;
    document.getElementById('tsRunning').textContent = data.deployments.taskSequences.running;
    document.getElementById('tsFailed').textContent = data.deployments.taskSequences.failed;
}

// Update last update time
function updateLastUpdate(timestamp) {
    const date = new Date(timestamp);
    const timeString = date.toLocaleTimeString('en-US', { hour12: false });
    document.getElementById('lastUpdate').textContent = timeString;
}

// Refresh data
function refreshData() {
    const btn = document.getElementById('btnRefresh');
    btn.classList.add('refreshing');
    btn.disabled = true;
    
    loadData().finally(() => {
        setTimeout(() => {
            btn.classList.remove('refreshing');
            btn.disabled = false;
            resetCountdown();
        }, 500);
    });
}

// Auto-refresh
function startAutoRefresh() {
    startCountdown();
    autoRefreshInterval = setInterval(() => {
        loadData();
        resetCountdown();
    }, refreshIntervalSeconds * 1000);
}

function startCountdown() {
    countdownSeconds = refreshIntervalSeconds;
    updateCountdown();
    
    countdownInterval = setInterval(() => {
        countdownSeconds--;
        updateCountdown();
        
        if (countdownSeconds <= 0) {
            countdownSeconds = refreshIntervalSeconds;
        }
    }, 1000);
}

function resetCountdown() {
    clearInterval(countdownInterval);
    startCountdown();
}

function updateCountdown() {
    document.getElementById('countdown').textContent = countdownSeconds;
}

// Show error
function showError() {
    document.getElementById('connectionIndicator').innerHTML = '⚠️ CONNECTION ERROR';
    document.getElementById('connectionIndicator').style.color = 'var(--error)';
}

// Cleanup
window.addEventListener('beforeunload', () => {
    if (autoRefreshInterval) clearInterval(autoRefreshInterval);
    if (countdownInterval) clearInterval(countdownInterval);
    if (clockInterval) clearInterval(clockInterval);
});

// Modal Functions
function openModal(title, content) {
    document.getElementById('modalTitle').textContent = title;
    document.getElementById('modalBody').innerHTML = content;
    document.getElementById('modalOverlay').classList.add('active');
}

function closeModal() {
    document.getElementById('modalOverlay').classList.remove('active');
}

// Escape key to close modal
document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
        closeModal();
    }
});

// Component Modal
function openComponentModal() {
    if (!currentData) return;
    
    let html = `
        <table class="detail-table">
            <thead>
                <tr>
                    <th>COMPONENT NAME</th>
                    <th>STATUS</th>
                    <th>STATE</th>
                    <th>LAST UPDATE</th>
                </tr>
            </thead>
            <tbody>
    `;
    
    currentData.siteServer.services.forEach(service => {
        const statusClass = service.status === 'running' ? 'success' : 'error';
        const statusText = service.status === 'running' ? 'RUNNING' : 'STOPPED';
        
        html += `
            <tr>
                <td><strong>${service.name}</strong></td>
                <td><span class="status-badge ${statusClass}">${statusText}</span></td>
                <td>${service.status === 'running' ? 'Active' : 'Error'}</td>
                <td>Just now</td>
            </tr>
        `;
    });
    
    html += '</tbody></table>';
    openModal('SITE SERVER COMPONENTS', html);
}

// Server Modal
function openServerModal() {
    if (!currentData) return;
    
    const html = `
        <div class="detail-grid">
            <div class="detail-item">
                <div class="detail-label">TOTAL COMPONENTS</div>
                <div class="detail-value">${currentData.siteServer.components.total}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">HEALTHY</div>
                <div class="detail-value" style="color: var(--success)">${currentData.siteServer.components.healthy}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">WARNING</div>
                <div class="detail-value" style="color: var(--warning)">${currentData.siteServer.components.warning}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">ERROR</div>
                <div class="detail-value" style="color: var(--error)">${currentData.siteServer.components.error}</div>
            </div>
        </div>
        <br>
        <h3 style="color: var(--accent-cyan); margin-bottom: 1rem;">SERVICES STATUS</h3>
        <table class="detail-table">
            <thead>
                <tr>
                    <th>SERVICE NAME</th>
                    <th>STATUS</th>
                </tr>
            </thead>
            <tbody>
                ${currentData.siteServer.services.map(s => `
                    <tr>
                        <td>${s.name}</td>
                        <td><span class="status-badge ${s.status === 'running' ? 'success' : 'error'}">${s.status.toUpperCase()}</span></td>
                    </tr>
                `).join('')}
            </tbody>
        </table>
    `;
    
    openModal('SITE SERVER DETAILS', html);
}

// Database Modal
function openDatabaseModal() {
    if (!currentData) return;
    
    const backupDate = new Date(currentData.database.lastBackup);
    const html = `
        <div class="detail-grid">
            <div class="detail-item">
                <div class="detail-label">DATABASE SIZE</div>
                <div class="detail-value">${currentData.database.size} GB</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">STATUS</div>
                <div class="detail-value"><span class="status-badge ${currentData.database.status === 'healthy' ? 'success' : 'warning'}">${currentData.database.status.toUpperCase()}</span></div>
            </div>
            <div class="detail-item">
                <div class="detail-label">LAST BACKUP</div>
                <div class="detail-value">${backupDate.toLocaleString()}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">BACKUP TYPE</div>
                <div class="detail-value">Full Backup</div>
            </div>
        </div>
        <br>
        <div style="padding: 1rem; background: var(--bg-secondary); border-radius: 6px; border-left: 3px solid var(--accent-cyan);">
            <strong>Recommendation:</strong> Database backup is older than 12 hours. Consider scheduling more frequent backups for production environments.
        </div>
    `;
    
    openModal('DATABASE DETAILS', html);
}

// Distribution Modal
function openDistributionModal() {
    if (!currentData) return;
    
    const html = `
        <table class="detail-table">
            <thead>
                <tr>
                    <th>DISTRIBUTION POINT</th>
                    <th>STATUS</th>
                    <th>CONTENT %</th>
                    <th>FREE SPACE</th>
                    <th>LAST SYNC</th>
                </tr>
            </thead>
            <tbody>
                ${currentData.distributionPoints.map(dp => {
                    const syncDate = new Date(dp.lastSync);
                    return `
                        <tr>
                            <td><strong>${dp.name}</strong></td>
                            <td><span class="status-badge ${dp.status === 'healthy' ? 'success' : 'error'}">${dp.status === 'healthy' ? 'ONLINE' : 'OFFLINE'}</span></td>
                            <td>${dp.contentPercent}%</td>
                            <td>${dp.freeSpace} GB</td>
                            <td>${syncDate.toLocaleString()}</td>
                        </tr>
                    `;
                }).join('')}
            </tbody>
        </table>
    `;
    
    openModal('DISTRIBUTION POINTS', html);
}

// Clients Modal
function openClientsModal() {
    if (!currentData) return;
    
    const html = `
        <div class="detail-grid">
            <div class="detail-item">
                <div class="detail-label">TOTAL CLIENTS</div>
                <div class="detail-value">${currentData.clients.total.toLocaleString()}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">ACTIVE CLIENTS</div>
                <div class="detail-value" style="color: var(--success)">${currentData.clients.active.toLocaleString()}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">INACTIVE CLIENTS</div>
                <div class="detail-value" style="color: var(--warning)">${currentData.clients.inactive.toLocaleString()}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">HEALTH PERCENTAGE</div>
                <div class="detail-value">${currentData.clients.healthPercent}%</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">HW INVENTORY</div>
                <div class="detail-value">${currentData.clients.hwInventoryCompliance}%</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">SW INVENTORY</div>
                <div class="detail-value">${currentData.clients.swInventoryCompliance}%</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">FAILED CLIENT PUSH</div>
                <div class="detail-value" style="color: var(--error)">${currentData.clients.failedPush}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">COMPLIANCE</div>
                <div class="detail-value">${((currentData.clients.active / currentData.clients.total) * 100).toFixed(1)}%</div>
            </div>
        </div>
    `;
    
    openModal('CLIENT STATISTICS', html);
}

// Updates Modal
function openUpdatesModal() {
    if (!currentData) return;
    
    const syncDate = new Date(currentData.softwareUpdates.lastSync);
    const html = `
        <div class="detail-grid">
            <div class="detail-item">
                <div class="detail-label">SYNC STATUS</div>
                <div class="detail-value"><span class="status-badge ${currentData.softwareUpdates.status === 'healthy' ? 'success' : 'error'}">${currentData.softwareUpdates.status.toUpperCase()}</span></div>
            </div>
            <div class="detail-item">
                <div class="detail-label">LAST SYNC</div>
                <div class="detail-value">${syncDate.toLocaleString()}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">SYNC TYPE</div>
                <div class="detail-value">Full Synchronization</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">NEXT SYNC</div>
                <div class="detail-value">In 2 hours</div>
            </div>
        </div>
        <br>
        <div style="padding: 1rem; background: var(--bg-secondary); border-radius: 6px; border-left: 3px solid var(--success);">
            <strong>Status:</strong> Software Update Point is synchronized with Microsoft Update servers. All critical updates are available for deployment.
        </div>
    `;
    
    openModal('SOFTWARE UPDATES', html);
}

// Deployments Modal
function openDeploymentsModal() {
    if (!currentData) return;
    
    const html = `
        <h3 style="color: var(--accent-cyan); margin-bottom: 1rem;">APPLICATIONS</h3>
        <div class="detail-grid" style="margin-bottom: 2rem;">
            <div class="detail-item">
                <div class="detail-label">ACTIVE</div>
                <div class="detail-value" style="color: var(--success)">${currentData.deployments.applications.active}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">FAILED</div>
                <div class="detail-value" style="color: var(--error)">${currentData.deployments.applications.failed}</div>
            </div>
        </div>
        
        <h3 style="color: var(--accent-cyan); margin-bottom: 1rem;">PACKAGES</h3>
        <div class="detail-grid" style="margin-bottom: 2rem;">
            <div class="detail-item">
                <div class="detail-label">ACTIVE</div>
                <div class="detail-value" style="color: var(--success)">${currentData.deployments.packages.active}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">FAILED</div>
                <div class="detail-value" style="color: var(--error)">${currentData.deployments.packages.failed}</div>
            </div>
        </div>
        
        <h3 style="color: var(--accent-cyan); margin-bottom: 1rem;">TASK SEQUENCES</h3>
        <div class="detail-grid">
            <div class="detail-item">
                <div class="detail-label">RUNNING</div>
                <div class="detail-value">${currentData.deployments.taskSequences.running}</div>
            </div>
            <div class="detail-item">
                <div class="detail-label">FAILED</div>
                <div class="detail-value" style="color: var(--error)">${currentData.deployments.taskSequences.failed}</div>
            </div>
        </div>
    `;
    
    openModal('DEPLOYMENT DETAILS', html);
}

// Show all components modal
function showAllComponents() {
    if (!window.allComponents || window.allComponents.length === 0) {
        alert('No component data available');
        return;
    }
    
    const modal = document.getElementById('componentModal');
    const modalBody = document.getElementById('modalComponentList');
    
    // Build component grid
    let html = '<div style="display: grid; grid-template-columns: repeat(2, 1fr); gap: 0.75rem;">';
    
    window.allComponents.forEach(component => {
        const borderColor = component.status === 'healthy' ? '#10b981' : 
                           component.status === 'warning' ? '#f59e0b' : '#ef4444';
        const icon = component.status === 'healthy' ? '✓' : 
                    component.status === 'warning' ? '⚠' : '✗';
        
        const info = component.errors > 0 ? `${component.errors} errors` : 
                     component.warnings > 0 ? `${component.warnings} warnings` : 'No issues';
        
        html += `
            <div style="background: #1a2235; padding: 0.75rem; border-radius: 6px; border-left: 3px solid ${borderColor};">
                <div style="display: flex; align-items: center; gap: 0.5rem;">
                    <span style="font-size: 1rem;">${icon}</span>
                    <div style="flex: 1;">
                        <div style="font-size: 0.8rem; font-weight: 500; color: #e2e8f0;">${component.name}</div>
                        <div style="font-size: 0.7rem; color: #94a3b8; margin-top: 0.25rem;">${info}</div>
                    </div>
                </div>
            </div>
        `;
    });
    
    html += '</div>';
    modalBody.innerHTML = html;
    modal.classList.add('show');
}

function closeComponentModal() {
    const modal = document.getElementById('componentModal');
    modal.classList.remove('show');
}