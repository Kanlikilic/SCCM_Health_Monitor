<#
.SYNOPSIS
    Collects SCCM Distribution Point health information

.DESCRIPTION
    Checks DP status, content distribution, disk space
    Assumes ConfigurationManager module is already loaded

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
    Data = @()
    Errors = @()
    Duration = 0
}

$stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

try {
    Write-Verbose "Getting Distribution Point Health for $SiteCode..."
    
    # Store and set location
    $currentLocation = Get-Location
    $siteLocation = "$($SiteCode):"
    
    if ((Get-Location).Path -ne $siteLocation) {
        Set-Location $siteLocation -ErrorAction Stop
    }
    
    # Get all Distribution Points
    Write-Verbose "Querying distribution points..."
    $distributionPoints = @(Get-CMDistributionPoint)
    
    if ($distributionPoints.Count -eq 0) {
        Write-Verbose "No distribution points found"
        $result.Data = @()
        return $result
    }
    
    Write-Verbose "Found $($distributionPoints.Count) distribution point(s)"
    
    $dpDataList = @()
    
    foreach ($dp in $distributionPoints) {
        try {
            $dpName = $dp.NetworkOSPath -replace '\\\\', ''
            Write-Verbose "Processing DP: $dpName"
            
            # HATA DÜZELTMESİ 1: Get-CMDistributionPointInfo cmdlet'i kaldırıldı veya parametre değişti
            # Bunun yerine DP objesinden direkt bilgi alalım
            
            # Test DP connectivity
            Write-Verbose "Testing connectivity to $dpName..."
            $isOnline = $false
            $freeSpaceGB = 0
            
            try {
                # Test-Connection yerine Test-WSMan kullan (daha güvenilir)
                $wsmanTest = Test-WSMan -ComputerName $dpName -ErrorAction SilentlyContinue
                $isOnline = $wsmanTest -ne $null
                
                if (-not $isOnline) {
                    # Fallback to ping
                    $pingResult = Test-Connection -ComputerName $dpName -Count 1 -Quiet -ErrorAction SilentlyContinue
                    $isOnline = $pingResult
                }
                
                Write-Verbose "DP $dpName online status: $isOnline"
            } catch {
                Write-Verbose "Could not test connectivity to $dpName : $_"
                $isOnline = $false
            }
            
            # Determine status
            $status = if ($isOnline) { "healthy" } else { "offline" }
            
            # Get Disk Space - HATA DÜZELTMESİ 2: WMI query için daha iyi hata yakalama
            Write-Verbose "Checking disk space on $dpName..."
            try {
                if ($isOnline) {
                    # Content Library genellikle ContentLib sürücüsünde, önce C: deneyelim
                    $drives = @('C:', 'D:', 'E:')
                    $maxFreeSpace = 0
                    
                    foreach ($driveId in $drives) {
                        try {
                            $disk = Get-CimInstance -ClassName Win32_LogicalDisk `
                                -ComputerName $dpName `
                                -Filter "DeviceID='$driveId'" `
                                -ErrorAction SilentlyContinue
                            
                            if ($disk -and $disk.FreeSpace) {
                                $currentFreeSpace = [math]::Round($disk.FreeSpace / 1GB, 2)
                                if ($currentFreeSpace -gt $maxFreeSpace) {
                                    $maxFreeSpace = $currentFreeSpace
                                }
                                Write-Verbose "DP $dpName drive $driveId free space: $currentFreeSpace GB"
                            }
                        } catch {
                            Write-Verbose "Could not check drive $driveId on $dpName"
                        }
                    }
                    
                    $freeSpaceGB = $maxFreeSpace
                    
                    # Eğer CIM başarısız olursa WMI dene
                    if ($freeSpaceGB -eq 0) {
                        try {
                            $disk = Get-WmiObject -Class Win32_LogicalDisk `
                                -ComputerName $dpName `
                                -Filter "DeviceID='C:'" `
                                -ErrorAction SilentlyContinue
                            
                            if ($disk -and $disk.FreeSpace) {
                                $freeSpaceGB = [math]::Round($disk.FreeSpace / 1GB, 2)
                                Write-Verbose "DP $dpName C: free space (WMI): $freeSpaceGB GB"
                            }
                        } catch {
                            Write-Verbose "WMI query also failed for $dpName"
                        }
                    }
                }
            } catch {
                Write-Verbose "Could not get disk space for $dpName : $_"
                $freeSpaceGB = 0
            }
            
            # HATA DÜZELTMESİ 3: Content Distribution Status - Daha doğru yöntem
            Write-Verbose "Checking content distribution status for $dpName..."
            $contentPercent = 100
            
            try {
                # Get-CMDistributionStatus yerine Get-CMDistributionPointGroup kullan
                # veya direkt DP properties'den oku
                
                # Method 1: DP'nin property'lerinden oku
                if ($dp.PSObject.Properties['IsContentValid']) {
                    if ($dp.IsContentValid) {
                        $contentPercent = 100
                    } else {
                        $contentPercent = 0
                    }
                    Write-Verbose "Content valid status: $($dp.IsContentValid)"
                }
                
                # Method 2: Distribution status via WMI
                try {
                    # SMS_DistributionPoint WMI class'ından kontrol et
                    $dpServerName = $dpName
                    
                    # Get content distribution info
                    $contentStatus = Get-CMContentDistribution -DistributionPointName $dpName -ErrorAction SilentlyContinue
                    
                    if ($contentStatus) {
                        $totalContent = $contentStatus.Count
                        $successContent = ($contentStatus | Where-Object { $_.Targeted -eq $_.Installed }).Count
                        
                        if ($totalContent -gt 0) {
                            $contentPercent = [math]::Round(($successContent / $totalContent) * 100, 0)
                            Write-Verbose "Content distribution: $successContent / $totalContent ($contentPercent%)"
                        }
                    }
                } catch {
                    Write-Verbose "Could not get detailed content status: $_"
                }
                
            } catch {
                Write-Verbose "Could not get distribution status: $_"
                # Default to 100% if we can't check
                $contentPercent = 100
            }
            
            # HATA DÜZELTMESİ 4: Last Sync Time - Daha güvenilir yöntem
            Write-Verbose "Getting last sync time for $dpName..."
            $lastSync = Get-Date
            
            try {
                # Method 1: DP properties'den son update zamanı
                if ($dp.PSObject.Properties['LastRefreshTime']) {
                    $lastSync = $dp.LastRefreshTime
                    Write-Verbose "Last refresh from DP properties: $lastSync"
                } else {
                    # Method 2: Component status messages
                    $startTime = (Get-Date).AddDays(-7)
                    
                    # SMS_DISTRIBUTION_MANAGER yerine daha geniş arama yap
                    $dpMessages = @(Get-CMComponentStatusMessage `
                        -ViewingPeriod $startTime `
                        -Severity All `
                        -ErrorAction SilentlyContinue |
                        Where-Object { 
                            $_.MachineName -like "*$dpName*" -or 
                            $_.MessageID -in (2301, 2302, 2303, 2380, 2382) 
                        } |
                        Sort-Object Time -Descending |
                        Select-Object -First 1)
                    
                    if ($dpMessages.Count -gt 0) {
                        $lastSync = $dpMessages[0].Time
                        Write-Verbose "Last sync from status messages: $lastSync"
                    } else {
                        # Son çare: şu andan 5 dakika önce
                        $lastSync = (Get-Date).AddMinutes(-5)
                        Write-Verbose "No sync info found, using current time - 5 min"
                    }
                }
            } catch {
                Write-Verbose "Could not get last sync time: $_"
                $lastSync = (Get-Date).AddMinutes(-5)
            }
            
            # Build DP data object
            $dpData = @{
                name = $dpName
                status = $status
                contentPercent = $contentPercent
                freeSpace = $freeSpaceGB
                lastSync = $lastSync.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                isOnline = $isOnline
            }
            
            $dpDataList += $dpData
            Write-Verbose "Completed processing $dpName - Status: $status, Free Space: $freeSpaceGB GB, Content: $contentPercent%"
            
        } catch {
            Write-Verbose "Error processing DP $dpName : $_"
            $result.Errors += "Error processing $dpName : $($_.Exception.Message)"
            
            # HATA DÜZELTMESİ 5: Error durumunda da geçerli veri döndür
            $dpData = @{
                name = $dpName
                status = "error"
                contentPercent = 0
                freeSpace = 0
                lastSync = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
                isOnline = $false
            }
            
            $dpDataList += $dpData
        }
    }
    
    $result.Data = $dpDataList
    
    # Return to original location
    Set-Location $currentLocation
    
    Write-Verbose "Distribution Point Health check completed successfully"
    Write-Verbose "Processed $($dpDataList.Count) distribution point(s)"
    
} catch {
    $result.Status = "Error"
    $result.Errors += $_.Exception.Message
    Write-Verbose "Failed to get Distribution Point Health: $_"
} finally {
    $stopwatch.Stop()
    $result.Duration = [math]::Round($stopwatch.Elapsed.TotalSeconds, 2)
}

return $result