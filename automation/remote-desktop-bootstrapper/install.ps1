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
    if ($ok) { return }

    $vddDir = Join-Path $global:ToolsDir "VirtualDisplayDriver"
    $res = Install-GitHubLatestAsset -DisplayName "Virtual Display Driver" -Repo "VirtualDrivers/Virtual-Display-Driver" -AssetPattern "VDD.Control*.zip" -DestDir $vddDir
    if (-not $res) { return }

    $installBat = Get-ChildItem -Path $vddDir -Filter "*install*.bat" -Recurse | Select-Object -First 1
    if ($installBat) {
        Write-TuiWarn "已下載虛擬螢幕驅動至 $vddDir，即將開啟安裝腳本 (需管理員權限)..."
        Start-Process "cmd.exe" -ArgumentList "/c `"$($installBat.FullName)`"" -Verb RunAs -Wait
    } else {
        Write-TuiInfo "虛擬螢幕驅動控制工具已下載至 $vddDir。"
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
        VddOk        = $vddInstalled
        MmToolOk     = $mmTool
        LocalSendOk  = [bool]$localSend
    }
}

function Invoke-InstallSingleMenu {
    $st = Get-RemoteComponentStates
    $catalog = @(
        @{ Installed = $st.TailscaleOk; Label = "Tailscale (虛擬區網)"; Action = { Install-Tailscale } },
        @{ Installed = $st.SunshineOk;  Label = "Sunshine (被控端串流主程式)"; Action = { Install-Sunshine } },
        @{ Installed = $st.MoonlightOk; Label = "Moonlight (主控端連線程式)"; Action = { Install-Moonlight } },
        @{ Installed = $st.VddOk;       Label = "Virtual Display Driver (虛擬防窺螢幕驅動)"; Action = { Install-VirtualDisplayDriver } },
        @{ Installed = $st.MmToolOk;    Label = "MultiMonitorTool (多螢幕防窺切換工具)"; Action = { Install-MultiMonitorTool } },
        @{ Installed = $st.LocalSendOk; Label = "LocalSend (跨機文字剪貼簿與檔案互傳)"; Action = { Install-LocalSend } }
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
    if ($st.MmToolOk)    { $entries.Add(@{ Label = "單獨移除：MultiMonitorTool (並清理 User PATH)"; Color = "White"; Action = { Remove-MultiMonitorTool } }) }
    if ($st.LocalSendOk) { $entries.Add(@{ Label = "單獨移除：LocalSend"; Color = "White"; Action = { Uninstall-ViaWinget "LocalSend" "LocalSend.LocalSend" "LocalSend" | Out-Null } }) }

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

function Invoke-HostFullSetup {
    Write-TuiStep "開始被控端 (Host) 完整配置：Tailscale + Sunshine + 虛擬螢幕 + MultiMonitorTool"
    Install-Tailscale
    Install-Sunshine
    Install-MultiMonitorTool
    $ans = Read-Host "是否一併安裝 Virtual Display Driver (連線自動關實體螢幕防窺用)？(Y/n)"
    if ($ans -notmatch "^[nN]") {
        Install-VirtualDisplayDriver
    }
    Write-TuiInfo "被控端組件部署完成！記得登入 Tailscale 並開啟「Run unattended」，以及打開 https://localhost:47990 初始化 Sunshine。"
}

function Invoke-ClientFullSetup {
    Write-TuiStep "開始主控端 (Client) 完整配置：Tailscale + Moonlight"
    Install-Tailscale
    Install-Moonlight
    $ans = Read-Host "是否一併安裝 LocalSend (補齊跨設備剪貼簿文字/檔案互傳)？(Y/n)"
    if ($ans -notmatch "^[nN]") {
        Install-LocalSend
    }
    Write-TuiInfo "主控端組件部署完成！登入同一個 Tailscale 帳號後，在 Moonlight 輸入被控端 100.x.y.z 即可配對。"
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
        Write-Host "`n請對照上方 dxgi-info 輸出填入螢幕代號（直接按 Enter 使用預設值）：" -ForegroundColor Cyan
        $vddDisp = (Read-Host "虛擬螢幕代號 (預設 \\.\DISPLAY3)").Trim()
        if (-not $vddDisp) { $vddDisp = "\\.\DISPLAY3" }
        $physRaw = (Read-Host "實體螢幕代號，多顆請以空白分隔 (預設 \\.\DISPLAY1 \\.\DISPLAY2)").Trim()
        if (-not $physRaw) { $physRaw = "\\.\DISPLAY1 \\.\DISPLAY2" }
        $primaryPhys = ($physRaw -split '\s+')[0]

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
    Write-Host "  [0] 返回主選單" -ForegroundColor Gray
    $sub = (Read-Host "請選擇操作 [0-3]").Trim()
    switch ($sub) {
        "1" { Set-SunshinePrivacyMode -Enable $true }
        "2" { Set-SunshinePrivacyMode -Enable $false }
        "3" { Start-Process "https://localhost:47990" }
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
        @{ Label = "LocalSend"; Value = $(if ($st.LocalSendOk) { "[已安裝] 跨機剪貼簿/傳檔" } else { "[未安裝] (可選)" }); Color = $(if ($st.LocalSendOk) { "Green" } else { "Gray" }) }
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
