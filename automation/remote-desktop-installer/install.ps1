# ==============================================================================
# @tool-id: remote-desktop
# @version: 1.1.0
# @use: Downloader, PathScanner, Shortcut, Tui
# @embed: Set-DisplayPrivacy.ps1
# Remote Desktop Bootstrapper (Tailscale + Sunshine + Moonlight + VDD + MultiMonitorTool)
# ==============================================================================
[CmdletBinding()]
param(
    [string]$ToolsDir = ""
)

$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } elseif ($env:TS_POLYGLOT_DIR) { $env:TS_POLYGLOT_DIR.TrimEnd('\') } else { (Get-Location).Path }

#region CommonLibLoader
$__repoRoot = Split-Path -Parent (Split-Path -Parent $ScriptDir)
foreach ($__mod in @("Downloader", "PathScanner", "Shortcut", "Tui")) {
    $__modPath = Join-Path $__repoRoot "common\lib\ps\$__mod.ps1"
    if (Test-Path $__modPath) { . $__modPath }
}
#endregion CommonLibLoader

$__savedDir = Get-SavedAppPath -AppName "RemoteDesktop"
$global:ToolsDir = if ($ToolsDir) {
    $ToolsDir.Trim().Trim('"')
} elseif ($__savedDir) {
    $__savedDir
} else {
    "C:\MyAPP\Tools\Remote"
}
Set-SavedAppPath -AppName "RemoteDesktop" -Path $global:ToolsDir | Out-Null

$__savedAppBase = Get-SavedAppPath -AppName "RemoteAppBase"
$global:AppBaseDir = if ($__savedAppBase) { $__savedAppBase } else { "C:\MyAPP\Tool" }

function Add-UserPathEntry {
    param([string]$DirPath)
    if (-not $DirPath) { return }
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if (-not $userPath) { $userPath = "" }
    $parts = $userPath -split ';' | Where-Object { $_ }
    if ($parts -notcontains $DirPath) {
        [Environment]::SetEnvironmentVariable("Path", "$DirPath;$userPath", "User")
        Write-TuiInfo "已將 $DirPath 加入使用者 PATH"
    }
}

function Remove-UserPathEntry {
    param([string]$DirPath)
    if (-not $DirPath) { return }
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if (-not $userPath) { return }
    $parts = $userPath -split ';' | Where-Object { $_ -and ($_ -ne $DirPath) }
    [Environment]::SetEnvironmentVariable("Path", ($parts -join ';'), "User")
}

function Find-RemoteComponent {
    param(
        [string]$AppKey,
        [string]$ExeName,
        [string]$RegistryDisplayPattern,
        [string[]]$DirNamePatterns,
        [object[]]$UninstallEntries = $null,
        # Start menu shortcut map from Get-StartMenuExeMap; read once per status scan.
        [hashtable]$StartMenuMap = $null
    )

    $onPath = Find-ExeOnPath -ExeName $ExeName
    if ($onPath) { return $onPath }

    # Look the executable up from what the system recorded at install time, which
    # works wherever it was installed: the App Paths registration, then the Start
    # menu shortcut its installer created.
    $found = Find-ExeFromAppPaths -ExeName $ExeName
    if (-not $found) {
        $map = if ($null -ne $StartMenuMap) { $StartMenuMap } else { Get-StartMenuExeMap }
        $found = $map[$ExeName.ToLowerInvariant()]
    }
    if ($found) {
        Set-SavedAppPath -AppName $AppKey -Path (Split-Path -Parent $found) | Out-Null
        return $found
    }

    # The tool installs Sunshine / Moonlight / Ditto / LocalSend into the configured
    # application and tools directories (winget --location); check those and their
    # parent folders, since an earlier run may have used a different directory.
    $bases = @($global:AppBaseDir, $global:ToolsDir) | Where-Object { $_ }
    $bases += @($bases | ForEach-Object { Split-Path -Parent $_ } | Where-Object { $_ })
    foreach ($base in @($bases | Select-Object -Unique)) {
        if (-not $base -or -not (Test-Path $base)) { continue }
        if (Test-Path (Join-Path $base $ExeName)) { return (Join-Path $base $ExeName) }
        foreach ($pattern in $DirNamePatterns) {
            foreach ($d in @(Get-ChildItem -Path $base -Directory -Filter $pattern -ErrorAction SilentlyContinue)) {
                $candidate = Join-Path $d.FullName $ExeName
                if (Test-Path $candidate) {
                    Set-SavedAppPath -AppName $AppKey -Path $d.FullName | Out-Null
                    return $candidate
                }
            }
        }
    }

    $dir = Find-InstalledAppPath `
        -MarkerFile $ExeName `
        -AppName $AppKey `
        -RegistryDisplayPattern $RegistryDisplayPattern `
        -DirNamePatterns $DirNamePatterns `
        -UninstallEntries $UninstallEntries

    if ($dir) {
        Set-SavedAppPath -AppName $AppKey -Path $dir | Out-Null
        return (Join-Path $dir $ExeName)
    }
    return $null
}

# winget is an App Execution Alias in %LOCALAPPDATA%\Microsoft\WindowsApps; elevated
# or some PowerShell 7 sessions lack that folder on PATH, so Get-Command alone made
# winget "missing" on a machine where it works. Returns a command object or $null.
function Get-WingetCommand {
    $cmd = Get-Command "winget.exe" -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd }
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\winget.exe")
    )
    $candidates += @(Get-ChildItem "$env:ProgramFiles\WindowsApps\Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe\winget.exe" -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | ForEach-Object { $_.FullName })
    foreach ($c in $candidates) {
        if ($c -and (Test-Path $c)) {
            $found = Get-Command $c -ErrorAction SilentlyContinue
            if ($found) { return $found }
        }
    }
    return $null
}

function Install-ViaWingetOrUrl {
    param(
        [string]$DisplayName,
        [string]$WingetId,
        [string]$FallbackUrl,
        [string]$FallbackFilename,
        [string]$Location = ""
    )

    $winget = Get-WingetCommand
    if (-not $winget -and $WingetId) {
        Write-TuiWarn "找不到 winget，無法透過 winget 安裝 $DisplayName（可從 Microsoft Store 安裝「應用程式安裝程式」取得 winget）。"
    }
    if ($winget -and $WingetId) {
        Write-TuiStep "正在透過 winget 安裝 $DisplayName ($WingetId)..."
        $wingetArgs = @("install", "--id", $WingetId, "-e", "--accept-source-agreements", "--accept-package-agreements")
        if ($Location) {
            if (-not (Test-Path $Location)) { New-Item -ItemType Directory -Path $Location -Force | Out-Null }
            $wingetArgs += @("--location", $Location)
            Write-TuiStep "指定安裝路徑：$Location"
        }
        & $winget.Source @wingetArgs
        if ($LASTEXITCODE -eq 0) {
            Write-TuiInfo "$DisplayName 安裝完成！"
            return $true
        }
        if ($LASTEXITCODE -eq -1978335189) {
            Write-TuiInfo "$DisplayName 已安裝且無需更新。"
            return $true
        }
        Write-TuiWarn "winget 安裝未成功 (Exit $LASTEXITCODE)，改用備援方式..."
    }

    if ($FallbackUrl) {
        $tmpDir = Join-Path $env:TEMP "ts-remote-dl"
        $outFile = Join-Path $tmpDir $FallbackFilename
        Write-TuiStep "正在下載 $DisplayName 安裝檔..."
        if (Invoke-ResilientDownload -Url $FallbackUrl -OutFile $outFile -MinBytes (1024 * 1024)) {
            Write-TuiStep "正在啟動 $DisplayName 安裝程式..."
            Start-Process $outFile -Wait
            return $true
        }
        Write-TuiErr "$DisplayName 安裝失敗，請手動確認網路或權限。"
    }
    return $false
}

# Pick the Windows installer among a release's assets without relying on exact file
# names, which upstream projects keep changing: an .exe/.msi that is not a debug,
# portable, source or updater build, not for the other CPU architecture, preferring
# "setup"/"installer" names and an explicit match for this architecture.
function Select-WindowsInstallerAsset([object[]]$Assets) {
    $isArm = $env:PROCESSOR_ARCHITECTURE -eq 'ARM64'
    $mine  = if ($isArm) { '(?i)arm64|aarch64' } else { '(?i)x64|amd64|x86[_-]64|win64|64bit' }
    $other = if ($isArm) { '(?i)x64|amd64|x86[_-]64|win64' } else { '(?i)arm64|aarch64|arm32' }
    $best = $null
    $bestScore = 0
    foreach ($a in $Assets) {
        $n = [string]$a.name
        if ($n -notmatch '(?i)\.(exe|msi)$') { continue }
        if ($n -match '(?i)debug|symbol|portable|src|source|update|patch') { continue }
        if ($n -match $other -and $n -notmatch $mine) { continue }
        $score = 1
        if ($n -match '(?i)setup|install') { $score += 4 }
        if ($n -match $mine) { $score += 2 }
        if ($n -match '(?i)\.msi$') { $score += 1 }
        if ($score -gt $bestScore) { $best = $a; $bestScore = $score }
    }
    return $best
}

function Install-GitHubLatestAsset {
    param(
        [string]$DisplayName,
        [string]$Repo,
        # Ordered preferences: the first pattern that matches an asset wins.
        [string[]]$AssetPattern,
        [string]$DestDir = "",
        # When no pattern matches, fall back to Select-WindowsInstallerAsset.
        [switch]$AutoInstaller
    )

    Write-TuiStep "正在查詢 $Repo 最新版本 ($DisplayName)..."
    try {
        $headers = @{ "User-Agent" = "tool-scripts-bootstrapper" }
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers $headers
        $asset = $null
        foreach ($pattern in $AssetPattern) {
            $asset = $release.assets | Where-Object { $_.name -like $pattern } | Select-Object -First 1
            if ($asset) { break }
        }
        if (-not $asset -and $AutoInstaller) {
            $asset = Select-WindowsInstallerAsset @($release.assets)
            if ($asset) { Write-TuiInfo "檔名格式已變更，自動選用安裝檔：$($asset.name)" }
        }
        if (-not $asset) {
            Write-TuiErr "找不到符合 $($AssetPattern -join ' / ') 的資產（$($release.tag_name)）。"
            $names = @($release.assets | ForEach-Object { $_.name })
            if ($names.Count -gt 0) { Write-TuiWarn "這個版本的檔案：$($names -join ', ')" }
            return $null
        }

        $tmpDir = Join-Path $env:TEMP "ts-remote-dl"
        $outFile = Join-Path $tmpDir $asset.name
        Write-TuiStep "正在下載 $($asset.name) ($([math]::Round($asset.size / 1MB, 1)) MB)..."
        if (-not (Invoke-ResilientDownload -Url $asset.browser_download_url -OutFile $outFile -MinBytes (100 * 1024))) {
            return $null
        }

        if ($DestDir -and $outFile -like "*.zip") {
            Expand-ArchiveFast -ArchivePath $outFile -DestinationPath $DestDir | Out-Null
            Write-TuiInfo "$DisplayName 已解壓至：$DestDir"
            return $DestDir
        }
        return $outFile
    } catch {
        Write-TuiErr "查詢或下載 $DisplayName 失敗：$($_.Exception.Message)"
        return $null
    }
}

function Install-Tailscale {
    Install-ViaWingetOrUrl `
        -DisplayName "Tailscale" `
        -WingetId "Tailscale.Tailscale" `
        -FallbackUrl "https://pkgs.tailscale.com/stable/tailscale-setup-latest-amd64.msi" `
        -FallbackFilename "tailscale-setup-latest-amd64.msi" | Out-Null
}

function Set-SunshineServiceRecovery {
    if (Get-Service "SunshineService" -ErrorAction SilentlyContinue) {
        # Changing a service's failure actions needs administrator rights.
        $code = Invoke-ElevatedProcess "sc.exe" "failure SunshineService reset= 86400 actions= restart/5000/restart/10000/restart/30000"
        if ($code -eq 0) {
            Write-TuiInfo "已配置 SunshineService 崩潰自動重啟復原策略 (5s/10s/30s)。"
        } else {
            Write-TuiWarn "未能設定 SunshineService 崩潰自動重啟（需要同意 UAC）。"
        }
    }
}

function Install-Sunshine {
    $loc = Join-Path $global:AppBaseDir "Sunshine"
    $ok = Install-ViaWingetOrUrl -DisplayName "Sunshine" -WingetId "LizardByte.Sunshine" -FallbackUrl "" -FallbackFilename "" -Location $loc
    if (-not $ok) {
        # Current releases ship Sunshine-Windows-<arch>-installer.msi (preferred upstream)
        # and .exe; older ones used sunshine-windows-installer.exe.
        $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'ARM64' } else { 'AMD64' }
        $installer = Install-GitHubLatestAsset -DisplayName "Sunshine" -Repo "LizardByte/Sunshine" `
            -AssetPattern @("*Windows-$arch-installer.msi", "*Windows-$arch-installer.exe", "*windows-installer.exe") -AutoInstaller
        if ($installer -like "*.msi") {
            Start-Process "msiexec.exe" -ArgumentList "/i `"$installer`"" -Wait
        } elseif ($installer) {
            Start-Process $installer -Wait
        }
    }
    Set-SunshineServiceRecovery
}

function Install-Moonlight {
    $loc = Join-Path $global:AppBaseDir "Moonlight Game Streaming"
    $ok = Install-ViaWingetOrUrl -DisplayName "Moonlight" -WingetId "MoonlightGameStreamingProject.Moonlight" -FallbackUrl "" -FallbackFilename "" -Location $loc
    if (-not $ok) {
        $installer = Install-GitHubLatestAsset -DisplayName "Moonlight" -Repo "moonlight-stream/moonlight-qt" -AssetPattern @("MoonlightSetup-*.exe", "*Setup*x64.exe") -AutoInstaller
        if ($installer) { Start-Process $installer -Wait }
    }
}

# Removes a VDD device that Windows refuses to enable (pnputil reports
# 1167 "device is not connected") and installs it again. The driver
# package and C:\VirtualDisplayDriver\vdd_settings.xml are kept.
function Repair-VddDevice([string]$InstanceId) {
    Write-TuiWarn "這個虛擬螢幕裝置 ($InstanceId) 無法啟用，可以刪除後重新建立 (驅動與 vdd_settings.xml 會保留)。"
    if (-not (Read-TuiConfirm -Prompt "是否刪除並重建虛擬螢幕裝置？" -Default $true)) { return $false }
    $rmExit = Invoke-ElevatedProcess "pnputil.exe" "/remove-device `"$InstanceId`""
    if ($rmExit -ne 0 -and $rmExit -ne 3010) {
        Write-TuiErr "刪除裝置失敗 (pnputil 結束碼 $rmExit)。"
        return $false
    }
    Write-TuiInfo "已刪除舊的虛擬螢幕裝置，正在重新建立..."
    Install-VirtualDisplayDriver -NoRepair | Out-Null
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        Start-Sleep -Milliseconds 500
        $okDev = Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue |
            Where-Object { ($_.FriendlyName -match "MttVDD|Virtual Display Driver") -and ($_.FriendlyName -notmatch "GameViewer") -and ($_.Status -eq "OK") }
    } while (-not $okDev -and $sw.ElapsedMilliseconds -lt 8000)
    if ($okDev) {
        Write-TuiInfo "虛擬螢幕裝置已重建並啟用。"
        return $true
    }
    Write-TuiErr "重建後虛擬螢幕裝置仍未啟用，請重新開機後再試。"
    return $false
}

function Install-VirtualDisplayDriver {
    param([switch]$NoRepair)
    $ok = Install-ViaWingetOrUrl -DisplayName "Virtual Display Driver" -WingetId "VirtualDrivers.Virtual-Display-Driver" -FallbackUrl "" -FallbackFilename ""
    if (-not $ok) {
        # Releases from 26.x ship VirtualDisplayDriver-<arch>.Driver.Only.zip (driver
        # files, no devcon) plus VirtualDriverControl-<ver>-<arch>.exe (the installer
        # UI); older ones shipped "VDD Control" zips with devcon included.
        $vddDir = Join-Path $global:ToolsDir "VirtualDisplayDriver"
        $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'ARM64' } else { 'x64' }
        $res = Install-GitHubLatestAsset -DisplayName "Virtual Display Driver" -Repo "VirtualDrivers/Virtual-Display-Driver" `
            -AssetPattern @("VirtualDisplayDriver-$arch.Driver.Only.zip", "VDD.Control*.zip") -DestDir $vddDir
        $ctlInstaller = Install-GitHubLatestAsset -DisplayName "Virtual Driver Control" -Repo "VirtualDrivers/Virtual-Display-Driver" `
            -AssetPattern @("VirtualDriverControl-*-$arch.exe")
        if ($ctlInstaller -and (Test-Path $ctlInstaller)) {
            if (-not (Test-Path $vddDir)) { New-Item -ItemType Directory -Path $vddDir -Force | Out-Null }
            Copy-Item -LiteralPath $ctlInstaller -Destination $vddDir -Force
        }
        if (-not $res -and -not $ctlInstaller) { return }
    }

    # Check if virtual display adapter is already loaded in Windows (exclude UU GameViewer)
    $activeVdd = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { ($_.Name -match "MttVDD|IddSample|Virtual Display Driver") -and ($_.Name -notmatch "GameViewer") }
    if ($activeVdd) {
        $vdd = @($activeVdd)[0]
        $code = [int]$vdd.ConfigManagerErrorCode
        if ($code -eq 0) {
            Write-TuiInfo "虛擬螢幕驅動已在系統中啟用：$($vdd.Name)"
            return
        }
        if ($code -eq 22) {
            Write-TuiStep "虛擬螢幕驅動已安裝但被停用，正在啟用：$($vdd.Name)"
            $enExit = Invoke-ElevatedProcess "pnputil.exe" "/enable-device `"$($vdd.PNPDeviceID)`""
            if ($enExit -eq 0 -or $enExit -eq 3010) {
                Write-TuiInfo "已啟用虛擬螢幕驅動。"
            } elseif ($enExit -ne -1 -and -not $NoRepair) {
                Repair-VddDevice $vdd.PNPDeviceID | Out-Null
            } else {
                Write-TuiErr "啟用失敗 (結束碼 $enExit)，請到裝置管理員 > 顯示卡手動啟用「$($vdd.Name)」。"
            }
            return
        }
        Write-TuiErr "虛擬螢幕驅動有錯誤 (裝置管理員錯誤碼 $code)：$($vdd.Name)"
        Write-TuiWarn "請到裝置管理員查看該裝置的錯誤訊息，必要時移除後重新安裝。"
        return
    }

    # Locate MttVDD.inf & devcon.exe (or VDD Control.exe) from WinGet package or ToolsDir
    $searchRoots = @(
        "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\VirtualDrivers.Virtual-Display-Driver*",
        (Join-Path $global:ToolsDir "VirtualDisplayDriver")
    )
    $infFile = $null
    $devconExe = $null
    $vddCtrlExe = $null
    foreach ($root in $searchRoots) {
        if (-not (Test-Path $root)) { continue }
        $entries = Get-ChildItem -Path $root -Recurse -ErrorAction SilentlyContinue
        if (-not $infFile) {
            $infFile = $entries | Where-Object { $_.Name -eq "MttVDD.inf" -and $_.FullName -notmatch "ARM64" } | Select-Object -First 1
        }
        if (-not $devconExe) {
            $devconExe = $entries | Where-Object { $_.Name -eq "devcon.exe" } | Select-Object -First 1
        }
        if (-not $vddCtrlExe) {
            $vddCtrlExe = $entries | Where-Object { $_.Name -eq "VDD Control.exe" -or $_.Name -like "VirtualDriverControl*.exe" } |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
        }
    }

    if ($devconExe -and $infFile) {
        Write-TuiStep "正在將虛擬螢幕驅動 (MttVDD.inf) 安裝進 Windows（需系統管理員授權）..."
        Start-Process $devconExe.FullName -ArgumentList "install `"$($infFile.FullName)`" root\MttVDD" -Verb RunAs -Wait
        $recheck = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { ($_.Name -match "MttVDD|IddSample|Virtual Display Driver") -and ($_.Name -notmatch "GameViewer") }
        if ($recheck) {
            Write-TuiInfo "虛擬螢幕驅動掛載成功！"
            return
        }
    }

    if ($vddCtrlExe) {
        Write-TuiWarn "即將為您開啟 $($vddCtrlExe.Name)，請於視窗內點擊安裝驅動並啟用 1 顆虛擬螢幕..."
        Start-Process $vddCtrlExe.FullName -Wait
    } else {
        Write-TuiWarn "找不到 VDD Control.exe 或 devcon.exe，請確認驅動是否已啟用。"
    }
}

function Install-MultiMonitorTool {
    $exePath = Join-Path $global:ToolsDir "MultiMonitorTool.exe"
    if (Test-Path $exePath) {
        Write-TuiInfo "MultiMonitorTool.exe 已就緒：$exePath"
        return
    }
    $url = "https://www.nirsoft.net/utils/multimonitortool-x64.zip"
    $zipPath = Join-Path $env:TEMP "ts-remote-dl\multimonitortool-x64.zip"
    Write-TuiStep "正在從 NirSoft 下載 MultiMonitorTool (x64)..."
    if (Invoke-ResilientDownload -Url $url -OutFile $zipPath -MinBytes (50 * 1024)) {
        Expand-ArchiveFast -ArchivePath $zipPath -DestinationPath $global:ToolsDir | Out-Null
        if (Test-Path $exePath) {
            Add-UserPathEntry -DirPath $global:ToolsDir
            Write-TuiInfo "MultiMonitorTool 部署完成：$exePath"
        }
    }
}

function Install-LocalSend {
    $loc = Join-Path $global:AppBaseDir "LocalSend"
    $ok = Install-ViaWingetOrUrl -DisplayName "LocalSend" -WingetId "LocalSend.LocalSend" -FallbackUrl "" -FallbackFilename "" -Location $loc
    if (-not $ok) {
        # GitHub fallback (installer assets are named like LocalSend-1.17.0-windows-x86-64.exe).
        $installer = Install-GitHubLatestAsset -DisplayName "LocalSend" -Repo "localsend/localsend" -AssetPattern @("LocalSend-*-windows-x86-64.exe", "*windows*x86*64*.exe") -AutoInstaller
        if ($installer) { Start-Process $installer -Wait }
    }
}

function Install-Ditto {
    $loc = Join-Path $global:AppBaseDir "Ditto"
    $ok = Install-ViaWingetOrUrl -DisplayName "Ditto" -WingetId "Ditto.Ditto" -FallbackUrl "" -FallbackFilename "" -Location $loc
    if (-not $ok) {
        # GitHub fallback: current releases ship DittoSetup_<ver>.exe (older ones
        # DittoSetup_64bit_<ver>.exe), next to DittoPortable_*.zip and DittoDebug_*.7z.
        $installer = Install-GitHubLatestAsset -DisplayName "Ditto" -Repo "sabrogden/Ditto" -AssetPattern @("DittoSetup_64bit*.exe", "DittoSetup_*.exe") -AutoInstaller
        if ($installer) {
            Start-Process $installer -Wait
            $ok = $true
        }
    }
    if ($ok) {
        $dittoExe = Find-RemoteComponent -AppKey "Ditto" -ExeName "Ditto.exe" -RegistryDisplayPattern "*Ditto*" -DirNamePatterns @("*Ditto*")
        if ($dittoExe -and -not (Get-Process "Ditto" -ErrorAction SilentlyContinue)) {
            Start-Process $dittoExe
            Write-TuiInfo "已於背景啟動 Ditto！"
        }
        Write-TuiStep "跨 Tailscale 自動同步設定：右鍵工作列 Ditto → Options → Friends → 填入對方 Tailscale IP (100.x.y.z) 並勾選 Send All Copies。"
    }
}

function Uninstall-ViaWinget {
    param([string]$DisplayName, [string]$WingetId, [string]$AppKey = "")
    $winget = Get-WingetCommand
    if ($winget -and $WingetId) {
        Write-TuiStep "正在透過 winget 解除安裝 $DisplayName ($WingetId)..."
        & $winget.Source uninstall --id $WingetId -e --accept-source-agreements
        if ($LASTEXITCODE -eq 0) {
            if ($AppKey) { Remove-SavedAppPath -AppName $AppKey | Out-Null }
            Write-TuiInfo "$DisplayName 已解除安裝！"
            return $true
        }
        Write-TuiWarn "winget 解除安裝未完成 (可能尚未安裝，Exit $LASTEXITCODE)。"
    } else {
        Write-TuiErr "找不到 winget.exe，請透過 Windows「已安裝的應用程式」手動移除 $DisplayName。"
    }
    return $false
}

function Remove-MultiMonitorTool {
    $exePath = Join-Path $global:ToolsDir "MultiMonitorTool.exe"
    if (Test-Path $exePath) {
        Remove-Item $exePath -Force -ErrorAction SilentlyContinue
        Write-TuiInfo "已刪除 $exePath"
    }
    Remove-UserPathEntry -DirPath $global:ToolsDir
    Write-TuiInfo "已自使用者 PATH 移除 $global:ToolsDir"
}

# Runs a native executable with a hard time limit. A tool that hangs
# (blocked by antivirus, waiting on a service) must not freeze the menu.
function Invoke-NativeWithTimeout {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$Arguments = "",
        [int]$TimeoutMs = 5000
    )
    $result = [pscustomobject]@{ TimedOut = $false; ExitCode = $null; Output = "" }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $Arguments
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = $null
    try {
        $p = [System.Diagnostics.Process]::Start($psi)
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $null = $p.StandardError.ReadToEndAsync()
        if (-not $p.WaitForExit($TimeoutMs)) {
            try { $p.Kill() } catch { }
            $result.TimedOut = $true
            return $result
        }
        $result.ExitCode = $p.ExitCode
        if ($outTask.Wait(1000)) { $result.Output = $outTask.Result }
    } catch {
    } finally {
        if ($p) { $p.Dispose() }
    }
    return $result
}

function Get-RemoteComponentStates {
    $act = "掃描核心狀態"
    Write-TuiScanStatus -Activity $act -Status "讀取已安裝程式清單"
    # The Uninstall registry is read once here instead of once per component.
    $uninst = @(Get-UninstallEntries)
    Write-TuiScanStatus -Activity $act -Status "讀取開始功能表捷徑"
    $startMenu = Get-StartMenuExeMap
    Write-TuiScanStatus -Activity $act -Status "Tailscale"
    $tsExe = Find-RemoteComponent -AppKey "Tailscale" -ExeName "tailscale.exe" -RegistryDisplayPattern "*Tailscale*" -DirNamePatterns @("*Tailscale*") -UninstallEntries $uninst -StartMenuMap $startMenu
    $tsIp = ""
    if ($tsExe) {
        $tsRun = Invoke-NativeWithTimeout -FilePath $tsExe -Arguments "ip -4" -TimeoutMs 3000
        if (-not $tsRun.TimedOut -and $tsRun.ExitCode -eq 0) {
            $tsIp = ($tsRun.Output -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
            if ($tsIp) { $tsIp = $tsIp.Trim() }
        }
    }
    Write-TuiScanStatus -Activity $act -Status "Sunshine"
    $sunshineExe = Find-RemoteComponent -AppKey "Sunshine" -ExeName "sunshine.exe" -RegistryDisplayPattern "*Sunshine*" -DirNamePatterns @("*Sunshine*") -UninstallEntries $uninst -StartMenuMap $startMenu
    $sunshineSvc = Get-Service "SunshineService" -ErrorAction SilentlyContinue
    Write-TuiScanStatus -Activity $act -Status "Moonlight"
    $moonlightExe = Find-RemoteComponent -AppKey "Moonlight" -ExeName "Moonlight.exe" -RegistryDisplayPattern "*Moonlight*" -DirNamePatterns @("*Moonlight*") -UninstallEntries $uninst -StartMenuMap $startMenu
    $mmTool = Test-Path (Join-Path $global:ToolsDir "MultiMonitorTool.exe")

    Write-TuiScanStatus -Activity $act -Status "Virtual Display Driver"
    $vddPkgOk = [bool]($uninst | Where-Object { $_.DisplayName -like "*Virtual Display Driver*" })
    $vddAdapter = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { ($_.Name -match "MttVDD|IddSample|Virtual Display Driver") -and ($_.Name -notmatch "GameViewer") } | Select-Object -First 1
    $vddDriverOk = [bool]$vddAdapter
    $vddErrCode = if ($vddAdapter) { [int]$vddAdapter.ConfigManagerErrorCode } else { $null }

    Write-TuiScanStatus -Activity $act -Status "LocalSend"
    $localSend = Find-RemoteComponent -AppKey "LocalSend" -ExeName "localsend_app.exe" -RegistryDisplayPattern "*LocalSend*" -DirNamePatterns @("*LocalSend*") -UninstallEntries $uninst -StartMenuMap $startMenu
    Write-TuiScanStatus -Activity $act -Status "Ditto"
    $dittoExe = Find-RemoteComponent -AppKey "Ditto" -ExeName "Ditto.exe" -RegistryDisplayPattern "*Ditto*" -DirNamePatterns @("*Ditto*") -UninstallEntries $uninst -StartMenuMap $startMenu
    $dittoRunning = [bool](Get-Process "Ditto" -ErrorAction SilentlyContinue)

    $privacyOk = $false
    $appsJsonPath = ""
    if ($sunshineExe) {
        $appsJsonPath = Join-Path (Split-Path -Parent $sunshineExe) "config\apps.json"
        if (Test-Path $appsJsonPath) {
            try {
                $appsData = (Get-Content $appsJsonPath -Raw -Encoding UTF8) | ConvertFrom-Json
                $desktopApp = $appsData.apps | Where-Object { $_.name -eq "Desktop" } | Select-Object -First 1
                if ($desktopApp -and $desktopApp.'prep-cmd') {
                    $hasMm = $desktopApp.'prep-cmd' | Where-Object { $_.do -match 'MultiMonitorTool\.exe|privacy-on\.bat' }
                    if ($hasMm) { $privacyOk = $true }
                }
            } catch { }
        }
    }

    Write-TuiScanStatus -Activity $act -Completed
    return @{
        TailscaleExe = $tsExe
        TailscaleIp  = $tsIp
        TailscaleOk  = [bool]$tsExe
        SunshineExe  = $sunshineExe
        SunshineSvc  = $sunshineSvc
        SunshineOk   = [bool]$sunshineExe
        AppsJsonPath = $appsJsonPath
        PrivacyOk    = $privacyOk
        MoonlightExe = $moonlightExe
        MoonlightOk  = [bool]$moonlightExe
        VddPkgOk          = $vddPkgOk
        VddOk             = $vddDriverOk
        VddErrorCode      = $vddErrCode
        MmToolOk          = $mmTool
        LocalSendOk       = [bool]$localSend
        DittoExe          = $dittoExe
        DittoOk           = [bool]$dittoExe
        DittoRunning      = $dittoRunning
    }
}

function Invoke-UpgradeInstalledComponents {
    $winget = Get-WingetCommand
    if (-not $winget) {
        Write-TuiErr "找不到 winget.exe，無法檢查更新。"
        return
    }

    $st = Get-RemoteComponentStates
    $targets = @()
    if ($st.TailscaleOk)  { $targets += @{ Name = "Tailscale"; Id = "Tailscale.Tailscale"; Dir = "" } }
    if ($st.MoonlightOk)  { $targets += @{ Name = "Moonlight"; Id = "MoonlightGameStreamingProject.Moonlight"; Dir = (Split-Path -Parent $st.MoonlightExe) } }
    if ($st.VddPkgOk)     { $targets += @{ Name = "Virtual Display Driver"; Id = "VirtualDrivers.Virtual-Display-Driver"; Dir = "" } }
    if ($st.DittoOk)      { $targets += @{ Name = "Ditto"; Id = "Ditto.Ditto"; Dir = (Split-Path -Parent $st.DittoExe) } }
    if ($st.LocalSendOk)  { $targets += @{ Name = "LocalSend"; Id = "LocalSend.LocalSend"; Dir = (Split-Path -Parent (Find-RemoteComponent -AppKey "LocalSend" -ExeName "localsend_app.exe" -RegistryDisplayPattern "*LocalSend*" -DirNamePatterns @("*LocalSend*"))) } }
    if ($st.SunshineOk)   { $targets += @{ Name = "Sunshine"; Id = "LizardByte.Sunshine"; Dir = (Split-Path -Parent $st.SunshineExe) } }

    if ($targets.Count -eq 0) {
        Write-TuiWarn "目前沒有已安裝的可更新組件。"
        return
    }

    Write-TuiBanner -Title "檢查可用更新 (winget 版本比對)"
    Write-TuiStep "正在向 winget 查詢各組件版本狀態，請稍候..."
    $rawLines = @(& $winget.Source upgrade --accept-source-agreements 2>$null)

    $upgradable = New-Object System.Collections.Generic.List[hashtable]
    foreach ($t in $targets) {
        $matchedLine = $rawLines | Where-Object { $_ -match [regex]::Escape($t.Id) } | Select-Object -First 1
        if ($matchedLine) {
            # Extract version tokens after the Winget ID
            $afterId = ($matchedLine -split [regex]::Escape($t.Id), 2)[1].Trim()
            $tokens = @($afterId -split '\s{2,}' | Where-Object { $_ })
            $curVer = if ($tokens.Count -ge 1) { $tokens[0] } else { "未知" }
            $newVer = if ($tokens.Count -ge 2) { $tokens[1] } else { "新版" }
            $upgradable.Add(@{
                Name   = $t.Name
                Id     = $t.Id
                Dir    = $t.Dir
                CurVer = $curVer
                NewVer = $newVer
            })
        }
    }

    if ($upgradable.Count -eq 0) {
        Write-TuiInfo "所有已安裝組件皆為最新版本，無需覆蓋更新！"
        return
    }

    Write-Host "`n【 偵測到以下可用更新（手動安裝或自訂版本可略過） 】" -ForegroundColor Cyan
    for ($i = 0; $i -lt $upgradable.Count; $i++) {
        $u = $upgradable[$i]
        $locNote = if ($u.Dir) { " (原路徑: $($u.Dir))" } else { "" }
        Write-Host ("  [{0}] {1} : {2} -> {3}{4}" -f ($i + 1), $u.Name, $u.CurVer, $u.NewVer, $locNote) -ForegroundColor White
    }
    Write-Host "  [A] 全部更新" -ForegroundColor Yellow
    Write-Host "  [0] 取消不更新" -ForegroundColor Gray

    $pick = (Read-TuiInput -Prompt "請輸入要更新的項目 [0-$($upgradable.Count), A]").Trim()
    if (-not $pick -or $pick -eq "0") { return }

    $toRun = @()
    if ($pick.ToUpper() -eq "A") {
        $toRun = @($upgradable)
    } else {
        $idx = 0
        if ([int]::TryParse($pick, [ref]$idx) -and $idx -ge 1 -and $idx -le $upgradable.Count) {
            $toRun = @($upgradable[$idx - 1])
        } else {
            Write-TuiErr "無效選項。"
            return
        }
    }

    foreach ($item in $toRun) {
        if ($item.Name -eq "Sunshine") {
            if (-not (Read-TuiConfirm -Prompt "更新 Sunshine 會暫時中斷遠端連線，確定繼續？" -Default $false)) { continue }
        }
        Write-TuiStep "正在更新 $($item.Name) ($($item.CurVer) -> $($item.NewVer))..."
        $upArgs = @("upgrade", "--id", $item.Id, "-e", "--accept-source-agreements", "--accept-package-agreements")
        if ($item.Dir) { $upArgs += @("--location", $item.Dir) }
        & $winget.Source @upArgs
    }
    Write-TuiInfo "更新作業完成！"
}

function Invoke-InstallSingleMenu {
    $st = Get-RemoteComponentStates
    $catalog = @(
        @{ Installed = $st.TailscaleOk; Label = "Tailscale (虛擬區網)"; Action = { Install-Tailscale } },
        @{ Installed = $st.SunshineOk;  Label = "Sunshine (被控端串流主程式)"; Action = { if (Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false) { Install-Sunshine } } },
        @{ Installed = $st.MoonlightOk; Label = "Moonlight (主控端連線程式)"; Action = { if (Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false) { Install-Moonlight } } },
        @{ Installed = $st.VddOk;       Label = "Virtual Display Driver (虛擬防窺螢幕驅動)"; Action = { Install-VirtualDisplayDriver } },
        @{ Installed = $st.MmToolOk;    Label = "MultiMonitorTool (多螢幕防窺切換工具)"; Action = { if (Confirm-InstallLocations -IncludeAppBase $false -IncludeToolsDir $true) { Install-MultiMonitorTool } } },
        @{ Installed = $st.DittoOk;     Label = "Ditto (Windows 跨機 IP 直連自動剪貼簿同步，推薦)"; Action = { if (Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false) { Install-Ditto } } },
        @{ Installed = $st.LocalSendOk; Label = "LocalSend (跨機手動傳送文字與檔案)"; Action = { if (Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false) { Install-LocalSend } } }
    )
    $missing = @($catalog | Where-Object { -not $_.Installed })
    $hasInstalled = ($st.TailscaleOk -or $st.SunshineOk -or $st.MoonlightOk -or $st.VddPkgOk -or $st.DittoOk -or $st.LocalSendOk)

    Write-TuiBanner -Title "單獨補裝 / 更新組件"
    if ($missing.Count -eq 0) {
        Write-TuiInfo "所有組件皆已安裝就緒！"
    } else {
        for ($i = 0; $i -lt $missing.Count; $i++) {
            Write-Host "  [$($i + 1)] 補裝：$($missing[$i].Label)" -ForegroundColor White
        }
    }
    if ($hasInstalled) {
        Write-Host "  [U] 檢查並更新所有已安裝組件 (winget upgrade)" -ForegroundColor Cyan
    }
    Write-Host "  [0] 返回主選單" -ForegroundColor Gray
    $hint = if ($missing.Count -gt 0 -and $hasInstalled) { "0-$($missing.Count), U" } elseif ($hasInstalled) { "U, 0" } else { "0" }
    $sub = Read-TuiInput -Prompt "請選擇操作 [$hint]"
    if ($sub -eq "0" -or -not $sub) { return }
    if ($hasInstalled -and $sub.ToUpper() -eq "U") {
        Invoke-UpgradeInstalledComponents
        return
    }
    $idx = 0
    if ([int]::TryParse($sub, [ref]$idx) -and $idx -ge 1 -and $idx -le $missing.Count) {
        & $missing[$idx - 1].Action
    } else {
        Write-TuiErr "無效選項。"
    }
}

function Invoke-UninstallMenu {
    $st = Get-RemoteComponentStates
    $entries = New-Object System.Collections.Generic.List[hashtable]

    if ($st.SunshineOk -or $st.VddOk -or $st.MmToolOk) {
        $entries.Add(@{
            Label = "全部已安裝被控端組件 (Sunshine / VDD / MultiMonitorTool)"; Color = "Yellow"
            Action = {
                if ($st.SunshineOk) { Uninstall-ViaWinget "Sunshine" "LizardByte.Sunshine" "Sunshine" | Out-Null }
                if ($st.VddOk) { Uninstall-ViaWinget "Virtual Display Driver" "VirtualDrivers.Virtual-Display-Driver" | Out-Null }
                if ($st.MmToolOk) { Remove-MultiMonitorTool }
                if ($st.TailscaleOk) {
                    if (Read-TuiConfirm -Prompt "是否一併解除安裝 Tailscale？" -Default $false) { Uninstall-ViaWinget "Tailscale" "Tailscale.Tailscale" "Tailscale" | Out-Null }
                }
            }
        })
    }
    if ($st.MoonlightOk -or $st.LocalSendOk) {
        $entries.Add(@{
            Label = "全部已安裝主控端組件 (Moonlight / LocalSend)"; Color = "Yellow"
            Action = {
                if ($st.MoonlightOk) { Uninstall-ViaWinget "Moonlight" "MoonlightGameStreamingProject.Moonlight" "Moonlight" | Out-Null }
                if ($st.LocalSendOk) { Uninstall-ViaWinget "LocalSend" "LocalSend.LocalSend" "LocalSend" | Out-Null }
                if ($st.TailscaleOk) {
                    if (Read-TuiConfirm -Prompt "是否一併解除安裝 Tailscale？" -Default $false) { Uninstall-ViaWinget "Tailscale" "Tailscale.Tailscale" "Tailscale" | Out-Null }
                }
            }
        })
    }
    if ($st.SunshineOk)  { $entries.Add(@{ Label = "單獨移除：Sunshine"; Color = "White"; Action = { Uninstall-ViaWinget "Sunshine" "LizardByte.Sunshine" "Sunshine" | Out-Null } }) }
    if ($st.MoonlightOk) { $entries.Add(@{ Label = "單獨移除：Moonlight"; Color = "White"; Action = { Uninstall-ViaWinget "Moonlight" "MoonlightGameStreamingProject.Moonlight" "Moonlight" | Out-Null } }) }
    if ($st.TailscaleOk) { $entries.Add(@{ Label = "單獨移除：Tailscale"; Color = "White"; Action = { Uninstall-ViaWinget "Tailscale" "Tailscale.Tailscale" "Tailscale" | Out-Null } }) }
    if ($st.VddOk)       { $entries.Add(@{ Label = "單獨移除：Virtual Display Driver"; Color = "White"; Action = { Uninstall-ViaWinget "Virtual Display Driver" "VirtualDrivers.Virtual-Display-Driver" | Out-Null } }) }
    if ($st.MmToolOk)     { $entries.Add(@{ Label = "單獨移除：MultiMonitorTool (並清理 User PATH)"; Color = "White"; Action = { Remove-MultiMonitorTool } }) }
    if ($st.DittoOk)      { $entries.Add(@{ Label = "單獨移除：Ditto"; Color = "White"; Action = { Uninstall-ViaWinget "Ditto" "Ditto.Ditto" "Ditto" | Out-Null } }) }
    if ($st.LocalSendOk)  { $entries.Add(@{ Label = "單獨移除：LocalSend"; Color = "White"; Action = { Uninstall-ViaWinget "LocalSend" "LocalSend.LocalSend" "LocalSend" | Out-Null } }) }

    Write-TuiBanner -Title "解除安裝 / 清理已安裝組件"
    if ($entries.Count -eq 0) {
        Write-TuiWarn "目前未偵測到任何已安裝的遠端桌面組件。"
        return
    }

    for ($i = 0; $i -lt $entries.Count; $i++) {
        Write-Host "  [$($i + 1)] $($entries[$i].Label)" -ForegroundColor $entries[$i].Color
    }
    Write-Host "  [0] 返回主選單" -ForegroundColor Gray
    $sub = Read-TuiInput -Prompt "請選擇要解除安裝的項目 [0-$($entries.Count)]"
    if ($sub -eq "0" -or -not $sub) { return }
    $idx = 0
    if ([int]::TryParse($sub, [ref]$idx) -and $idx -ge 1 -and $idx -le $entries.Count) {
        & $entries[$idx - 1].Action
    } else {
        Write-TuiErr "無效選項。"
    }
}

function Confirm-InstallLocations {
    param(
        [bool]$IncludeAppBase = $true,
        [bool]$IncludeToolsDir = $true
    )

    Write-Host "`n【安裝目標目錄確認】" -ForegroundColor Cyan
    if ($IncludeAppBase)  { Write-Host "  - 應用程式目錄 (Sunshine / Moonlight / LocalSend) : $global:AppBaseDir" -ForegroundColor White }
    if ($IncludeToolsDir) { Write-Host "  - 可攜工具目錄 (MultiMonitorTool / VDD)           : $global:ToolsDir" -ForegroundColor White }

    if (Read-TuiConfirm -Prompt "是否需要變更上述安裝目錄？" -Default $false) {
        if ($IncludeAppBase) {
            $newApp = Read-TuiInput -Prompt "請輸入新的應用程式基底目錄" -Default $global:AppBaseDir -TrimQuotes
            if ($newApp -and $newApp -ne $global:AppBaseDir) {
                $global:AppBaseDir = $newApp
                Set-SavedAppPath -AppName "RemoteAppBase" -Path $global:AppBaseDir | Out-Null
            }
        }
        if ($IncludeToolsDir) {
            $newTools = Read-TuiInput -Prompt "請輸入新的可攜工具目錄" -Default $global:ToolsDir -TrimQuotes
            if ($newTools -and $newTools -ne $global:ToolsDir) {
                $global:ToolsDir = $newTools
                Set-SavedAppPath -AppName "RemoteDesktop" -Path $global:ToolsDir | Out-Null
            }
        }
        Write-TuiInfo "已更新並記憶目標目錄。"
    }

    # Check write access before downloading anything: a directory under Program Files
    # without elevation used to fail halfway through the setup with "Access denied".
    $dirs = @()
    if ($IncludeAppBase)  { $dirs += $global:AppBaseDir }
    if ($IncludeToolsDir) { $dirs += $global:ToolsDir }
    return (Grant-DirWriteAccess $dirs)
}

# Make sure the current user can write the given directories, creating them if
# needed. Returns $false (after an error message) when that is not possible.
function Grant-DirWriteAccess([string[]]$Dirs) {
    $denied = @($Dirs | Where-Object { -not (Test-DirWritable $_) })
    if ($denied.Count -eq 0) { return $true }

    # Like the other privileged steps of this tool, use a single UAC prompt instead of
    # requiring the whole tool to run elevated: create the directory and give the
    # current user modify rights on it, then continue unelevated.
    if (-not (Test-IsAdministrator)) {
        $user = "$env:USERDOMAIN\$env:USERNAME"
        $cmds = @($denied | ForEach-Object {
            "New-Item -ItemType Directory -Force -Path '$_' | Out-Null; icacls '$_' /grant '${user}:(OI)(CI)M' | Out-Null"
        })
        $cmds += 'exit $LASTEXITCODE'
        if (Invoke-ElevatedPowerShellCommand -Command ($cmds -join '; ') -Description "建立安裝目錄並開放寫入") {
            $denied = @($denied | Where-Object { -not (Test-DirWritable $_) })
            if ($denied.Count -eq 0) {
                Write-TuiInfo "已建立安裝目錄並開放目前使用者寫入。"
                return $true
            }
        }
    }
    Write-TuiErr "無法寫入安裝目錄：$($denied -join '、')。請改選其他目錄（例如 C:\MyAPP 底下）。"
    return $false
}

function Test-DirWritable([string]$Dir) {
    try {
        if (-not (Test-Path $Dir)) { New-Item -ItemType Directory -Path $Dir -Force -ErrorAction Stop | Out-Null }
        $probe = Join-Path $Dir ".write-test-$PID"
        [System.IO.File]::WriteAllText($probe, "")
        Remove-Item $probe -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        return $false
    }
}

function Test-IsAdministrator {
    return ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Invoke-ElevatedPowerShellCommand {
    param([string]$Command, [string]$Description)
    Write-TuiStep "正在請求系統管理員權限 (UAC) $Description..."
    try {
        $proc = Start-Process "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$Command`"" -Verb RunAs -WindowStyle Hidden -Wait -PassThru
        return ($proc -and $proc.ExitCode -eq 0)
    } catch {
        return $false
    }
}

function Set-SunshineFirewallAndNetwork {
    Write-TuiStep "正在檢查 Tailscale 網卡設定檔與 Sunshine 防火牆規則..."
    try {
        $tsProfile = Get-NetConnectionProfile -InterfaceAlias "Tailscale" -ErrorAction SilentlyContinue
        $needTsPrivate = $false
        if ($tsProfile) {
            if ($tsProfile.NetworkCategory -ne "Private") {
                $needTsPrivate = $true
            } else {
                Write-TuiInfo "Tailscale 網卡已為 Private。"
            }
        } else {
            Write-TuiWarn "尚未偵測到作用中的 Tailscale 網卡，略過網路設定檔切換。"
        }

        $needTcp = -not (Get-NetFirewallRule -DisplayName "Sunshine Streaming TCP" -ErrorAction SilentlyContinue)
        $needUdp = -not (Get-NetFirewallRule -DisplayName "Sunshine Streaming UDP" -ErrorAction SilentlyContinue)

        if (-not $needTsPrivate -and -not $needTcp -and -not $needUdp) {
            Write-TuiInfo "Sunshine 防火牆通訊埠放行就緒！"
            return
        }

        $cmds = New-Object System.Collections.Generic.List[string]
        if ($needTsPrivate) {
            $cmds.Add("Set-NetConnectionProfile -InterfaceAlias 'Tailscale' -NetworkCategory Private -ErrorAction Stop")
        }
        if ($needTcp) {
            $cmds.Add("New-NetFirewallRule -DisplayName 'Sunshine Streaming TCP' -Direction Inbound -Protocol TCP -LocalPort 47984,47989,48010 -Action Allow -Profile Any -ErrorAction Stop | Out-Null")
        }
        if ($needUdp) {
            $cmds.Add("New-NetFirewallRule -DisplayName 'Sunshine Streaming UDP' -Direction Inbound -Protocol UDP -LocalPort 47998-48010 -Action Allow -Profile Any -ErrorAction Stop | Out-Null")
        }

        if (Test-IsAdministrator) {
            Invoke-Expression ($cmds -join "; ")
            $ok = $true
        } else {
            $ok = Invoke-ElevatedPowerShellCommand -Command ($cmds -join "; ") -Description "設定 Tailscale 私人網路與 Sunshine 防火牆"
        }

        if ($ok) {
            if ($needTsPrivate) { Write-TuiInfo "已將 Tailscale 網卡設為 Private（私人網路）。" }
            if ($needTcp) { Write-TuiInfo "已新增防火牆規則：Sunshine Streaming TCP (47984,47989,48010)" }
            if ($needUdp) { Write-TuiInfo "已新增防火牆規則：Sunshine Streaming UDP (47998-48010)" }
            Write-TuiInfo "Sunshine 防火牆通訊埠放行就緒！"
        } else {
            Write-TuiWarn "未完成 UAC 授權，無法變更 Tailscale 網路設定檔或防火牆規則。"
        }
    } catch {
        Write-TuiWarn "設定網路設定檔或防火牆失敗：$($_.Exception.Message)"
    }
}

# Full setup only installs what is missing; updating installed components is the
# job of the "version update" menu item.
function Invoke-IfMissing([bool]$Installed, [string]$Name, [scriptblock]$Install) {
    if ($Installed) {
        Write-TuiInfo "$Name 已安裝，略過（需要更新請用「版本更新」）。"
    } else {
        & $Install
    }
}

function Invoke-HostFullSetup {
    if (-not (Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $true)) { return }
    Write-TuiStep "開始被控端 (Host) 完整配置：Tailscale + Sunshine + 虛擬螢幕 + MultiMonitorTool"
    $st = Get-RemoteComponentStates
    Invoke-IfMissing $st.TailscaleOk "Tailscale" { Install-Tailscale }
    Invoke-IfMissing $st.SunshineOk "Sunshine" { Install-Sunshine }
    Invoke-IfMissing $st.MmToolOk "MultiMonitorTool" { Install-MultiMonitorTool }
    if ($st.VddPkgOk -or $st.VddOk) {
        Write-TuiInfo "Virtual Display Driver 已安裝，略過。"
    } elseif (Read-TuiConfirm -Prompt "是否一併安裝 Virtual Display Driver (連線自動關實體螢幕防窺用)？" -Default $true) {
        Install-VirtualDisplayDriver
    }
    if ($st.DittoOk) {
        Write-TuiInfo "Ditto 已安裝，略過。"
    } elseif (Read-TuiConfirm -Prompt "是否一併安裝 Ditto (支援跨 Tailscale 自動同步 Ctrl+C / Ctrl+V)？" -Default $true) {
        Install-Ditto
    }
    Set-SunshineFirewallAndNetwork
    Write-TuiInfo "被控端組件部署完成！記得登入 Tailscale 並開啟「Run unattended」，以及打開 https://localhost:47990 初始化 Sunshine。"
}

function Invoke-ClientFullSetup {
    if (-not (Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false)) { return }
    Write-TuiStep "開始主控端 (Client) 完整配置：Tailscale + Moonlight"
    $st = Get-RemoteComponentStates
    Invoke-IfMissing $st.TailscaleOk "Tailscale" { Install-Tailscale }
    Invoke-IfMissing $st.MoonlightOk "Moonlight" { Install-Moonlight }
    if ($st.DittoOk) {
        Write-TuiInfo "Ditto 已安裝，略過。"
    } elseif (Read-TuiConfirm -Prompt "是否一併安裝 Ditto (支援跨 Tailscale 自動同步 Ctrl+C / Ctrl+V)？" -Default $true) {
        Install-Ditto
    }
    if ($st.LocalSendOk) {
        Write-TuiInfo "LocalSend 已安裝，略過。"
    } elseif (Read-TuiConfirm -Prompt "是否一併安裝 LocalSend (跨設備手動傳檔/傳字用)？" -Default $false) {
        Install-LocalSend
    }
    Write-TuiInfo "主控端組件部署完成！登入同一個 Tailscale 帳號後，在 Moonlight 輸入被控端 100.x.y.z 即可配對。"
}

function Get-FriendlyMonitorList {
    $mmExe = Join-Path $global:ToolsDir "MultiMonitorTool.exe"
    $monitors = New-Object System.Collections.Generic.List[hashtable]

    if (Test-Path $mmExe) {
        $tmpCsv = Join-Path $env:TEMP "ts_monitors_$PID.csv"
        try {
            $mmRun = Invoke-NativeWithTimeout -FilePath $mmExe -Arguments "/scomma `"$tmpCsv`"" -TimeoutMs 5000
            if ($mmRun.TimedOut) { Write-TuiWarn "MultiMonitorTool 查詢逾時，改用系統螢幕資訊" }
            if (Test-Path $tmpCsv) {
                $rows = Import-Csv $tmpCsv -Encoding Default
                foreach ($r in $rows) {
                    if (-not $r.Name) { continue }
                    $mName = if ($r.'Monitor Name') { $r.'Monitor Name' } else { "一般顯示器" }
                    $adapter = if ($r.Adapter) { $r.Adapter } else { "" }
                    $res = if ($r.Resolution) { $r.Resolution } else { "未知解析度" }
                    $isPrimary = ($r.Primary -eq "Yes")
                    $isVirtual = ($mName -match "Virtual|MttVDD|VDD|IddSample") -or ($adapter -match "Virtual|MttVDD|VDD|IddSample")
                    $monitors.Add(@{
                        Device    = $r.Name
                        MonitorId = $(if ($r.'Monitor ID') { [string]$r.'Monitor ID' } else { "" })
                        Label     = $mName
                        Adapter   = $adapter
                        Res       = $res
                        Primary   = $isPrimary
                        IsVirtual = $isVirtual
                    })
                }
            }
        } catch {
        } finally {
            if (Test-Path $tmpCsv) { Remove-Item $tmpCsv -Force -ErrorAction SilentlyContinue }
        }
    }

    if ($monitors.Count -eq 0) {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        foreach ($s in [System.Windows.Forms.Screen]::AllScreens) {
            $monitors.Add(@{
                Device    = $s.DeviceName
                MonitorId = ""
                Label     = $(if ($s.Primary) { "主要顯示器" } else { "延伸顯示器" })
                Adapter   = ""
                Res       = "$($s.Bounds.Width)x$($s.Bounds.Height)"
                Primary   = $s.Primary
                IsVirtual = $false
            })
        }
    }

    return $monitors
}

# On a hybrid-GPU laptop the VDD renders on whichever GPU Windows picks for it
# ("default"), usually the integrated one, while Sunshine encodes on the
# discrete GPU: captured frames never reach the encoder and the stream has no
# video ("Couldn't find any working encoder matching [nvenc]"). Returns the
# discrete GPU to pin the VDD to, or $null on single-GPU machines.
function Get-VddRenderGpu {
    $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -and $_.Name -notmatch 'Virtual|VDD|IddSample|GameViewer|Basic Display|Basic Render|Parsec|Remote' } |
        ForEach-Object { $_.Name } | Select-Object -Unique)
    if ($gpus.Count -lt 2) { return $null }
    foreach ($pattern in @('NVIDIA', 'Radeon.*\bRX\b|Radeon Pro', 'Intel.*\bArc\b')) {
        $hit = $gpus | Where-Object { $_ -match $pattern } | Select-Object -First 1
        if ($hit) { return [string]$hit }
    }
    return $null
}

function Add-VddCustomResolution {
    param([int]$Width, [int]$Height)

    $xmlCandidates = New-Object System.Collections.Generic.List[string]
    $pkgCandidates = New-Object System.Collections.Generic.List[string]
    foreach ($root in @("$env:LOCALAPPDATA\Microsoft\WinGet\Packages\VirtualDrivers.Virtual-Display-Driver*", (Join-Path $global:ToolsDir "VirtualDisplayDriver"))) {
        if (-not (Test-Path $root)) { continue }
        Get-ChildItem -Path $root -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq "vdd_settings.xml" } | ForEach-Object {
            $pkgCandidates.Add($_.FullName)
        }
    }

    $primaryVddXml = "C:\VirtualDisplayDriver\vdd_settings.xml"
    if (-not (Test-Path $primaryVddXml) -and $pkgCandidates.Count -gt 0) {
        try {
            $tpl = $pkgCandidates | Where-Object { $_ -match "\\Dependencies\\vdd_settings\.xml$" } | Select-Object -First 1
            if (-not $tpl) { $tpl = $pkgCandidates[0] }
            $vddDir = Split-Path $primaryVddXml -Parent
            if (-not (Test-Path $vddDir)) { New-Item -ItemType Directory -Path $vddDir -Force | Out-Null }
            if (Write-TextFileWithUac -Path $primaryVddXml -Text ([System.IO.File]::ReadAllText($tpl))) {
                Write-TuiInfo "已建立 VDD 預設設定檔：$primaryVddXml"
            }
        } catch {
            Write-TuiWarn "建立 VDD 設定檔失敗：$($_.Exception.Message)"
        }
    }

    if (Test-Path $primaryVddXml) { $xmlCandidates.Add($primaryVddXml) }
    foreach ($p in $pkgCandidates) { $xmlCandidates.Add($p) }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $primaryModified = $false
    $renderGpu = Get-VddRenderGpu
    foreach ($xmlPath in ($xmlCandidates | Select-Object -Unique)) {
        try {
            [xml]$doc = [System.IO.File]::ReadAllText($xmlPath, $utf8NoBom)
            $resNode = $doc.vdd_settings.resolutions
            if (-not $resNode) { continue }
            $changed = $false
            # Only replace "default": a GPU the user picked themselves is kept.
            $gpuNode = $doc.vdd_settings.SelectSingleNode('gpu/friendlyname')
            if ($renderGpu -and $gpuNode -and $gpuNode.InnerText -eq 'default') {
                $gpuNode.InnerText = $renderGpu
                $changed = $true
                Write-TuiInfo "偵測到多張顯示卡：虛擬螢幕改由 $renderGpu 產生畫面 (Sunshine 才能擷取並編碼)"
            }
            $exists = $resNode.resolution | Where-Object { [int]$_.width -eq $Width -and [int]$_.height -eq $Height }
            if (-not $exists) {
                $newRes = $doc.CreateElement("resolution")
                $wEl = $doc.CreateElement("width"); $wEl.InnerText = "$Width"
                $hEl = $doc.CreateElement("height"); $hEl.InnerText = "$Height"
                $rEl = $doc.CreateElement("refresh_rate"); $rEl.InnerText = "60"
                $null = $newRes.AppendChild($wEl)
                $null = $newRes.AppendChild($hEl)
                $null = $newRes.AppendChild($rEl)
                $null = $resNode.AppendChild($newRes)
                $changed = $true
            }
            # C:\VirtualDisplayDriver may have been created elevated by the VDD installer.
            if ($changed -and (Write-TextFileWithUac -Path $xmlPath -Text $doc.OuterXml)) {
                Write-TuiInfo "已更新 VDD 設定 (${Width}x${Height})：$xmlPath"
                if ($xmlPath -eq $primaryVddXml) { $primaryModified = $true }
            }
        } catch {
            Write-TuiWarn "更新 VDD 設定檔失敗：${xmlPath}：$($_.Exception.Message)"
        }
    }

    if ($primaryModified) {
        try {
            $pnpOut = & pnputil.exe /enum-devices /class Display /connected 2>$null
            $vddInstanceId = $null
            $curId = $null
            foreach ($line in $pnpOut) {
                if ($line -match '^\s*Instance ID:\s*(.+)$') { $curId = $Matches[1].Trim() }
                elseif ($line -match 'Virtual Display Driver' -and $curId) { $vddInstanceId = $curId; break }
            }
            if ($vddInstanceId) {
                if (Test-IsAdministrator) {
                    $resOut = & pnputil.exe /restart-device "$vddInstanceId" 2>&1 | Out-String
                    if ($LASTEXITCODE -eq 0 -and $resOut -notmatch 'Access is denied|Failed') {
                        Write-TuiInfo "已重新載入 VDD 虛擬顯示卡，${Width}x${Height} 已立即生效。"
                    } else {
                        Write-TuiWarn "重載 VDD 驅動失敗，請重開機或於裝置管理員停用/啟用 Virtual Display Driver。"
                    }
                } else {
                    Write-TuiStep "正在請求系統管理員權限 (UAC) 重新載入 VDD 虛擬顯示卡..."
                    $proc = Start-Process "pnputil.exe" -ArgumentList "/restart-device `"$vddInstanceId`"" -Verb RunAs -WindowStyle Hidden -Wait -PassThru
                    if ($proc -and $proc.ExitCode -eq 0) {
                        Write-TuiInfo "已提權重新載入 VDD 虛擬顯示卡，${Width}x${Height} 已立即生效。"
                    } else {
                        Write-TuiWarn "未完成重載 VDD 驅動，請重開機或於裝置管理員停用/啟用 Virtual Display Driver。"
                    }
                }
            }
        } catch { }
    }
}

# Run one program elevated, prompting UAC only when the tool itself is not elevated.
# Returns the exit code, or -1 when UAC was declined.
function Invoke-ElevatedProcess([string]$FilePath, [string]$Arguments) {
    try {
        if (Test-IsAdministrator) {
            $p = Start-Process -FilePath $FilePath -ArgumentList $Arguments -WindowStyle Hidden -Wait -PassThru
        } else {
            $p = Start-Process -FilePath $FilePath -ArgumentList $Arguments -Verb RunAs -WindowStyle Hidden -Wait -PassThru
        }
        if ($p) { return $p.ExitCode }
    } catch { }
    return -1
}

# Task XML for a task that runs as the current user, interactive, with highest
# privileges. Registering such a task needs elevation, so it goes through schtasks.
function New-TaskXml {
    param(
        [string]$Command,
        [string]$Arguments,
        [string]$MultipleInstances = "IgnoreNew",
        [string]$ExecutionTimeLimit = "PT72H",
        [switch]$AtLogOn
    )
    $user = [System.Security.SecurityElement]::Escape("$env:USERDOMAIN\$env:USERNAME")
    $cmd  = [System.Security.SecurityElement]::Escape($Command)
    $argXml = [System.Security.SecurityElement]::Escape($Arguments)
    $triggers = if ($AtLogOn) { "  <Triggers><LogonTrigger><Enabled>true</Enabled><UserId>$user</UserId></LogonTrigger></Triggers>`r`n" } else { "" }
    return "<?xml version=`"1.0`" encoding=`"UTF-16`"?>`r`n" +
        "<Task version=`"1.2`" xmlns=`"http://schemas.microsoft.com/windows/2004/02/mit/task`">`r`n" +
        $triggers +
        "  <Principals><Principal id=`"Author`"><UserId>$user</UserId><LogonType>InteractiveToken</LogonType><RunLevel>HighestAvailable</RunLevel></Principal></Principals>`r`n" +
        "  <Settings><MultipleInstancesPolicy>$MultipleInstances</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><ExecutionTimeLimit>$ExecutionTimeLimit</ExecutionTimeLimit><Enabled>true</Enabled></Settings>`r`n" +
        "  <Actions Context=`"Author`"><Exec><Command>$cmd</Command><Arguments>$argXml</Arguments></Exec></Actions>`r`n" +
        "</Task>"
}

function Register-TaskFromXml([string]$TaskName, [string]$Xml) {
    $tmp = Join-Path $env:TEMP "ts-task-$TaskName.xml"
    [System.IO.File]::WriteAllText($tmp, $Xml, [System.Text.Encoding]::Unicode)
    $code = Invoke-ElevatedProcess "schtasks.exe" "/Create /TN `"$TaskName`" /XML `"$tmp`" /F"
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    return ($code -eq 0)
}

function Remove-TaskElevated([string]$TaskName) {
    if (-not (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)) { return }
    Invoke-ElevatedProcess "schtasks.exe" "/Delete /TN `"$TaskName`" /F" | Out-Null
}

# Write a UTF-8 (no BOM) text file. When the location needs administrator rights
# (e.g. Sunshine's config under Program Files), write a temp copy and move it into
# place -- together with the optional backup -- in one UAC prompt.
function Write-TextFileWithUac([string]$Path, [string]$Text, [string]$BackupPath = "") {
    $enc = New-Object System.Text.UTF8Encoding($false)
    try {
        if ($BackupPath -and (Test-Path $Path)) { Copy-Item -LiteralPath $Path -Destination $BackupPath -Force -ErrorAction Stop }
        [System.IO.File]::WriteAllText($Path, $Text, $enc)
        return $true
    } catch [System.UnauthorizedAccessException] {
    } catch {
        if ($_.Exception -isnot [System.UnauthorizedAccessException] -and $_.Exception.InnerException -isnot [System.UnauthorizedAccessException]) {
            Write-TuiErr "寫入 $Path 失敗：$($_.Exception.Message)"
            return $false
        }
    }
    $tmp = Join-Path $env:TEMP ("ts-" + [System.IO.Path]::GetFileName($Path) + ".tmp")
    [System.IO.File]::WriteAllText($tmp, $Text, $enc)
    $cmd = "Copy-Item -LiteralPath '$tmp' -Destination '$Path' -Force"
    if ($BackupPath -and (Test-Path $Path)) {
        $cmd = "Copy-Item -LiteralPath '$Path' -Destination '$BackupPath' -Force; $cmd"
    }
    $ok = Invoke-ElevatedPowerShellCommand -Command $cmd -Description "寫入 $([System.IO.Path]::GetFileName($Path))"
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    if (-not $ok) { Write-TuiErr "寫入 $Path 失敗（需要同意 UAC）。" }
    return $ok
}

function Restart-SunshineServiceWithUac {
    if (Test-IsAdministrator) {
        try {
            Set-SunshineServiceRecovery
            Restart-Service "SunshineService" -Force -ErrorAction Stop
            Write-TuiInfo "SunshineService 已重啟並套用新設定！"
        } catch {
            Write-TuiWarn "重啟 SunshineService 失敗：$($_.Exception.Message)"
        }
    } else {
        # One UAC prompt for both the recovery policy and the restart.
        $elevCmd = "sc.exe failure SunshineService reset= 86400 actions= restart/5000/restart/10000/restart/30000 | Out-Null; Restart-Service 'SunshineService' -Force"
        if (Invoke-ElevatedPowerShellCommand -Command $elevCmd -Description "重啟 SunshineService") {
            Write-TuiInfo "SunshineService 已提權重啟並套用新設定！"
        } else {
            Write-TuiWarn "未完成提權重啟，請確認 UAC 授權或手動重啟 SunshineService。"
        }
    }
}

function Register-MonitorRestoreHotkey {
    param([string]$RestoreBatPath)
    $taskName = "RemoteDesktop-RestoreMonitors"
    $scPath = Join-Path ([Environment]::GetFolderPath('Programs')) "還原實體螢幕 (RemoteDesktop).lnk"
    $xml = New-TaskXml -Command "cmd.exe" -Arguments "/c `"$RestoreBatPath`"" -AtLogOn
    if (Register-TaskFromXml $taskName $xml) {
        Write-TuiInfo "已註冊免 UAC 還原排程：$taskName (登入自動還原 + 隨按即跑)"
    } else {
        Write-TuiWarn "註冊還原排程失敗（需要同意 UAC）：$taskName"
    }
    try {
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($scPath)
        $sc.TargetPath = "schtasks.exe"
        $sc.Arguments = "/run /tn `"$taskName`""
        $sc.WindowStyle = 7
        $sc.Hotkey = "Ctrl+Alt+Shift+R"
        $sc.Description = "Force restore physical monitors without UAC"
        $sc.Save()
        Write-TuiInfo "已綁定全域急救熱鍵：Ctrl + Alt + Shift + R"
    } catch {
        Write-TuiWarn "建立全域快捷鍵捷徑失敗：$($_.Exception.Message)"
    }
}

function Unregister-MonitorRestoreHotkey {
    $taskName = "RemoteDesktop-RestoreMonitors"
    $scPath = Join-Path ([Environment]::GetFolderPath('Programs')) "還原實體螢幕 (RemoteDesktop).lnk"
    Remove-TaskElevated $taskName
    if (Test-Path $scPath) { Remove-Item $scPath -Force -ErrorAction SilentlyContinue }
}

# Set-DisplayPrivacy.ps1 starts its watchdog through this on-demand task so the watchdog
# runs outside Sunshine's process tree and survives Sunshine stopping or crashing.
function Register-PrivacyWatchdogTask {
    param([string]$CtlPath, [string]$ConfigPath)
    $taskName = "RemoteDesktop-PrivacyWatchdog"
    $arg = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$CtlPath`" -Action watchdog -ConfigPath `"$ConfigPath`""
    # Parallel: never let Task Scheduler kill a running watchdog, which may be in the
    # middle of restarting Sunshine; an outdated watchdog exits by itself once its session ends.
    # PT0S: no execution time limit.
    $xml = New-TaskXml -Command "powershell.exe" -Arguments $arg -MultipleInstances "Parallel" -ExecutionTimeLimit "PT0S"
    if (Register-TaskFromXml $taskName $xml) {
        Write-TuiInfo "已註冊防窺 Watchdog 排程：${taskName}（在 Sunshine 程序樹之外執行）"
    } else {
        Write-TuiWarn "註冊 Watchdog 排程失敗（需要同意 UAC），將退回由 Sunshine 直接啟動。"
    }
}

function Unregister-PrivacyWatchdogTask {
    Remove-TaskElevated "RemoteDesktop-PrivacyWatchdog"
}

function Set-SunshinePrivacyMode {
    param([bool]$Enable)
    # Writes scripts and settings into the tools directory.
    if (-not (Grant-DirWriteAccess @($global:ToolsDir))) { return }

    $st = Get-RemoteComponentStates
    if (-not $st.AppsJsonPath -or -not (Test-Path $st.AppsJsonPath)) {
        Write-TuiErr "找不到 Sunshine config\apps.json，請確認 Sunshine 已安裝並初始化。"
        return
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $raw = [System.IO.File]::ReadAllText($st.AppsJsonPath, $utf8NoBom)
    $json = $raw | ConvertFrom-Json

    $desktop = $json.apps | Where-Object { $_.name -eq "Desktop" } | Select-Object -First 1
    if (-not $desktop) {
        Write-TuiErr "apps.json 中找不到 Desktop 項目。"
        return
    }

    if ($Enable) {
        if (-not $st.MmToolOk) {
            Write-TuiWarn "尚未安裝 MultiMonitorTool.exe，正在自動補裝..."
            Install-MultiMonitorTool
        }
        $mmExe = Join-Path $global:ToolsDir "MultiMonitorTool.exe"
        $mons = @(Get-FriendlyMonitorList)
        $virtualMons = @($mons | Where-Object { $_.IsVirtual })
        $physMonsCheck = @($mons | Where-Object { -not $_.IsVirtual })

        if ($virtualMons.Count -ge 1 -and $physMonsCheck.Count -eq 0) {
            Write-TuiErr "偵測到目前正處於「防窺連線中」（實體螢幕已關閉，僅虛擬螢幕啟用中）。"
            Write-TuiWarn "為避免覆蓋正常的實體螢幕設定，請先結束遠端連線、待實體螢幕亮起後再重新執行此設定！"
            return
        }

        $origPrimary = ($physMonsCheck | Where-Object { $_.Primary } | Select-Object -First 1).Device
        if (-not $origPrimary -and $physMonsCheck.Count -gt 0) { $origPrimary = $physMonsCheck[0].Device }

        if (-not (Test-Path $global:ToolsDir)) {
            New-Item -ItemType Directory -Path $global:ToolsDir -Force | Out-Null
        }
        $normalCfg = Join-Path $global:ToolsDir "monitors-normal.cfg"
        if ($physMonsCheck.Count -ge 1 -and $virtualMons.Count -eq 0) {
            & $mmExe /SaveConfig $normalCfg
        }

        $tempEnabledVddId = ""
        if ($virtualMons.Count -eq 0) {
            $disabledVdd = Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue | Where-Object { ($_.FriendlyName -match "MttVDD|Virtual Display Driver") -and ($_.FriendlyName -notmatch "GameViewer") -and ($_.Status -ne "OK") } | Select-Object -First 1
            if ($disabledVdd) {
                $tempEnabledVddId = $disabledVdd.InstanceId
                Write-TuiStep "偵測到虛擬螢幕裝置目前處於停用狀態，正在暫時啟用以進行配對..."
                $enExit = Invoke-ElevatedProcess "pnputil.exe" "/enable-device `"$tempEnabledVddId`""
                if ($enExit -eq -1) {
                    Write-TuiErr "啟用虛擬螢幕裝置失敗：系統管理員權限 (UAC) 被取消或無法取得。"
                    Write-TuiWarn "請重新執行並在 UAC 視窗按「是」，或到裝置管理員手動啟用「$($disabledVdd.FriendlyName)」。"
                    return
                }
                # The driver needs a moment to publish its monitor after the device starts.
                $sw = [System.Diagnostics.Stopwatch]::StartNew()
                do {
                    Start-Sleep -Milliseconds 500
                    $vddNow = Get-PnpDevice -InstanceId $tempEnabledVddId -ErrorAction SilentlyContinue
                } while (($vddNow.Status -ne "OK") -and $sw.ElapsedMilliseconds -lt 8000)
                if ($vddNow.Status -ne "OK") {
                    Write-TuiErr "虛擬螢幕裝置仍未啟用 (pnputil 結束碼 $enExit，狀態 $($vddNow.Status))。"
                    if (-not (Repair-VddDevice $tempEnabledVddId)) {
                        Write-TuiWarn "請到裝置管理員 > 顯示卡，確認「$($disabledVdd.FriendlyName)」的狀態後再試。"
                        return
                    }
                }
                Start-Sleep -Seconds 2
                # Prevent Windows from keeping VDD as the only/primary display during setup
                & DisplaySwitch.exe /extend | Out-Null
                Start-Sleep -Seconds 1
                if ($origPrimary) {
                    & $mmExe /SetPrimary $origPrimary | Out-Null
                    Start-Sleep -Milliseconds 500
                }
                $mons = @(Get-FriendlyMonitorList)
                $virtualMons = @($mons | Where-Object { $_.IsVirtual })
            }
        }

        if ($virtualMons.Count -eq 0) {
            Write-TuiWarn "目前尚未偵測到任何啟用中的虛擬螢幕！"
            if (Read-TuiConfirm -Prompt "是否立即安裝 / 啟用 Virtual Display Driver？" -Default $true) {
                Install-VirtualDisplayDriver
                $mons = @(Get-FriendlyMonitorList)
                $virtualMons = @($mons | Where-Object { $_.IsVirtual })
            }
        }

        if ($virtualMons.Count -eq 0) {
            Write-TuiErr "仍偵測不到虛擬螢幕，無法設定防窺模式。"
            Write-TuiWarn "請到裝置管理員 > 顯示卡，確認「Virtual Display Driver」已啟用且沒有錯誤，再重新執行。"
            return
        }

        if ($mons.Count -lt 2) {
            Write-TuiErr "至少需要 1 顆實體螢幕與 1 顆虛擬螢幕才能切換防窺模式（目前僅偵測到 $($mons.Count) 顆）。"
            return
        }

        Write-Host "`n【 已自動偵測到以下螢幕 】" -ForegroundColor Cyan
        for ($i = 0; $i -lt $mons.Count; $i++) {
            $m = $mons[$i]
            $kindTag = if ($m.IsVirtual) { "[虛擬]" } else { "[實體]" }
            $priTag = if ($m.Primary) { " [主螢幕]" } else { "" }
            $adapterInfo = if ($m.Adapter) { " - $($m.Adapter)" } else { "" }
            $color = if ($m.IsVirtual) { "Green" } else { "White" }
            Write-Host ("  [{0}] {1} | {2}{3}{4} {5}" -f ($i + 1), $m.Res, $m.Label, $adapterInfo, $priTag, $kindTag) -ForegroundColor $color
        }

        $vddDisp = ""
        if ($virtualMons.Count -ge 1) {
            $vIdx0 = [Array]::IndexOf($mons, $virtualMons[0]) + 1
            Write-Host "`n已自動偵測到虛擬螢幕 [$vIdx0]，遠端連線時只保留這顆。" -ForegroundColor Green
            if (Read-TuiConfirm -Prompt "是否使用這顆作為虛擬螢幕？" -Default $true) {
                $vddDisp = $virtualMons[0].Device
            }
        }

        if (-not $vddDisp) {
            $vPick = Read-TuiInput -Prompt "請輸入要當作「虛擬螢幕」的編號 [1-$($mons.Count)]"
            $vIdx = 0
            if (-not [int]::TryParse($vPick, [ref]$vIdx) -or $vIdx -lt 1 -or $vIdx -gt $mons.Count) {
                Write-TuiErr "無效的螢幕編號。"
                return
            }
            $vddDisp = $mons[$vIdx - 1].Device
        }

        $physMons = @($mons | Where-Object { $_.Device -ne $vddDisp -and -not $_.IsVirtual })
        if ($physMons.Count -eq 0) {
            Write-TuiErr "沒有可關閉的實體螢幕，已取消。"
            return
        }

        # 三種模式，選擇以 Monitor ID 記錄（\\.\DISPLAYn 編號可能變動）：
        #   all  - 全部關閉（含之後新接的螢幕）
        #   only - 只關閉指定的螢幕
        #   keep - 全部關閉，但保留指定的螢幕
        Write-Host "`n連線時實體螢幕要怎麼處理？" -ForegroundColor Cyan
        Write-Host "  [1] 全部關閉（建議；之後新接的螢幕也會關）"
        Write-Host "  [2] 只關閉指定的螢幕"
        Write-Host "  [3] 全部關閉，但保留指定的螢幕"
        $modePick = Read-TuiInput -Prompt "請選擇 [1-3]" -Default "1"
        $physMode = switch ($modePick.Trim()) { "2" { "only" } "3" { "keep" } default { "all" } }

        $selected = @()
        if ($physMode -ne "all") {
            Write-Host "`n【 實體螢幕 】" -ForegroundColor Cyan
            for ($i = 0; $i -lt $physMons.Count; $i++) {
                $m = $physMons[$i]
                $priTag = if ($m.Primary) { " [主螢幕]" } else { "" }
                Write-Host ("  [{0}] {1} | {2}{3} ({4})" -f ($i + 1), $m.Res, $m.Label, $priTag, $m.Device)
            }
            $action = if ($physMode -eq "only") { "要關閉" } else { "要保留（不關閉）" }
            $pPickRaw = Read-TuiInput -Prompt "請輸入${action}的螢幕編號（多顆以空白或逗號分隔）"
            # De-duplicate by index: Select-Object -Unique would treat different hashtables as equal.
            $pickedIdx = @()
            foreach ($tok in ($pPickRaw -split '[\s,]+')) {
                $pIdx = 0
                if ([int]::TryParse($tok, [ref]$pIdx) -and $pIdx -ge 1 -and $pIdx -le $physMons.Count -and $pickedIdx -notcontains $pIdx) {
                    $pickedIdx += $pIdx
                }
            }
            $selected = @($pickedIdx | ForEach-Object { $physMons[$_ - 1] })
            if ($selected.Count -eq 0) {
                Write-TuiErr "未選擇任何螢幕，已取消。"
                return
            }
            if (@($selected | Where-Object { -not $_.MonitorId }).Count -gt 0) {
                Write-TuiErr "無法取得所選螢幕的 Monitor ID（MultiMonitorTool 未回報），已取消。"
                return
            }
            if ($physMode -eq "keep" -and $selected.Count -ge $physMons.Count) {
                Write-TuiErr "所有實體螢幕都被保留，連線時不會關閉任何螢幕，已取消。"
                return
            }
        }

        $physIds = @($selected | ForEach-Object { $_.MonitorId })
        # physList (DISPLAYn names) is kept for older privacy-ctl versions and as the
        # restore fallback; privacy-ctl now decides what to turn off from physMode/physIds.
        $physList = switch ($physMode) {
            "only"  { @($selected | ForEach-Object { $_.Device }) }
            "keep"  { @($physMons | Where-Object { $selected -notcontains $_ } | ForEach-Object { $_.Device }) }
            default { @($physMons | ForEach-Object { $_.Device }) }
        }

        $primaryPhys = if ($origPrimary) { $origPrimary } else { $physMons[0].Device }
        $primaryPhysId = ($mons | Where-Object { $_.Device -eq $primaryPhys } | Select-Object -First 1).MonitorId

        if (-not (Test-Path $global:ToolsDir)) {
            New-Item -ItemType Directory -Path $global:ToolsDir -Force | Out-Null
        }

        $resPick = Read-TuiInput -Prompt "請輸入虛擬螢幕目標解析度 (如 2560x1440)" -Default "1920x1080"
        $vWidth = 1920; $vHeight = 1080
        if ($resPick -match '^(\d+)\s*[xX*]\s*(\d+)$') {
            $vWidth = [int]$Matches[1]; $vHeight = [int]$Matches[2]
        }

        $scalePick = Read-TuiInput -Prompt "請輸入虛擬螢幕縮放比例 % (100/125/150/175/200)" -Default "150"
        $vScale = 150
        if ($scalePick -match '^(\d+)$') {
            $vScale = [int]$Matches[1]
        }

        $normalCfg     = Join-Path $global:ToolsDir "monitors-normal.cfg"
        $privacyOnBat  = Join-Path $global:ToolsDir "privacy-on.bat"
        $privacyOffBat = Join-Path $global:ToolsDir "privacy-off.bat"
        $privacyRestoreBat = Join-Path $global:ToolsDir "privacy-restore.bat"
        $privacyCtlDst = Join-Path $global:ToolsDir "Set-DisplayPrivacy.ps1"
        $privacyCfgDst = Join-Path $global:ToolsDir "privacy-config.json"
        $ahkScript     = Join-Path $global:ToolsDir "right-click-helper.ahk"
        $sunshineLog   = Join-Path (Split-Path -Parent $st.AppsJsonPath) "sunshine.log"

        if (-not (Test-Path $ahkScript)) {
            Write-RightClickAhkScript -Path $ahkScript -HotkeyRule '!LButton::Click("Right")'
        }
        if (-not (Get-AutoHotkeyExe)) {
            $winget = Get-WingetCommand
            if (-not $winget) {
                Write-TuiWarn "找不到 winget，請手動安裝 AutoHotkey v2。"
            } elseif (Read-TuiConfirm -Prompt "尚未安裝 AutoHotkey v2（平板遠端右鍵熱鍵用），是否立即透過 winget 安裝？" -Default $true) {
                & $winget.Source install --id AutoHotkey.AutoHotkey --silent --accept-package-agreements --accept-source-agreements
            }
        }

        $vddPnp = Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue | Where-Object { ($_.FriendlyName -match "MttVDD|Virtual Display Driver") -and ($_.FriendlyName -notmatch "GameViewer") } | Select-Object -First 1
        $vddPnpId = if ($vddPnp) { $vddPnp.InstanceId } else { "" }

        # Running from the repo (install.ps1 as a file with Set-DisplayPrivacy.ps1 beside it) copies
        # that sidecar. Only a single-file release (irm | iex, polyglot .bat, or a lone .ps1)
        # defines Write-EmbeddedFile: the bundler (@embed) adds it with Set-DisplayPrivacy.ps1 as
        # plain text, so this repo file carries no embedded content at all.
        $privacyCtlSrc = if ($PSScriptRoot) { Join-Path $PSScriptRoot "Set-DisplayPrivacy.ps1" } else { "" }
        if ($privacyCtlSrc -and (Test-Path $privacyCtlSrc)) {
            Copy-Item $privacyCtlSrc $privacyCtlDst -Force
        } elseif (Get-Command Write-EmbeddedFile -ErrorAction SilentlyContinue) {
            Write-EmbeddedFile -Name 'Set-DisplayPrivacy.ps1' -Path $privacyCtlDst
        } else {
            Write-TuiErr "找不到 Set-DisplayPrivacy.ps1：腳本旁沒有該檔，此版本也未內嵌。"
            return
        }

        $cfgObj = [ordered]@{
            mmExe        = $mmExe
            vddPnpId     = $vddPnpId
            fallbackVdd  = $vddDisp
            physMode     = $physMode
            physIds      = @($physIds)
            physList     = @($physList)
            primaryPhys  = $primaryPhys
            primaryPhysId = $(if ($primaryPhysId) { $primaryPhysId } else { "" })
            normalCfg    = $normalCfg
            width        = $vWidth
            height       = $vHeight
            scale        = $vScale
            graceSeconds = 30
            sunshineLog  = $sunshineLog
            ahkScript    = $ahkScript
        }
        [System.IO.File]::WriteAllText($privacyCfgDst, ($cfgObj | ConvertTo-Json -Depth 5), $utf8NoBom)

        # Store the current arrangement as the restore layout through privacy-ctl, which
        # checks that every physical monitor is on and strips the VDD from the file.
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $privacyCtlDst -Action save-layout -ConfigPath $privacyCfgDst | Out-Host
        if ($LASTEXITCODE -eq 0) {
            Write-TuiInfo "已儲存目前螢幕排列作為還原依據：$normalCfg"
        } else {
            Write-TuiWarn "目前螢幕排列未儲存（需所有實體螢幕都亮著）；排好後可用選單「儲存目前螢幕排列」補存。"
        }

        $onLines = @(
            '@echo off',
            "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$privacyCtlDst`" -Action on"
        ) -join "`r`n"

        $offLines = @(
            '@echo off',
            "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$privacyCtlDst`" -Action off"
        ) -join "`r`n"

        # Shortcut hotkey and logon restore. Shortcut hotkeys also fire on keys a remote
        # client injects, so restore-hotkey leaves the hotkey to a running watchdog
        # (which accepts only a physical keyboard) and restores only when none runs.
        $restoreLines = @(
            '@echo off',
            "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$privacyCtlDst`" -Action restore-hotkey"
        ) -join "`r`n"

        Set-Content -Path $privacyOnBat -Value $onLines -Encoding ASCII
        Set-Content -Path $privacyOffBat -Value $offLines -Encoding ASCII
        Set-Content -Path $privacyRestoreBat -Value $restoreLines -Encoding ASCII

        $prepCmds = @(
            @{ do = "`"$privacyOnBat`""; undo = "`"$privacyOffBat`""; elevated = $true }
        )
        $desktop | Add-Member -NotePropertyName "prep-cmd" -NotePropertyValue $prepCmds -Force
        Add-VddCustomResolution -Width $vWidth -Height $vHeight

        $addTablet = Read-TuiInput -Prompt "是否額外建立「Desktop (Tablet)」3:2 滿版卡片（給平板無黑邊專用）？(Y/n)"
        if ($addTablet -notmatch "^[nN]") {
            $tPick = Read-TuiInput -Prompt "請輸入平板專用 3:2 解析度 (預設 2160x1440，或輸入 3048x2032)"
            $tWidth = 2160; $tHeight = 1440
            if ($tPick -match '^(\d+)\s*[xX*]\s*(\d+)$') {
                $tWidth = [int]$Matches[1]; $tHeight = [int]$Matches[2]
            }
            Add-VddCustomResolution -Width $tWidth -Height $tHeight

            $privacyTabletBat = Join-Path $global:ToolsDir "privacy-on-tablet.bat"
            $tabletLines = @(
                '@echo off',
                "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$privacyCtlDst`" -Action on -Width $tWidth -Height $tHeight"
            ) -join "`r`n"
            Set-Content -Path $privacyTabletBat -Value $tabletLines -Encoding ASCII

            $tabletPrep = @(@{ do = "`"$privacyTabletBat`""; undo = "`"$privacyOffBat`""; elevated = $true })
            $existingTablet = $json.apps | Where-Object { $_.name -eq "Desktop (Tablet)" } | Select-Object -First 1
            if ($existingTablet) {
                $existingTablet | Add-Member -NotePropertyName "prep-cmd" -NotePropertyValue $tabletPrep -Force
            } else {
                $tabletObj = [PSCustomObject]@{
                    name        = "Desktop (Tablet)"
                    'image-path' = "desktop.png"
                    'prep-cmd'   = $tabletPrep
                }
                $json.apps = @($json.apps) + @($tabletObj)
            }
            Write-TuiInfo "已新增「Desktop (Tablet)」卡片 (${tWidth}x${tHeight} 3:2 無黑邊)！"
        }

        Register-MonitorRestoreHotkey -RestoreBatPath $privacyRestoreBat
        Register-PrivacyWatchdogTask -CtlPath $privacyCtlDst -ConfigPath $privacyCfgDst
        if ($tempEnabledVddId) {
            # Keep the device enabled and only detach its monitor from the
            # desktop; privacy-ctl attaches it again on connect (vddOff=detach).
            Write-TuiStep "正在將虛擬螢幕從桌面卸離 (裝置保持啟用)..."
            $vKey = if ($virtualMons[0].MonitorId) { $virtualMons[0].MonitorId } else { $virtualMons[0].Device }
            & $mmExe /disable $vKey | Out-Null
            Start-Sleep -Seconds 1
        }
        Write-TuiInfo "已生成防窺腳本 (虛擬螢幕 ${vWidth}x${vHeight} + LoadConfig 精準還原) 並寫入 $($st.AppsJsonPath)"
        Write-TuiWarn "提示：Ctrl+Alt+Shift+Q 只會中斷串流（app 仍在主機上執行）；要立即還原螢幕，請在 Moonlight 的 Desktop 卡片選「結束 / Quit」。只中斷的話，watchdog 會在寬限期後自動還原。"
    } else {
        if ($desktop.PSObject.Properties['prep-cmd']) {
            $desktop.PSObject.Properties.Remove('prep-cmd')
        }
        $json.apps = @($json.apps | Where-Object { $_.name -ne "Desktop (Tablet)" })
        Unregister-MonitorRestoreHotkey
        Unregister-PrivacyWatchdogTask
        Write-TuiInfo "已從 Desktop 移除防窺指令（並清理 Desktop (Tablet) 卡片與全域還原熱鍵）。"
    }

    $outJson = $json | ConvertTo-Json -Depth 10
    if (-not (Write-TextFileWithUac -Path $st.AppsJsonPath -Text $outJson -BackupPath "$($st.AppsJsonPath).bak")) {
        Write-TuiErr "Sunshine 的 apps.json 沒有寫入，防窺設定不會生效。"
        return
    }

    if (Read-TuiConfirm -Prompt "是否立即重啟 SunshineService 使設定生效？" -Default $true) {
        Restart-SunshineServiceWithUac
    }
}

function Get-AutoHotkeyExe {
    # The display menu calls this on every refresh; reuse a hit for the session.
    if ($script:AhkExeCache -and (Test-Path -LiteralPath $script:AhkExeCache)) { return $script:AhkExeCache }
    $hit = $null
    foreach ($name in @("AutoHotkey64.exe", "AutoHotkey.exe")) {
        $hit = Find-ExeOnPath -ExeName $name
        if (-not $hit) { $hit = Find-ExeFromAppPaths -ExeName $name }
        if ($hit) { break }
    }
    if (-not $hit) {
        $roots = @((Join-Path $env:ProgramFiles "AutoHotkey"), "$env:LOCALAPPDATA\Programs\AutoHotkey") | Where-Object { Test-Path $_ }
        foreach ($root in $roots) {
            $f = Get-ChildItem $root -Filter 'AutoHotkey*.exe' -Recurse -Depth 2 -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^AutoHotkey(64|32)?\.exe$' } | Sort-Object Name -Descending | Select-Object -First 1
            if ($f) { $hit = $f.FullName; break }
        }
    }
    if ($hit) {
        $script:AhkExeCache = $hit
        return $hit
    }
    return ""
}

function Write-RightClickAhkScript {
    param([string]$Path, [string]$HotkeyRule)
    $ahkCode = @(
        '#Requires AutoHotkey v2.0',
        '#SingleInstance Force',
        'InstallKeybdHook()',
        'InstallMouseHook()',
        'SendMode("Event")',
        '; Remote desktop right-click helper (only active during Moonlight session)',
        $HotkeyRule
    ) -join "`r`n"
    [System.IO.File]::WriteAllText($Path, $ahkCode, [System.Text.UTF8Encoding]::new($false))
}

function Set-RemoteRightClickHelper {
    # Writes scripts and settings into the tools directory.
    if (-not (Grant-DirWriteAccess @($global:ToolsDir))) { return }
    $ahkScript = Join-Path $global:ToolsDir "right-click-helper.ahk"
    $ahkExe = Get-AutoHotkeyExe
    if (-not $ahkExe) {
        Write-TuiWarn "尚未安裝 AutoHotkey v2。"
        if (-not (Read-TuiConfirm -Prompt "是否立即透過 winget 安裝 AutoHotkey v2？" -Default $true)) { return }
        $winget = Get-WingetCommand
        if (-not $winget) {
            Write-TuiErr "找不到 winget，請手動安裝 AutoHotkey v2。"
            return
        }
        & $winget.Source install --id AutoHotkey.AutoHotkey --silent --accept-package-agreements --accept-source-agreements
        $ahkExe = Get-AutoHotkeyExe
        if (-not $ahkExe) {
            Write-TuiErr "找不到 AutoHotkey v2 執行檔，請確認安裝是否成功。"
            return
        }
    }

    $currRule = "未設定"
    if (Test-Path $ahkScript) {
        $ruleLine = Get-Content $ahkScript -ErrorAction SilentlyContinue | Where-Object { $_ -match '::' } | Select-Object -First 1
        if ($ruleLine) { $currRule = $ruleLine.Trim() }
    }

    Write-Host "`n【 遠端右鍵熱鍵設定 (目前：$currRule) 】" -ForegroundColor Cyan
    Write-Host "  [1] Alt + 滑鼠左鍵    (!LButton::RButton)" -ForegroundColor White
    Write-Host "  [2] 右 Alt 鍵         (RAlt::RButton)" -ForegroundColor White
    Write-Host "  [3] Ctrl + 滑鼠左鍵   (^LButton::RButton)" -ForegroundColor White
    Write-Host "  [4] Shift + 滑鼠左鍵  (+LButton::RButton)" -ForegroundColor White
    Write-Host "  [5] 自訂熱鍵語法      (例如 F13::RButton)" -ForegroundColor Yellow
    Write-Host "  [6] 停用 / 移除右鍵熱鍵" -ForegroundColor Red
    Write-Host "  [0] 取消返回" -ForegroundColor Gray
    $pick = Read-TuiInput -Prompt "請選擇 [0-6]"

    $newRule = ""
    switch ($pick) {
        "1" { $newRule = '!LButton::Click("Right")' }
        "2" { $newRule = 'RAlt::Click("Right")' }
        "3" { $newRule = '^LButton::Click("Right")' }
        "4" { $newRule = '+LButton::Click("Right")' }
        "5" {
            $custom = Read-TuiInput -Prompt "請輸入 AutoHotkey v2 映射語法 (如 RControl::RButton)"
            if ($custom -notmatch '::') { Write-TuiErr "格式無效（需包含 ::）。"; return }
            $newRule = $custom
        }
        "6" {
            Get-CimInstance Win32_Process -Filter "Name like 'AutoHotkey%.exe'" -ErrorAction SilentlyContinue |
                Where-Object { $_.CommandLine -like '*right-click-helper.ahk*' } |
                ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
            Remove-Item $ahkScript -Force -ErrorAction SilentlyContinue
            Write-TuiInfo "已停用並移除遠端右鍵熱鍵。"
            return
        }
        "0" { return }
        default { Write-TuiErr "無效選項。"; return }
    }

    if (-not (Test-Path $global:ToolsDir)) { New-Item -ItemType Directory -Path $global:ToolsDir -Force | Out-Null }
    Write-RightClickAhkScript -Path $ahkScript -HotkeyRule $newRule
    Write-TuiInfo "已更新右鍵熱鍵：$newRule"

    $running = @(Get-CimInstance Win32_Process -Filter "Name like 'AutoHotkey%.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*right-click-helper.ahk*' })
    if ($running.Count -gt 0) {
        $running | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        Start-Process -FilePath $ahkExe -ArgumentList "`"$ahkScript`""
        Write-TuiInfo "已即時重載執行中的右鍵熱鍵！"
    }
}

function Invoke-InstallAndUpdateMenu {
    Invoke-TuiMenuLoop -Title "安裝與更新 (部署 / 補裝 / 版本管理)" -SectionTitle "組件安裝狀態" -ExitLabel "返回主選單" -PausePrompt "按 Enter 返回選單" -GetStatusItems {
        $st = Get-RemoteComponentStates
        @(
            @{ Label = "Tailscale";    Value = $(if ($st.TailscaleOk) { "[已安裝]" } else { "[未安裝]" }); Color = $(if ($st.TailscaleOk) { "Green" } else { "Yellow" }) },
            @{ Label = "Sunshine";     Value = $(if ($st.SunshineOk) { "[已安裝]" } else { "[未安裝]" }); Color = $(if ($st.SunshineOk) { "Green" } else { "Yellow" }) },
            @{ Label = "Moonlight";    Value = $(if ($st.MoonlightOk) { "[已安裝]" } else { "[未安裝]" }); Color = $(if ($st.MoonlightOk) { "Green" } else { "Gray" }) },
            @{ Label = "VDD 虛擬螢幕"; Value = $(if ($st.VddOk) { "[已掛載]" } elseif ($st.VddPkgOk) { "[已下載未掛載]" } else { "[未安裝]" }); Color = $(if ($st.VddOk) { "Green" } elseif ($st.VddPkgOk) { "Yellow" } else { "Gray" }) },
            @{ Label = "MultiMonitor"; Value = $(if ($st.MmToolOk) { "[已就緒]" } else { "[未下載]" }); Color = $(if ($st.MmToolOk) { "Green" } else { "Gray" }) },
            @{ Label = "Ditto / Local"; Value = ("Ditto: {0} | LocalSend: {1}" -f $(if ($st.DittoOk) { "OK" } else { "無" }), $(if ($st.LocalSendOk) { "OK" } else { "無" })); Color = $(if ($st.DittoOk -or $st.LocalSendOk) { "Green" } else { "Gray" }) }
        )
    } -Options @(
        @{ Key = "1"; Label = "被控端一鍵部署 (Host：Tailscale + Sunshine + VDD + MultiMonitor)"; Color = "Cyan"; Action = { Invoke-HostFullSetup } },
        @{ Key = "2"; Label = "主控端一鍵部署 (Client：Tailscale + Moonlight + LocalSend)"; Color = "Cyan"; Action = { Invoke-ClientFullSetup } },
        @{ Key = "3"; Label = "單獨補裝缺少組件"; Color = "White"; Action = { Invoke-InstallSingleMenu } },
        @{ Key = "4"; Label = "檢查並更新已安裝組件 (winget upgrade 預覽)"; Color = "Yellow"; Action = { Invoke-UpgradeInstalledComponents } }
    )
}

function Get-VddScaleSetting {
    $cfgPath = Join-Path $global:ToolsDir "privacy-config.json"
    if (Test-Path $cfgPath) {
        try {
            $j = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j.scale) { return [int]$j.scale }
        } catch { }
    }
    $ps1 = Join-Path $global:ToolsDir "privacy-on.ps1"
    if (Test-Path $ps1) {
        $m = Select-String -Path $ps1 -Pattern '^\s*\$vScale\s*=\s*(\d+)' | Select-Object -First 1
        if ($m) { return [int]$m.Matches[0].Groups[1].Value }
    }
    return $null
}

function Set-VddScaleSetting {
    # Writes scripts and settings into the tools directory.
    if (-not (Grant-DirWriteAccess @($global:ToolsDir))) { return }
    $cfgPath = Join-Path $global:ToolsDir "privacy-config.json"
    if (-not (Test-Path $cfgPath)) {
        Write-TuiErr "尚未建立防窺設定檔，請先執行 [1] 啟用防窺模式。"
        return
    }
    $cur = Get-VddScaleSetting
    if (-not $cur) { $cur = 150 }
    $pick = Read-TuiInput -Prompt "請輸入虛擬螢幕縮放比例 % (100/125/150/175/200)" -Default "$cur"
    $newScale = $cur
    if ($pick -match '^\d+$' -and [int]$pick -ge 100 -and [int]$pick -le 300) {
        $newScale = [int]$pick
    } else {
        Write-TuiErr "無效的縮放比例：$pick"
        return
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $j = [System.IO.File]::ReadAllText($cfgPath, $utf8NoBom) | ConvertFrom-Json
    $j.scale = $newScale
    [System.IO.File]::WriteAllText($cfgPath, ($j | ConvertTo-Json -Depth 5), $utf8NoBom)
    Write-TuiInfo "已將虛擬螢幕預設縮放比例更新為 ${newScale}%（下次連線自動套用）。"

    $mmExe = Join-Path $global:ToolsDir "MultiMonitorTool.exe"
    if (Test-Path $mmExe) {
        $vMon = Get-FriendlyMonitorList | Where-Object { $_.IsVirtual } | Select-Object -First 1
        if ($vMon -and $vMon.Name) {
            & $mmExe /SetScale $vMon.Name $newScale | Out-Null
            Write-TuiInfo "已即時套用 ${newScale}% 至目前作用中的虛擬螢幕。"
        }
    }
}

function Invoke-DisplayAndPrivacyMenu {
    Invoke-TuiMenuLoop -Title "螢幕與防窺 (防窺模式 / 平板 3:2 / 右鍵熱鍵)" -SectionTitle "顯示器與防窺狀態" -ExitLabel "返回主選單" -PausePrompt "按 Enter 返回選單" -GetStatusItems {
        $st = Get-RemoteComponentStates
        $dact = "讀取顯示器狀態"
        Write-TuiScanStatus -Activity $dact -Status "查詢顯示器 (MultiMonitorTool)"
        $mons = @(Get-FriendlyMonitorList)
        $vCount = @($mons | Where-Object { $_.IsVirtual }).Count
        $pCount = @($mons | Where-Object { -not $_.IsVirtual }).Count
        $monSummary = if ($mons.Count -gt 0) {
            ($mons | ForEach-Object {
                $t = if ($_.IsVirtual) { "虛擬" } else { "實體" }
                $p = if ($_.Primary) { "*" } else { "" }
                "$($_.Res)[$t$p]"
            }) -join " | "
        } else { "無法取得" }
        $monColor = if ($vCount -ge 1 -and $pCount -eq 0) { "Yellow" } elseif ($mons.Count -gt 0) { "Green" } else { "Gray" }

        Write-TuiScanStatus -Activity $dact -Status "讀取 Sunshine apps.json"
        $tabletOk = $false
        if ($st.AppsJsonPath -and (Test-Path $st.AppsJsonPath)) {
            try {
                $j = Get-Content $st.AppsJsonPath -Raw | ConvertFrom-Json
                if ($j.apps | Where-Object { $_.name -eq "Desktop (Tablet)" }) { $tabletOk = $true }
            } catch { }
        }

        Write-TuiScanStatus -Activity $dact -Status "尋找 AutoHotkey"
        $ahkExe = Get-AutoHotkeyExe
        $ahkRule = "未設定"
        $ahkColor = "Gray"
        $ahkPath = Join-Path $global:ToolsDir "right-click-helper.ahk"
        if (Test-Path $ahkPath) {
            $rl = Get-Content $ahkPath -ErrorAction SilentlyContinue | Where-Object { $_ -match '::' } | Select-Object -First 1
            if ($rl) {
                if ($ahkExe) {
                    $ahkRule = $rl.Trim()
                    $ahkColor = "Cyan"
                } else {
                    $ahkRule = "$($rl.Trim()) [未安裝 AutoHotkey v2，不會生效]"
                    $ahkColor = "Yellow"
                }
            }
        }

        Write-TuiScanStatus -Activity $dact -Status "讀取虛擬螢幕縮放"
        $curScale = Get-VddScaleSetting
        $scaleVal = if ($curScale) { "${curScale}%" } else { "未設定" }
        Write-TuiScanStatus -Activity $dact -Completed

        @(
            @{ Label = "作用中螢幕";   Value = $monSummary; Color = $monColor },
            @{ Label = "VDD 驅動";     Value = $(if (-not $st.VddOk) { "[未掛載] 請先於 [安裝與更新] 補裝" } elseif ($st.VddErrorCode -eq 22) { "[已安裝但停用] 選 1 會自動啟用" } elseif ($st.VddErrorCode) { "[錯誤碼 $($st.VddErrorCode)] 請查看裝置管理員" } else { "[已掛載] 就緒" }); Color = $(if ($st.VddOk -and -not $st.VddErrorCode) { "Green" } else { "Yellow" }) },
            @{ Label = "防窺模式";     Value = $(if ($st.PrivacyOk) { "[已啟用] prep-cmd 已寫入" } else { "[未啟用]" }); Color = $(if ($st.PrivacyOk) { "Green" } else { "Yellow" }) },
            @{ Label = "虛擬螢幕縮放"; Value = $scaleVal; Color = $(if ($curScale) { "Cyan" } else { "Gray" }) },
            @{ Label = "平板 3:2 卡片"; Value = $(if ($tabletOk) { "[已建立] Desktop (Tablet)" } else { "[未建立]" }); Color = $(if ($tabletOk) { "Green" } else { "Gray" }) },
            @{ Label = "右鍵熱鍵";     Value = $ahkRule; Color = $ahkColor }
        )
    } -Options @(
        @{ Key = "1"; Label = "啟用 / 重設防窺模式 (含平板 3:2 滿版卡片)"; Color = "Cyan"; Action = { Set-SunshinePrivacyMode -Enable $true } },
        @{ Key = "2"; Label = "停用 / 還原防窺模式 (移除 Desktop prep-cmd)"; Color = "Yellow"; Action = { Set-SunshinePrivacyMode -Enable $false } },
        @{ Key = "3"; Label = "設定遠端右鍵熱鍵 (AutoHotkey)"; Color = "White"; Action = { Set-RemoteRightClickHelper } },
        @{ Key = "4"; Label = "調整虛擬螢幕縮放比例 (%)"; Color = "Cyan"; Action = { Set-VddScaleSetting } },
        @{ Key = "5"; Label = "立即還原實體螢幕 (強制停用虛擬螢幕)"; Color = "Green"; Action = {
            $offBat = Join-Path $global:ToolsDir "privacy-restore.bat"
            if (-not (Test-Path $offBat)) { $offBat = Join-Path $global:ToolsDir "privacy-off.bat" }
            $ctlPs1 = Join-Path $global:ToolsDir "Set-DisplayPrivacy.ps1"
            if (Test-Path $ctlPs1) {
                # Run the restore action directly: privacy-restore.bat is the hotkey and
                # logon entry, which defers to a running watchdog; this menu item always restores.
                $psArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ctlPs1`" -Action restore"
                Write-TuiStep "正在執行還原：$ctlPs1 -Action restore"
                if (Test-IsAdministrator) {
                    Start-Process -FilePath "powershell.exe" -ArgumentList $psArgs -WindowStyle Hidden -Wait
                } else {
                    try { Start-Process -FilePath "powershell.exe" -ArgumentList $psArgs -Verb RunAs -WindowStyle Hidden -Wait } catch {
                        Write-TuiErr "需要系統管理員權限 (UAC) 才能結束串流並還原。"
                        return
                    }
                }
            } elseif (Test-Path $offBat) {
                Write-TuiStep "正在執行還原腳本：$offBat"
                if (Test-IsAdministrator) {
                    Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$offBat`"" -Wait -NoNewWindow
                } else {
                    Start-Process -FilePath "cmd.exe" -ArgumentList "/c `"$offBat`"" -Verb RunAs -WindowStyle Hidden -Wait
                }
            } else {
                $vddPnp = Get-PnpDevice -Class Display -PresentOnly -ErrorAction SilentlyContinue | Where-Object { ($_.FriendlyName -match "MttVDD|Virtual Display Driver") -and ($_.FriendlyName -notmatch "GameViewer") -and ($_.Status -eq "OK") }
                foreach ($v in $vddPnp) {
                    if (Test-IsAdministrator) {
                        & pnputil /disable-device "$($v.InstanceId)" | Out-Null
                    } else {
                        Start-Process "pnputil.exe" -ArgumentList "/disable-device `"$($v.InstanceId)`"" -Verb RunAs -WindowStyle Hidden -Wait | Out-Null
                    }
                }
                Start-Sleep -Seconds 2
                & DisplaySwitch.exe /extend | Out-Null
            }
            Write-TuiInfo "已送出實體螢幕還原指令！"
        } }
        @{ Key = "6"; Label = "儲存目前螢幕排列 (作為還原依據)"; Color = "Cyan"; Action = {
            $ctl = Join-Path $global:ToolsDir "Set-DisplayPrivacy.ps1"
            $ctlCfg = Join-Path $global:ToolsDir "privacy-config.json"
            if (-not (Test-Path $ctl) -or -not (Test-Path $ctlCfg)) {
                Write-TuiErr "尚未啟用防窺模式，找不到 Set-DisplayPrivacy.ps1 或 privacy-config.json。"
                return
            }
            if (-not (Grant-DirWriteAccess @($global:ToolsDir))) { return }
            Write-TuiStep "儲存目前的實體螢幕排列（請先在 Windows 設定中排好位置）..."
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ctl -Action save-layout -ConfigPath $ctlCfg | Out-Host
            if ($LASTEXITCODE -eq 0) {
                Write-TuiInfo "已儲存，之後還原都會照這個排列。"
            } else {
                Write-TuiWarn "未儲存：所有接著的實體螢幕都必須亮著，且主螢幕要是實體螢幕。"
            }
        } }
    )
}

function Invoke-NetworkAndServiceMenu {
    Invoke-TuiMenuLoop -Title "連線與服務 (P2P 診斷 / 防火牆 / Sunshine / Ditto)" -SectionTitle "網路與服務狀態" -ExitLabel "返回主選單" -PausePrompt "按 Enter 返回選單" -GetStatusItems {
        $st = Get-RemoteComponentStates
        $p2pVal = "尚未安裝"
        $p2pColor = "Gray"
        if ($st.TailscaleOk) {
            $tsLines = @(& $st.TailscaleExe status 2>$null)
            $online = @($tsLines | Where-Object { $_ -and ($_ -notmatch 'offline') })
            $directCnt = ($online | Where-Object { $_ -match 'direct' }).Count
            $relayCnt  = ($online | Where-Object { $_ -match 'relay' }).Count
            $ipTxt = if ($st.TailscaleIp) { $st.TailscaleIp } else { "未連線" }
            $p2pVal = "$ipTxt | Direct: $directCnt, Relay: $relayCnt (在線 $($online.Count))"
            $p2pColor = if ($st.TailscaleIp -and $relayCnt -eq 0) { "Green" } elseif ($st.TailscaleIp) { "Yellow" } else { "Red" }
        }

        $tsNet = Get-NetConnectionProfile -InterfaceAlias "Tailscale" -ErrorAction SilentlyContinue
        $tsCat = if ($tsNet) { $tsNet.NetworkCategory } else { "未偵測" }
        $fwTcp = [bool](Get-NetFirewallRule -DisplayName "Sunshine Streaming TCP" -ErrorAction SilentlyContinue)
        $fwUdp = [bool](Get-NetFirewallRule -DisplayName "Sunshine Streaming UDP" -ErrorAction SilentlyContinue)
        $netColor = if ($tsCat -eq "Private" -and $fwTcp -and $fwUdp) { "Green" } else { "Yellow" }

        $svcText = if ($st.SunshineSvc) { $st.SunshineSvc.Status } else { "未註冊" }
        $recText = "未設定復原"
        if ($st.SunshineSvc) {
            $qf = (& sc.exe qfailure SunshineService 2>$null) -join "`n"
            if ($qf -match 'RESTART') { $recText = "已啟用崩潰自動重啟" }
        }
        $svcColor = if ($st.SunshineSvc -and $st.SunshineSvc.Status -eq 'Running') { "Green" } else { "Yellow" }

        $dittoVal = if ($st.DittoOk) { if ($st.DittoRunning) { "[運行中]" } else { "[已安裝 / 未啟動]" } } else { "[未安裝]" }
        $dittoColor = if ($st.DittoRunning) { "Green" } elseif ($st.DittoOk) { "Yellow" } else { "Gray" }

        @(
            @{ Label = "Tailscale P2P"; Value = $p2pVal; Color = $p2pColor },
            @{ Label = "網路與防火牆";  Value = ("Tailscale={0} | TCP={1} | UDP={2}" -f $tsCat, $(if ($fwTcp) { "OK" } else { "未設定" }), $(if ($fwUdp) { "OK" } else { "未設定" })); Color = $netColor },
            @{ Label = "Sunshine 服務"; Value = "$svcText ($recText)"; Color = $svcColor },
            @{ Label = "Ditto 剪貼簿";  Value = $dittoVal; Color = $dittoColor }
        )
    } -Options @(
        @{ Key = "1"; Label = "放行 Tailscale Private 與 Sunshine 防火牆埠"; Color = "Cyan"; Action = { Set-SunshineFirewallAndNetwork } },
        @{ Key = "2"; Label = "開啟 Sunshine 管理後台 (https://localhost:47990)"; Color = "Green"; Action = { Start-Process "https://localhost:47990" }; NoPause = $true },
        @{ Key = "3"; Label = "重啟 SunshineService 並套用崩潰自動復原"; Color = "White"; Action = { Restart-SunshineServiceWithUac } },
        @{ Key = "4"; Label = "切換 Ditto 背景剪貼簿服務 (啟動 / 終止)"; Color = "White"; Action = {
            $st = Get-RemoteComponentStates
            if (-not $st.DittoOk) { Write-TuiErr "尚未安裝 Ditto，請先至 [安裝與更新] 補裝。"; return }
            if ($st.DittoRunning) {
                Get-Process "Ditto" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                Write-TuiInfo "已終止 Ditto。"
            } else {
                Start-Process $st.DittoExe
                Write-TuiInfo "已於背景啟動 Ditto！"
            }
        } }
    )
}

function Invoke-SettingsAndCleanupMenu {
    Invoke-TuiMenuLoop -Title "設定與清理 (工具目錄 / 解除安裝)" -SectionTitle "維護設定" -ExitLabel "返回主選單" -PausePrompt "按 Enter 返回選單" -GetStatusItems {
        @(
            @{ Label = "可攜工具目錄"; Value = $global:ToolsDir; Color = "Cyan" }
        )
    } -Options @(
        @{ Key = "1"; Label = "變更可攜工具目錄 (記憶於 HKCU)"; Color = "White"; Action = {
            $custom = Read-TuiInput -Prompt "請輸入新的工具目錄" -Default $global:ToolsDir -TrimQuotes
            if ($custom -and $custom -ne $global:ToolsDir) {
                $global:ToolsDir = $custom
                Set-SavedAppPath -AppName "RemoteDesktop" -Path $global:ToolsDir | Out-Null
                Write-TuiInfo "已切換並記憶目錄至：$global:ToolsDir"
            }
        } },
        @{ Key = "2"; Label = "解除安裝 / 清理遠端桌面組件"; Color = "Red"; Action = { Invoke-UninstallMenu } }
    )
}

Invoke-TuiMenuLoop -Title "低延遲遠端桌面工具箱 (Tailscale + Sunshine + Moonlight)" -PausePrompt "按 Enter 返回主選單" -GetStatusItems {
    Write-Host "  正在掃描核心狀態..." -ForegroundColor DarkGray
    $st = Get-RemoteComponentStates
    $vddPrivacyVal = if ($st.PrivacyOk -and $st.VddOk) {
        "[防窺已啟用] VDD 驅動就緒"
    } elseif ($st.VddOk) {
        "[VDD 就緒] 防窺未啟用 (可至 [2] 開啟)"
    } elseif ($st.VddPkgOk) {
        "[VDD 未掛載] 請至 [1] 掛載驅動"
    } else {
        "[未安裝]"
    }
    $vddPrivacyColor = if ($st.PrivacyOk -and $st.VddOk) { "Green" } elseif ($st.VddOk -or $st.VddPkgOk) { "Yellow" } else { "Gray" }

    @(
        @{ Label = "工具目錄";   Value = $global:ToolsDir; Color = "Cyan" },
        @{ Label = "Tailscale";  Value = $(if ($st.TailscaleOk) { if ($st.TailscaleIp) { "[連線中] IP: $($st.TailscaleIp)" } else { "[已安裝] 未登入/未連線" } } else { "[未安裝]" }); Color = $(if ($st.TailscaleIp) { "Green" } elseif ($st.TailscaleOk) { "Yellow" } else { "Red" }) },
        @{ Label = "Sunshine";   Value = $(if ($st.SunshineOk) { "[已安裝] Service: $(if ($st.SunshineSvc) { $st.SunshineSvc.Status } else { '未註冊' })" } else { "[未安裝]" }); Color = $(if ($st.SunshineSvc -and $st.SunshineSvc.Status -eq 'Running') { "Green" } elseif ($st.SunshineOk) { "Yellow" } else { "Gray" }) },
        @{ Label = "Moonlight";  Value = $(if ($st.MoonlightOk) { "[就緒]" } else { "[未安裝]" }); Color = $(if ($st.MoonlightOk) { "Green" } else { "Gray" }) },
        @{ Label = "防窺 / VDD"; Value = $vddPrivacyVal; Color = $vddPrivacyColor },
        @{ Label = "剪貼簿傳輸"; Value = ("Ditto: {0} | LocalSend: {1}" -f $(if ($st.DittoOk) { if ($st.DittoRunning) { "運行中" } else { "未啟動" } } else { "無" }), $(if ($st.LocalSendOk) { "就緒" } else { "無" })); Color = $(if ($st.DittoRunning) { "Green" } elseif ($st.DittoOk -or $st.LocalSendOk) { "Yellow" } else { "Gray" }) }
    )
} -Options @(
    @{ Key = "1"; Label = "安裝與更新   (一鍵部署 / 單獨補裝 / 版本更新)"; Color = "Cyan"; Action = { Invoke-InstallAndUpdateMenu }; NoPause = $true },
    @{ Key = "2"; Label = "螢幕與防窺   (防窺模式 / 平板 3:2 滿版 / 右鍵熱鍵)"; Color = "Green"; Action = { Invoke-DisplayAndPrivacyMenu }; NoPause = $true },
    @{ Key = "3"; Label = "連線與服務   (P2P 診斷 / 防火牆 / Sunshine 後台與服務 / Ditto)"; Color = "Yellow"; Action = { Invoke-NetworkAndServiceMenu }; NoPause = $true },
    @{ Key = "4"; Label = "設定與清理   (工具目錄設定 / 解除安裝與清理)"; Color = "White"; Action = { Invoke-SettingsAndCleanupMenu }; NoPause = $true }
)
