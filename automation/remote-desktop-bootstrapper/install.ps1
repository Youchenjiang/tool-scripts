# ==============================================================================
# @tool-id: remote-desktop
# @version: 1.1.0
# @use: Downloader, PathScanner, Shortcut, Tui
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
        [string[]]$DirNamePatterns
    )

    $cmd = Get-Command $ExeName -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $dir = Find-InstalledAppPath `
        -MarkerFile $ExeName `
        -AppName $AppKey `
        -RegistryDisplayPattern $RegistryDisplayPattern `
        -DirNamePatterns $DirNamePatterns

    if ($dir) {
        Set-SavedAppPath -AppName $AppKey -Path $dir | Out-Null
        return (Join-Path $dir $ExeName)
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

    $winget = Get-Command "winget.exe" -ErrorAction SilentlyContinue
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

function Install-GitHubLatestAsset {
    param(
        [string]$DisplayName,
        [string]$Repo,
        [string]$AssetPattern,
        [string]$DestDir = ""
    )

    Write-TuiStep "正在查詢 $Repo 最新版本 ($DisplayName)..."
    try {
        $headers = @{ "User-Agent" = "tool-scripts-bootstrapper" }
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers $headers
        $asset = $release.assets | Where-Object { $_.name -like $AssetPattern } | Select-Object -First 1
        if (-not $asset) {
            Write-TuiErr "找不到符合 $AssetPattern 的資產。"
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

function Install-Sunshine {
    $loc = Join-Path $global:AppBaseDir "Sunshine"
    $ok = Install-ViaWingetOrUrl -DisplayName "Sunshine" -WingetId "LizardByte.Sunshine" -FallbackUrl "" -FallbackFilename "" -Location $loc
    if (-not $ok) {
        $installer = Install-GitHubLatestAsset -DisplayName "Sunshine" -Repo "LizardByte/Sunshine" -AssetPattern "*windows*installer*.exe"
        if ($installer) { Start-Process $installer -Wait }
    }
}

function Install-Moonlight {
    $loc = Join-Path $global:AppBaseDir "Moonlight Game Streaming"
    $ok = Install-ViaWingetOrUrl -DisplayName "Moonlight" -WingetId "MoonlightGameStreamingProject.Moonlight" -FallbackUrl "" -FallbackFilename "" -Location $loc
    if (-not $ok) {
        $installer = Install-GitHubLatestAsset -DisplayName "Moonlight" -Repo "moonlight-stream/moonlight-qt" -AssetPattern "*Setup*x64.exe"
        if ($installer) { Start-Process $installer -Wait }
    }
}

function Install-VirtualDisplayDriver {
    $ok = Install-ViaWingetOrUrl -DisplayName "Virtual Display Driver" -WingetId "VirtualDrivers.Virtual-Display-Driver" -FallbackUrl "" -FallbackFilename ""
    if (-not $ok) {
        $vddDir = Join-Path $global:ToolsDir "VirtualDisplayDriver"
        $res = Install-GitHubLatestAsset -DisplayName "Virtual Display Driver" -Repo "VirtualDrivers/Virtual-Display-Driver" -AssetPattern "VDD.Control*.zip" -DestDir $vddDir
        if (-not $res) { return }
    }

    # Check if virtual display adapter is already loaded in Windows
    $activeVdd = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -match "Virtual Display|MttVDD|IddSample" }
    if ($activeVdd) {
        Write-TuiInfo "虛擬螢幕驅動已在系統中啟用：$($activeVdd.Name)"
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
            $vddCtrlExe = $entries | Where-Object { $_.Name -eq "VDD Control.exe" } | Select-Object -First 1
        }
    }

    if ($devconExe -and $infFile) {
        Write-TuiStep "正在將虛擬螢幕驅動 (MttVDD.inf) 安裝進 Windows（需系統管理員授權）..."
        Start-Process $devconExe.FullName -ArgumentList "install `"$($infFile.FullName)`" root\MttVDD" -Verb RunAs -Wait
        $recheck = Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -match "Virtual Display|MttVDD|IddSample" }
        if ($recheck) {
            Write-TuiInfo "虛擬螢幕驅動掛載成功！"
            return
        }
    }

    if ($vddCtrlExe) {
        Write-TuiWarn "即將為您開啟 VDD Control.exe，請於視窗內點擊安裝驅動並啟用 1 顆虛擬螢幕..."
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
    Install-ViaWingetOrUrl -DisplayName "LocalSend" -WingetId "LocalSend.LocalSend" -FallbackUrl "" -FallbackFilename "" -Location $loc | Out-Null
}

function Install-KdeConnect {
    $loc = Join-Path $global:AppBaseDir "KDE Connect"
    $ok = Install-ViaWingetOrUrl -DisplayName "KDE Connect" -WingetId "KDE.KDEConnect" -FallbackUrl "" -FallbackFilename "" -Location $loc
    if ($ok) {
        $kdeExe = Find-RemoteComponent -AppKey "KDEConnect" -ExeName "bin\kdeconnect-indicator.exe" -RegistryDisplayPattern "*KDE Connect*" -DirNamePatterns @("*KDE*Connect*")
        if ($kdeExe -and -not (Get-Process "kdeconnectd", "kdeconnect-indicator" -ErrorAction SilentlyContinue)) {
            Start-Process $kdeExe
            Write-TuiInfo "已於背景啟動 KDE Connect！"
        }
    }
}

function Install-Ditto {
    $loc = Join-Path $global:AppBaseDir "Ditto"
    $ok = Install-ViaWingetOrUrl -DisplayName "Ditto" -WingetId "Ditto.Ditto" -FallbackUrl "" -FallbackFilename "" -Location $loc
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
    $winget = Get-Command "winget.exe" -ErrorAction SilentlyContinue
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

function Get-RemoteComponentStates {
    $tsExe = Find-RemoteComponent -AppKey "Tailscale" -ExeName "tailscale.exe" -RegistryDisplayPattern "*Tailscale*" -DirNamePatterns @("*Tailscale*")
    $tsIp = ""
    if ($tsExe) {
        try { $tsIp = ((& $tsExe ip -4 2>$null) | Select-Object -First 1) } catch { }
    }
    $sunshineExe = Find-RemoteComponent -AppKey "Sunshine" -ExeName "sunshine.exe" -RegistryDisplayPattern "*Sunshine*" -DirNamePatterns @("*Sunshine*")
    $sunshineSvc = Get-Service "SunshineService" -ErrorAction SilentlyContinue
    $moonlightExe = Find-RemoteComponent -AppKey "Moonlight" -ExeName "Moonlight.exe" -RegistryDisplayPattern "*Moonlight*" -DirNamePatterns @("*Moonlight*")
    $mmTool = Test-Path (Join-Path $global:ToolsDir "MultiMonitorTool.exe")

    $vddInstalled = $false
    $vddRegRoots = @(
        "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*",
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*"
    )
    foreach ($regRoot in $vddRegRoots) {
        if (Get-ItemProperty $regRoot -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like "*Virtual Display Driver*" }) {
            $vddInstalled = $true; break
        }
    }
    if (-not $vddInstalled) {
        if (Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -match "Virtual Display|MttVDD|IddSample" }) {
            $vddInstalled = $true
        }
    }

    $localSend = Find-RemoteComponent -AppKey "LocalSend" -ExeName "localsend_app.exe" -RegistryDisplayPattern "*LocalSend*" -DirNamePatterns @("*LocalSend*")
    $kdeConnect = Find-RemoteComponent -AppKey "KDEConnect" -ExeName "bin\kdeconnect-indicator.exe" -RegistryDisplayPattern "*KDE Connect*" -DirNamePatterns @("*KDE*Connect*")
    $kdeRunning = [bool](Get-Process "kdeconnectd", "kdeconnect-indicator" -ErrorAction SilentlyContinue)
    $dittoExe = Find-RemoteComponent -AppKey "Ditto" -ExeName "Ditto.exe" -RegistryDisplayPattern "*Ditto*" -DirNamePatterns @("*Ditto*")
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
                    $hasMm = $desktopApp.'prep-cmd' | Where-Object { $_.do -match 'MultiMonitorTool\.exe' }
                    if ($hasMm) { $privacyOk = $true }
                }
            } catch { }
        }
    }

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
        VddOk             = $vddInstalled
        MmToolOk          = $mmTool
        LocalSendOk       = [bool]$localSend
        KdeConnectExe     = $kdeConnect
        KdeConnectOk      = [bool]$kdeConnect
        KdeConnectRunning = $kdeRunning
        DittoExe          = $dittoExe
        DittoOk           = [bool]$dittoExe
        DittoRunning      = $dittoRunning
    }
}

function Invoke-InstallSingleMenu {
    $st = Get-RemoteComponentStates
    $catalog = @(
        @{ Installed = $st.TailscaleOk; Label = "Tailscale (虛擬區網)"; Action = { Install-Tailscale } },
        @{ Installed = $st.SunshineOk;  Label = "Sunshine (被控端串流主程式)"; Action = { Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false; Install-Sunshine } },
        @{ Installed = $st.MoonlightOk; Label = "Moonlight (主控端連線程式)"; Action = { Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false; Install-Moonlight } },
        @{ Installed = $st.VddOk;       Label = "Virtual Display Driver (虛擬防窺螢幕驅動)"; Action = { Install-VirtualDisplayDriver } },
        @{ Installed = $st.MmToolOk;     Label = "MultiMonitorTool (多螢幕防窺切換工具)"; Action = { Confirm-InstallLocations -IncludeAppBase $false -IncludeToolsDir $true; Install-MultiMonitorTool } },
        @{ Installed = $st.DittoOk;      Label = "Ditto (Windows 跨機 IP 直連自動剪貼簿同步，推薦)"; Action = { Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false; Install-Ditto } },
        @{ Installed = $st.KdeConnectOk; Label = "KDE Connect (同區網背景剪貼簿同步)"; Action = { Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false; Install-KdeConnect } },
        @{ Installed = $st.LocalSendOk;  Label = "LocalSend (跨機手動傳送文字與檔案)"; Action = { Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false; Install-LocalSend } }
    )
    $missing = @($catalog | Where-Object { -not $_.Installed })

    Write-TuiBanner -Title "單獨補裝尚未安裝之組件"
    if ($missing.Count -eq 0) {
        Write-TuiInfo "所有組件皆已安裝就緒，無需補裝！"
        return
    }

    for ($i = 0; $i -lt $missing.Count; $i++) {
        Write-Host "  [$($i + 1)] $($missing[$i].Label)" -ForegroundColor White
    }
    Write-Host "  [0] 返回主選單" -ForegroundColor Gray
    $sub = (Read-Host "請選擇要補裝的項目 [0-$($missing.Count)]").Trim()
    if ($sub -eq "0" -or -not $sub) { return }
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
                    $rmTs = Read-Host "是否一併解除安裝 Tailscale？(y/N)"
                    if ($rmTs -match "^[yY]") { Uninstall-ViaWinget "Tailscale" "Tailscale.Tailscale" "Tailscale" | Out-Null }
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
                    $rmTs = Read-Host "是否一併解除安裝 Tailscale？(y/N)"
                    if ($rmTs -match "^[yY]") { Uninstall-ViaWinget "Tailscale" "Tailscale.Tailscale" "Tailscale" | Out-Null }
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
    if ($st.KdeConnectOk) { $entries.Add(@{ Label = "單獨移除：KDE Connect"; Color = "White"; Action = { Uninstall-ViaWinget "KDE Connect" "KDE.KDEConnect" "KDEConnect" | Out-Null } }) }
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
    $sub = (Read-Host "請選擇要解除安裝的項目 [0-$($entries.Count)]").Trim()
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

    $ans = Read-Host "是否需要變更上述安裝目錄？(y/N)"
    if ($ans -match "^[yY]") {
        if ($IncludeAppBase) {
            $newApp = (Read-Host "請輸入新的應用程式基底目錄 (Enter 保留 $global:AppBaseDir)").Trim().Trim('"')
            if ($newApp) {
                $global:AppBaseDir = $newApp
                Set-SavedAppPath -AppName "RemoteAppBase" -Path $global:AppBaseDir | Out-Null
            }
        }
        if ($IncludeToolsDir) {
            $newTools = (Read-Host "請輸入新的可攜工具目錄 (Enter 保留 $global:ToolsDir)").Trim().Trim('"')
            if ($newTools) {
                $global:ToolsDir = $newTools
                Set-SavedAppPath -AppName "RemoteDesktop" -Path $global:ToolsDir | Out-Null
            }
        }
        Write-TuiInfo "已更新並記憶目標目錄。"
    }
}

function Invoke-HostFullSetup {
    Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $true
    Write-TuiStep "開始被控端 (Host) 完整配置：Tailscale + Sunshine + 虛擬螢幕 + MultiMonitorTool"
    Install-Tailscale
    Install-Sunshine
    Install-MultiMonitorTool
    $ans = Read-Host "是否一併安裝 Virtual Display Driver (連線自動關實體螢幕防窺用)？(Y/n)"
    if ($ans -notmatch "^[nN]") {
        Install-VirtualDisplayDriver
    }
    $ansKde = Read-Host "是否一併安裝 KDE Connect (支援背景自動同步 Ctrl+C / Ctrl+V)？(Y/n)"
    if ($ansKde -notmatch "^[nN]") {
        Install-KdeConnect
    }
    Write-TuiInfo "被控端組件部署完成！記得登入 Tailscale 並開啟「Run unattended」，以及打開 https://localhost:47990 初始化 Sunshine。"
}

function Invoke-ClientFullSetup {
    Confirm-InstallLocations -IncludeAppBase $true -IncludeToolsDir $false
    Write-TuiStep "開始主控端 (Client) 完整配置：Tailscale + Moonlight"
    Install-Tailscale
    Install-Moonlight
    $ansKde = Read-Host "是否一併安裝 KDE Connect (支援背景自動同步 Ctrl+C / Ctrl+V)？(Y/n)"
    if ($ansKde -notmatch "^[nN]") {
        Install-KdeConnect
    }
    $ans = Read-Host "是否一併安裝 LocalSend (跨設備手動傳檔/傳字用)？(y/N)"
    if ($ans -match "^[yY]") {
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
            & $mmExe /scomma $tmpCsv
            Start-Sleep -Milliseconds 300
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

function Set-SunshinePrivacyMode {
    param([bool]$Enable)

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

    Copy-Item $st.AppsJsonPath "$($st.AppsJsonPath).bak" -Force

    if ($Enable) {
        if (-not $st.MmToolOk) {
            Write-TuiWarn "尚未安裝 MultiMonitorTool.exe，正在自動補裝..."
            Install-MultiMonitorTool
        }
        $mmExe = Join-Path $global:ToolsDir "MultiMonitorTool.exe"
        $mons = @(Get-FriendlyMonitorList)
        $virtualMons = @($mons | Where-Object { $_.IsVirtual })

        if ($virtualMons.Count -eq 0) {
            Write-TuiWarn "目前尚未偵測到任何啟用中的虛擬螢幕！"
            $instVdd = Read-Host "是否立即安裝 / 啟用 Virtual Display Driver？(Y/n)"
            if ($instVdd -notmatch "^[nN]") {
                Install-VirtualDisplayDriver
                $mons = @(Get-FriendlyMonitorList)
                $virtualMons = @($mons | Where-Object { $_.IsVirtual })
            }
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

        $physMons = @($mons | Where-Object { -not $_.IsVirtual })
        $vddDisp = ""
        $physList = @()

        if ($virtualMons.Count -ge 1 -and $physMons.Count -ge 1) {
            $vIndices = @(); $pIndices = @()
            for ($i = 0; $i -lt $mons.Count; $i++) {
                if ($mons[$i].IsVirtual) { $vIndices += ($i + 1) } else { $pIndices += ($i + 1) }
            }
            Write-Host "`n已自動配對：連線時關閉實體螢幕 [$($pIndices -join ', ')]，只保留虛擬螢幕 [$($vIndices[0])]。" -ForegroundColor Green
            $useAuto = Read-Host "是否直接套用此配對？(Y/n)"
            if ($useAuto -notmatch "^[nN]") {
                $vddDisp = $virtualMons[0].Device
                $physList = @($physMons | ForEach-Object { $_.Device })
            }
        }

        if (-not $vddDisp) {
            $vPick = (Read-Host "請輸入要當作「虛擬螢幕」的編號 [1-$($mons.Count)]").Trim()
            $vIdx = 0
            if (-not [int]::TryParse($vPick, [ref]$vIdx) -or $vIdx -lt 1 -or $vIdx -gt $mons.Count) {
                Write-TuiErr "無效的螢幕編號。"
                return
            }
            $vddDisp = $mons[$vIdx - 1].Device

            $pPickRaw = (Read-Host "請輸入要關閉的「實體螢幕」編號（多顆以空白或逗號分隔，直接 Enter 代表除虛擬外全部）").Trim()
            if (-not $pPickRaw) {
                for ($i = 0; $i -lt $mons.Count; $i++) {
                    if (($i + 1) -ne $vIdx) { $physList += $mons[$i].Device }
                }
            } else {
                foreach ($tok in ($pPickRaw -split '[\s,]+')) {
                    $pIdx = 0
                    if ([int]::TryParse($tok, [ref]$pIdx) -and $pIdx -ge 1 -and $pIdx -le $mons.Count -and $pIdx -ne $vIdx) {
                        $physList += $mons[$pIdx - 1].Device
                    }
                }
            }
        }

        if ($physList.Count -eq 0) {
            Write-TuiErr "未選擇任何實體螢幕，已取消。"
            return
        }

        $physRaw = $physList -join ' '
        $primaryPhys = $physList[0]

        $prepCmds = @(
            @{ do = "`"$mmExe`" /enable $vddDisp"; undo = "`"$mmExe`" /enable $physRaw" },
            @{ do = "`"$mmExe`" /SetPrimary $vddDisp"; undo = "`"$mmExe`" /SetPrimary $primaryPhys" },
            @{ do = "`"$mmExe`" /disable $physRaw"; undo = "`"$mmExe`" /disable $vddDisp" }
        )
        $desktop | Add-Member -NotePropertyName "prep-cmd" -NotePropertyValue $prepCmds -Force
        Write-TuiInfo "已將防窺切換指令寫入 $($st.AppsJsonPath)（備份：apps.json.bak）"
    } else {
        if ($desktop.PSObject.Properties['prep-cmd']) {
            $desktop.PSObject.Properties.Remove('prep-cmd')
        }
        Write-TuiInfo "已從 Desktop 移除防窺指令。"
    }

    $outJson = $json | ConvertTo-Json -Depth 10
    [System.IO.File]::WriteAllText($st.AppsJsonPath, $outJson, $utf8NoBom)

    $restart = Read-Host "是否立即重啟 SunshineService 使設定生效？(Y/n)"
    if ($restart -notmatch "^[nN]") {
        try {
            Restart-Service "SunshineService" -Force -ErrorAction Stop
            Write-TuiInfo "SunshineService 已重啟並套用新設定！"
        } catch {
            Write-TuiWarn "重啟服務需要管理員權限，請以系統管理員重開或手動於服務管理重啟 SunshineService。"
        }
    }
}

function Invoke-NetworkAndPrivacyHelper {
    Write-TuiBanner -Title "Tailscale P2P 連線與防窺螢幕設定"
    $st = Get-RemoteComponentStates
    if ($st.TailscaleOk) {
        Write-TuiStep "Tailscale 狀態 (確認對方顯示 direct 而非 relay)："
        & $st.TailscaleExe status
    } else {
        Write-TuiWarn "尚未安裝 Tailscale。"
    }

    if ($st.SunshineOk) {
        $dxgi = Join-Path (Split-Path -Parent $st.SunshineExe) "tools\dxgi-info.exe"
        if (Test-Path $dxgi) {
            Write-Host "`n"
            Write-TuiStep "Sunshine 偵測到的顯示器列表 (dxgi-info.exe)："
            & $dxgi
        }
    }

    Write-Host "`n--------------------------------------------------------" -ForegroundColor DarkGray
    Write-Host "  [1] 一鍵寫入 / 啟用防窺模式 (自動配置 Sunshine apps.json)" -ForegroundColor Cyan
    Write-Host "  [2] 停用 / 還原防窺模式 (移除 Desktop prep-cmd)" -ForegroundColor Yellow
    Write-Host "  [3] 開啟 Sunshine 管理後台 (https://localhost:47990)" -ForegroundColor Green
    if ($st.DittoOk) {
        if ($st.DittoRunning) {
            Write-Host "  [4] 終止 Ditto 背景服務 (目前運行中)" -ForegroundColor Red
        } else {
            Write-Host "  [4] 啟動 Ditto 背景服務 (目前未啟動)" -ForegroundColor Cyan
        }
    }
    if ($st.KdeConnectOk) {
        if ($st.KdeConnectRunning) {
            Write-Host "  [5] 終止 KDE Connect 背景服務 (目前運行中)" -ForegroundColor Red
        } else {
            Write-Host "  [5] 啟動 KDE Connect 背景服務 (目前未啟動)" -ForegroundColor Cyan
        }
        Write-Host "  [6] 開啟 KDE Connect 配對與設定視窗" -ForegroundColor White
    }
    Write-Host "  [0] 返回主選單" -ForegroundColor Gray
    $sub = (Read-Host "請選擇操作 [0-6]").Trim()
    switch ($sub) {
        "1" { Set-SunshinePrivacyMode -Enable $true }
        "2" { Set-SunshinePrivacyMode -Enable $false }
        "3" { Start-Process "https://localhost:47990" }
        "4" {
            if (-not $st.DittoOk) { Write-TuiErr "尚未安裝 Ditto。"; return }
            if ($st.DittoRunning) {
                Get-Process "Ditto" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                Write-TuiInfo "已終止 Ditto。"
            } else {
                Start-Process $st.DittoExe
                Write-TuiInfo "已於背景啟動 Ditto！"
            }
        }
        "5" {
            if (-not $st.KdeConnectOk) { Write-TuiErr "尚未安裝 KDE Connect。"; return }
            if ($st.KdeConnectRunning) {
                Get-Process "kdeconnectd", "kdeconnect-indicator", "kdeconnect-app" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                Write-TuiInfo "已終止 KDE Connect 背景服務。"
            } else {
                Start-Process $st.KdeConnectExe
                Write-TuiInfo "已於背景啟動 KDE Connect！"
            }
        }
        "6" {
            if (-not $st.KdeConnectOk) { Write-TuiErr "尚未安裝 KDE Connect。"; return }
            $kdeApp = Join-Path (Split-Path -Parent $st.KdeConnectExe) "kdeconnect-app.exe"
            if (Test-Path $kdeApp) { Start-Process $kdeApp } else { Start-Process $st.KdeConnectExe }
        }
        "0" { return }
        default { Write-TuiErr "無效選項。" }
    }
}

Invoke-TuiMenuLoop -Title "低延遲遠端桌面一鍵部署工具箱 (Tailscale + Sunshine + Moonlight)" -GetStatusItems {
    $st = Get-RemoteComponentStates

    @(
        @{ Label = "工具目錄"; Value = $global:ToolsDir; Color = "Cyan" },
        @{ Label = "Tailscale"; Value = $(if ($st.TailscaleOk) { "[已安裝] $(if ($st.TailscaleIp) { "IP: $($st.TailscaleIp)" } else { '未登入/未連線' })" } else { "[未安裝]" }); Color = $(if ($st.TailscaleIp) { "Green" } elseif ($st.TailscaleOk) { "Yellow" } else { "Red" }) },
        @{ Label = "Sunshine"; Value = $(if ($st.SunshineOk) { "[已安裝] Service: $(if ($st.SunshineSvc) { $st.SunshineSvc.Status } else { '未註冊服務' })" } else { "[未安裝]" }); Color = $(if ($st.SunshineSvc -and $st.SunshineSvc.Status -eq 'Running') { "Green" } elseif ($st.SunshineOk) { "Yellow" } else { "Gray" }) },
        @{ Label = "Moonlight"; Value = $(if ($st.MoonlightOk) { "[已安裝] 主控端就緒" } else { "[未安裝]" }); Color = $(if ($st.MoonlightOk) { "Green" } else { "Gray" }) },
        @{ Label = "VDD 虛擬螢幕"; Value = $(if ($st.VddOk) { "[已安裝] Virtual Display Driver" } else { "[未安裝] 防窺必備" }); Color = $(if ($st.VddOk) { "Green" } else { "Gray" }) },
        @{ Label = "防窺模式"; Value = $(if ($st.PrivacyOk) { "[已啟用] Sunshine prep-cmd 已配置" } else { "[未啟用] 可於 [4] 一鍵開啟" }); Color = $(if ($st.PrivacyOk) { "Green" } else { "Yellow" }) },
        @{ Label = "MultiMonitor"; Value = $(if ($st.MmToolOk) { "[已就緒] $(Join-Path $global:ToolsDir 'MultiMonitorTool.exe')" } else { "[未下載] 防窺切螢幕用" }); Color = $(if ($st.MmToolOk) { "Green" } else { "Gray" }) },
        @{ Label = "Ditto 剪貼簿"; Value = $(if ($st.DittoOk) { if ($st.DittoRunning) { "[已安裝] 背景運行中 (支援 IP 直連同步)" } else { "[已安裝] 未啟動 (可於 [4] 啟動)" } } else { "[未安裝] (推薦，Tailscale IP 直連同步)" }); Color = $(if ($st.DittoRunning) { "Green" } elseif ($st.DittoOk) { "Yellow" } else { "Gray" }) },
        @{ Label = "KDE Connect"; Value = $(if ($st.KdeConnectOk) { if ($st.KdeConnectRunning) { "[已安裝] 背景運行中 (同區網同步)" } else { "[已安裝] 未啟動" } } else { "[未安裝] (可選)" }); Color = $(if ($st.KdeConnectRunning) { "Green" } elseif ($st.KdeConnectOk) { "Yellow" } else { "Gray" }) },
        @{ Label = "LocalSend"; Value = $(if ($st.LocalSendOk) { "[已安裝] 跨機手動傳檔/傳字" } else { "[未安裝] (可選)" }); Color = $(if ($st.LocalSendOk) { "Green" } else { "Gray" }) }
    )
} -Options @(
    @{ Key = "1"; Label = "被控端一鍵部署 (Host：Tailscale + Sunshine + VDD + MultiMonitor)"; Color = "Cyan"; Action = { Invoke-HostFullSetup } },
    @{ Key = "2"; Label = "主控端一鍵部署 (Client：Tailscale + Moonlight + LocalSend)"; Color = "Cyan"; Action = { Invoke-ClientFullSetup } },
    @{ Key = "3"; Label = "單獨補裝 / 更新單一組件 (子選單)"; Color = "White"; Action = { Invoke-InstallSingleMenu } },
    @{ Key = "4"; Label = "連線診斷、防窺指令與 Sunshine 後台"; Color = "Yellow"; Action = { Invoke-NetworkAndPrivacyHelper } },
    @{ Key = "5"; Label = "變更可攜工具目錄 (記憶於 HKCU)"; Color = "White"; Action = {
        $custom = Read-Host "請輸入新的工具目錄 (目前: $global:ToolsDir)"
        if ($custom) {
            $global:ToolsDir = $custom.Trim().Trim('"')
            Set-SavedAppPath -AppName "RemoteDesktop" -Path $global:ToolsDir | Out-Null
            Write-TuiInfo "已切換並記憶目錄至：$global:ToolsDir"
        }
    } },
    @{ Key = "6"; Label = "解除安裝 / 清理遠端桌面組件 (子選單)"; Color = "Red"; Action = { Invoke-UninstallMenu } }
)
