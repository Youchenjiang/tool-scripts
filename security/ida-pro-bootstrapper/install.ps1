# ==============================================================================
# @tool-id: ida
# @version: 2.0.0
# @use: CondaEnv, Shortcut, PathScanner, Tui
# IDA Professional 9.1 - 一鍵自動化安裝、環境配置與維護工具箱
# ==============================================================================
[CmdletBinding()]
param (
    [Parameter(Position = 0)]
    [string]$IdaPath
)

$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } elseif ($env:TS_POLYGLOT_DIR) { $env:TS_POLYGLOT_DIR.TrimEnd('\') } else { (Get-Location).Path }

#region CommonLibLoader
$__repoRoot = Split-Path -Parent (Split-Path -Parent $ScriptDir)
foreach ($__mod in @("CondaEnv", "Shortcut", "PathScanner", "Tui")) {
    $__modPath = Join-Path $__repoRoot "common\lib\ps\$__mod.ps1"
    if (Test-Path $__modPath) { . $__modPath }
}
#endregion CommonLibLoader

$global:IdaInstallDir = Resolve-AppDirectory `
    -AppName "IDA Pro 9.1" `
    -MarkerFile "ida.exe" `
    -OverridePath $IdaPath `
    -ScriptDir $ScriptDir `
    -RegistryDisplayPattern "*IDA*" `
    -CustomRegistryKeys @(@{ Path = "HKCU:\Software\Hex-Rays\IDA"; ValueName = "InputDirectory" }) `
    -DirNamePatterns @("*IDA*")

if (-not $global:IdaInstallDir) { exit 1 }

function Setup-IdaPySwitch {
    $switcher = Join-Path $global:IdaInstallDir "idapyswitch.exe"
    $dllPath = Join-Path $global:IdaInstallDir ".conda\python3.dll"

    if (-not (Test-Path $switcher)) { Write-TuiErr "未在 IDA 目錄找到 idapyswitch.exe！"; return $false }
    if (-not (Test-Path $dllPath)) { Write-TuiErr ".conda 未就緒，缺少 python3.dll！"; return $false }

    Write-TuiStep "正在透過 idapyswitch 將 IDAPython 綁定至本地 .conda..."
    & $switcher --force-path $dllPath
    Write-TuiInfo "成功完成 IDAPython 綁定至: $dllPath"
    return $true
}

function Setup-IdaLib {
    $pythonExe = Join-Path $global:IdaInstallDir ".conda\python.exe"
    $idalibDir = Join-Path $global:IdaInstallDir "idalib\python"

    if (-not (Test-Path $idalibDir)) {
        Write-Host "  [!] 未在目錄找到 idalib\python，略過 idalib 安裝。" -ForegroundColor DarkGray
        return $true
    }

    Write-TuiStep "正在安裝 idalib (idapro Python 套件)..."
    & $pythonExe -m pip install (Join-Path $idalibDir ".") --no-warn-script-location

    $activateScript = Join-Path $idalibDir "py-activate-idalib.py"
    if (Test-Path $activateScript) {
        Write-TuiStep "正在啟用 idalib 動態庫配置..."
        & $pythonExe $activateScript
    }

    Write-TuiInfo "idalib 安裝與啟用完成！"
    return $true
}

function Setup-IdaFeeds {
    $pythonExe = Join-Path $global:IdaInstallDir ".conda\python.exe"
    $feedsDir = Join-Path $global:IdaInstallDir "plugins\ida_feeds"

    if (-not (Test-Path $feedsDir)) {
        Write-Host "  [!] 未找到 plugins\ida_feeds 目錄，略過 feeds 配置。" -ForegroundColor DarkGray
        return $true
    }

    $reqFile = Join-Path $feedsDir "requirements.txt"
    if (Test-Path $reqFile) {
        Write-TuiStep "正在安裝 ida_feeds 相依套件 (rpyc, PyQt5 等)..."
        & $pythonExe -m pip install -r $reqFile --no-warn-script-location
        Write-TuiInfo "ida_feeds 相依套件安裝完成！"
    }

    $flairDir = Join-Path $global:IdaInstallDir "tools\flair"
    $configFile = Join-Path $feedsDir "config.json"
    $flairJsonPath = ($flairDir -replace "\\", "/")
    $configContent = @"
{
    "flair": "$flairJsonPath"
}
"@
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($configFile, $configContent, $utf8NoBom)
    Write-TuiInfo "自動配置 ida_feeds\config.json (flair: $flairJsonPath) 完成！"
    return $true
}

function Apply-KeygenAndPatch {
    $pythonExe = Join-Path $global:IdaInstallDir ".conda\python.exe"
    $keygenScript = Join-Path $global:IdaInstallDir "keygen3.py"

    if (-not (Test-Path $keygenScript)) {
        Write-Host "  [!] 目錄未找到 keygen3.py，略過授權補丁步驟。" -ForegroundColor DarkGray
        return $true
    }

    Write-TuiStep "正在執行 keygen3.py 產生授權憑證與 DLL 模組補丁..."
    Push-Location $global:IdaInstallDir
    try { & $pythonExe "keygen3.py" } finally { Pop-Location }

    foreach ($dllName in @("ida.dll", "ida32.dll")) {
        $dllPath = Join-Path $global:IdaInstallDir $dllName
        $patchedPath = Join-Path $global:IdaInstallDir "$dllName.patched"
        if (Test-Path $patchedPath) {
            $bakPath = Join-Path $global:IdaInstallDir "$dllName.bak"
            if (-not (Test-Path $bakPath)) { Copy-Item $dllPath $bakPath -Force }
            Move-Item $patchedPath $dllPath -Force
            Write-TuiInfo "成功套用 $dllName 補丁！"
        }
    }

    $hexlic = Join-Path $global:IdaInstallDir "idapro.hexlic"
    if (Test-Path $hexlic) {
        $appdataHexRays = Join-Path $env:APPDATA "Hex-Rays\IDA Pro"
        if (-not (Test-Path $appdataHexRays)) { New-Item -ItemType Directory -Path $appdataHexRays -Force | Out-Null }
        Copy-Item $hexlic (Join-Path $appdataHexRays "idapro.hexlic") -Force
        Copy-Item $hexlic (Join-Path $env:APPDATA "Hex-Rays\idapro.hexlic") -Force
        Write-TuiInfo "idapro.hexlic 授權檔已部署至目錄與 %APPDATA%！"
    }
    return $true
}

function Register-IdaShortcuts {
    $idaExe = Join-Path $global:IdaInstallDir "ida.exe"
    $icoPath = Join-Path $global:IdaInstallDir "ida.ico"
    New-DualShortcuts -ShortcutName "IDA Professional 9.1" -TargetPath $idaExe -WorkingDirectory $global:IdaInstallDir -IconPath $icoPath -Description "IDA Professional 9.1" | Out-Null
}

function Run-FullSetup {
    $prefix = Join-Path $global:IdaInstallDir ".conda"
    if (-not (New-ProjectCondaEnv -PrefixPath $prefix -PythonVersion "3.11")) { return }
    Setup-IdaPySwitch | Out-Null
    Setup-IdaLib | Out-Null
    Setup-IdaFeeds | Out-Null
    Apply-KeygenAndPatch | Out-Null
    Register-IdaShortcuts
    Write-TuiInfo "IDA Professional 9.1 全自動配置已完成！"
}

Invoke-TuiMenuLoop -Title "IDA Professional 9.1 一鍵自動化維護工具箱" -GetStatusItems {
    $condaReady = Test-Path (Join-Path $global:IdaInstallDir ".conda\python.exe")
    $licReady = (Test-Path (Join-Path $global:IdaInstallDir "idapro.hexlic")) -or (Test-Path (Join-Path $env:APPDATA "Hex-Rays\IDA Pro\idapro.hexlic"))
    $sc = Test-DualShortcuts -ShortcutName "IDA Professional 9.1"

    $idaPyOk = $false
    if ($condaReady) {
        $regPy = Get-ItemProperty "HKCU:\Software\Hex-Rays\IDA" -Name "Python3TargetDLL" -ErrorAction SilentlyContinue
        if ($regPy -and ($regPy.Python3TargetDLL -like "*$($global:IdaInstallDir)*")) { $idaPyOk = $true }
    }

    @(
        @{ Label = "IDA 目錄"; Value = $global:IdaInstallDir; Color = "Cyan" },
        @{ Label = ".conda"; Value = $(if ($condaReady) { "[已就緒] Python 3.11 本地隔離環境" } else { "[未建立] 尚未建立本地 .conda 環境" }); Color = $(if ($condaReady) { "Green" } else { "Red" }) },
        @{ Label = "IDAPython"; Value = $(if ($idaPyOk) { "[已綁定] 已對齊本地 .conda\python3.dll" } else { "[未配置] 需要執行 idapyswitch" }); Color = $(if ($idaPyOk) { "Green" } else { "Red" }) },
        @{ Label = "授權狀態"; Value = $(if ($licReady) { "[已激活] idapro.hexlic" } else { "[未激活] 需要執行 keygen3.py 補丁" }); Color = $(if ($licReady) { "Green" } else { "Red" }) },
        @{ Label = "系統捷徑"; Value = $(if ($sc.Desktop -or $sc.StartMenu) { "[已就緒]" } else { "[未建立]" }); Color = $(if ($sc.Desktop -or $sc.StartMenu) { "Green" } else { "Yellow" }) }
    )
} -Options @(
    @{ Key = "1"; Label = "一鍵全自動完整配置 (推薦全新環境或修復)"; Color = "Cyan"; Action = { Run-FullSetup } },
    @{ Key = "2"; Label = "重新啟用授權與 DLL 補丁 (重跑 keygen3.py 與 patch)"; Color = "Yellow"; Action = { Apply-KeygenAndPatch } },
    @{ Key = "3"; Label = "修復 / 重新綁定 IDAPython (idapyswitch)"; Color = "White"; Action = { Setup-IdaPySwitch } },
    @{ Key = "4"; Label = "重新建立捷徑 (桌面與開始功能表)"; Color = "White"; Action = { Register-IdaShortcuts } },
    @{ Key = "5"; Label = "直接啟動 IDA Pro 9.1 (ida.exe)"; Color = "Green"; Action = {
        $idaExe = Join-Path $global:IdaInstallDir "ida.exe"
        if (Test-Path $idaExe) { Start-Process $idaExe -WorkingDirectory $global:IdaInstallDir; Write-TuiInfo "已啟動 IDA Pro 9.1！" } else { Write-TuiErr "未找到 ida.exe！" }
    } },
    @{ Key = "6"; Label = "變更 / 重新指定 IDA 目錄"; Color = "Yellow"; Action = {
        $custom = Read-Host "請輸入新的 IDA 安裝目錄"
        if ($custom -and (Test-Path (Join-Path $custom.Trim().Trim('"') "ida.exe"))) {
            $global:IdaInstallDir = (Resolve-Path $custom.Trim().Trim('"')).Path
            Set-SavedAppPath -AppName "IDA Pro 9.1" -Path $global:IdaInstallDir | Out-Null
            Write-TuiInfo "已切換並記憶目錄至：$global:IdaInstallDir"
        } else {
            Write-TuiErr "指定目錄不存在或未包含 ida.exe！"
        }
    } }
)
