# ==============================================================================
# @tool-id: ghidra
# @version: 2.2.0
# @use: Downloader, JavaEnv, PathScanner, Shortcut, Tui
# Ghidra SRE 12.2 + JDK 25 LTS Automated Installer & Zero-Console Bootstrapper
# ==============================================================================
[CmdletBinding()]
param(
    [string]$InstallDir = ""
)

$ErrorActionPreference = "Stop"
$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } elseif ($env:TS_POLYGLOT_DIR) { $env:TS_POLYGLOT_DIR.TrimEnd('\') } else { (Get-Location).Path }

#region CommonLibLoader
$__repoRoot = Split-Path -Parent (Split-Path -Parent $ScriptDir)
foreach ($__mod in @("Downloader", "JavaEnv", "PathScanner", "Shortcut", "Tui")) {
    $__modPath = Join-Path $__repoRoot "common\lib\ps\$__mod.ps1"
    if (Test-Path $__modPath) { . $__modPath }
}
#endregion CommonLibLoader

$global:GhidraDir = if ($InstallDir) {
    $InstallDir.Trim().Trim('"')
} else {
    $detected = Find-InstalledAppPath -MarkerFile "ghidraRun.bat" -AppName "Ghidra" -DirNamePatterns @("*Ghidra*")
    if ($detected) { $detected } else { "C:\MyAPP\Sec\Ghidra" }
}
Set-SavedAppPath -AppName "Ghidra" -Path $global:GhidraDir | Out-Null

function Install-GhidraDistribution {
    param([string]$TargetDir)

    if (Test-Path "$TargetDir\ghidraRun.bat") {
        Write-TuiInfo "Ghidra already exists at: $TargetDir"
        return $true
    }

    Write-TuiStep "Downloading Ghidra 12.2 (Official Release for JDK 25)..."
    $parentDir = Split-Path $TargetDir
    if (-not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    $url = "https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_12.2_build/ghidra_12.2_PUBLIC_20261016.zip"
    $zipPath = Join-Path $parentDir "ghidra_download.zip"

    $ok = Invoke-ResilientDownload -Url $url -OutFile $zipPath -MinBytes (200 * 1024 * 1024)
    if (-not $ok) { Write-TuiErr "Failed to download Ghidra 12.2."; return $false }

    Write-TuiStep "Extracting archive to target directory..."
    Expand-ArchiveFast -ArchivePath $zipPath -DestinationPath $parentDir | Out-Null
    Remove-Item $zipPath -Force -ErrorAction SilentlyContinue

    $extractedFolder = Join-Path $parentDir "ghidra_12.2_PUBLIC"
    if ((Test-Path $extractedFolder) -and ($extractedFolder -ne $TargetDir)) {
        if (Test-Path $TargetDir) { Remove-Item $TargetDir -Recurse -Force }
        Rename-Item $extractedFolder (Split-Path $TargetDir -Leaf)
    }

    Write-TuiInfo "Extracted and configured target directory: $TargetDir"
    return $true
}

function Configure-GhidraLaunchers {
    param(
        [string]$TargetDir,
        [string]$JdkPath
    )

    Write-TuiStep "Configuring silent launcher & launch properties..."

    $launchProps = Join-Path $TargetDir "support\launch.properties"
    if ((Test-Path $launchProps) -and $JdkPath) {
        $content = Get-Content $launchProps -Raw
        if ($content -match "JAVA_HOME_OVERRIDE=") {
            $content = $content -replace "JAVA_HOME_OVERRIDE=.*", "JAVA_HOME_OVERRIDE=$JdkPath"
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($launchProps, $content, $utf8NoBom)
            Write-TuiInfo "Set JAVA_HOME_OVERRIDE in launch.properties -> $JdkPath (UTF-8 No BOM)"
        }
    }

    $launchBat = Join-Path $TargetDir "support\launch.bat"
    if (Test-Path $launchBat) {
        $content = Get-Content $launchBat -Raw
        if ($content -match 'start "%APPNAME%" /B "!JAVA_CMD!"') {
            $content = $content.Replace('start "%APPNAME%" /B "!JAVA_CMD!"', 'start "%APPNAME%" "!JAVA_CMD!"')
            $content = $content.Replace('%SystemRoot%\System32\timeout.exe /NOBREAK 1 > NUL', 'ping -n 2 127.0.0.1 >nul')
            Set-Content -Path $launchBat -Value $content -Encoding ASCII
            Write-TuiInfo "Optimized launch.bat background execution parameters"
        }
    }

    $ghidraBat = Join-Path $TargetDir "Ghidra.bat"
    $batContent = @"
@echo off
setlocal
cd /d "%~dp0"

if not defined JAVA_HOME (
    if exist "$JdkPath" (
        set "JAVA_HOME=$JdkPath"
    ) else if exist "C:\MyAPP\Dev\Env\jdk-25" (
        set "JAVA_HOME=C:\MyAPP\Dev\Env\jdk-25"
    ) else if exist "C:\Program Files\Java\jdk-25" (
        set "JAVA_HOME=C:\Program Files\Java\jdk-25"
    )
)

call "%~dp0ghidraRun.bat" %*
"@
    Set-Content -Path $ghidraBat -Value $batContent -Encoding ASCII
    Write-TuiInfo "Created Ghidra.bat launcher"

    $ghidraVbs = Join-Path $TargetDir "Ghidra.vbs"
    New-SilentVbsLauncher -VbsPath $ghidraVbs -TargetRelativeOrFullCommand "Ghidra.bat" | Out-Null
    Write-TuiInfo "Created Ghidra.vbs (silent background wrapper)"
}

function Register-GhidraShortcuts {
    $targetVbs = Join-Path $global:GhidraDir "Ghidra.vbs"
    $iconPath = Join-Path $global:GhidraDir "support\ghidra.ico"
    New-DualShortcuts -ShortcutName "Ghidra" -TargetPath "wscript.exe" -Arguments "`"$targetVbs`"" -WorkingDirectory $global:GhidraDir -IconPath $iconPath -Description "Ghidra Software Reverse Engineering Framework" | Out-Null
}

function Run-FullSetup {
    $jdk = Find-JavaJdk -MinMajorVersion 25
    if (-not $jdk) {
        $jdk = Install-AdoptiumJdk -MajorVersion 25 -TargetBaseDir "C:\MyAPP\Dev\Env" -SetUserJavaHome
    }
    if (-not $jdk) {
        Write-TuiErr "無法取得 JDK 25+，中止安裝。"
        return
    }
    Write-TuiInfo "使用 JDK $($jdk.Version): $($jdk.Home)"
    if (-not (Install-GhidraDistribution -TargetDir $global:GhidraDir)) { return }
    Configure-GhidraLaunchers -TargetDir $global:GhidraDir -JdkPath $jdk.Home
    Register-GhidraShortcuts
    Write-TuiInfo "Ghidra 12.2 一鍵自動化配置完成！"
}

Invoke-TuiMenuLoop -Title "Ghidra SRE 12.2 + JDK 25 一鍵維護工具箱" -GetStatusItems {
    $jdk = Find-JavaJdk -MinMajorVersion 25
    $ghidraReady = Test-Path (Join-Path $global:GhidraDir "ghidraRun.bat")
    $vbsReady = Test-Path (Join-Path $global:GhidraDir "Ghidra.vbs")
    $sc = Test-DualShortcuts -ShortcutName "Ghidra"

    @(
        @{ Label = "Ghidra 目錄"; Value = $global:GhidraDir; Color = "Cyan" },
        @{ Label = "JDK 25+"; Value = $(if ($jdk) { "[已就緒] JDK $($jdk.Version) @ $($jdk.Home)" } else { "[未安裝] 需部署 OpenJDK 25 LTS" }); Color = $(if ($jdk) { "Green" } else { "Red" }) },
        @{ Label = "主程式狀態"; Value = $(if ($ghidraReady) { "[已就緒] ghidraRun.bat" } else { "[未下載] 尚未部署 Ghidra 12.2" }); Color = $(if ($ghidraReady) { "Green" } else { "Yellow" }) },
        @{ Label = "靜音啟動器"; Value = $(if ($vbsReady) { "[已就緒] Ghidra.vbs (無黑窗)" } else { "[未建立]" }); Color = $(if ($vbsReady) { "Green" } else { "Yellow" }) },
        @{ Label = "系統捷徑"; Value = $(if ($sc.Desktop -or $sc.StartMenu) { "[已就緒]" } else { "[未建立]" }); Color = $(if ($sc.Desktop -or $sc.StartMenu) { "Green" } else { "Yellow" }) }
    )
} -Options @(
    @{ Key = "1"; Label = "一鍵全自動完整配置 (JDK 25 + Ghidra 12.2 + 捷徑)"; Color = "Cyan"; Action = { Run-FullSetup } },
    @{ Key = "2"; Label = "修復 launch.properties (No BOM) 與靜音啟動器"; Color = "White"; Action = {
        $jdk = Find-JavaJdk -MinMajorVersion 25
        if ($jdk -and (Test-Path (Join-Path $global:GhidraDir "ghidraRun.bat"))) {
            Configure-GhidraLaunchers -TargetDir $global:GhidraDir -JdkPath $jdk.Home
        } else {
            Write-TuiErr "缺少 JDK 25+ 或 Ghidra 主程式！"
        }
    } },
    @{ Key = "3"; Label = "重新建立桌面與開始功能表捷徑"; Color = "White"; Action = { Register-GhidraShortcuts } },
    @{ Key = "4"; Label = "直接啟動 Ghidra 12.2 (無黑窗)"; Color = "Green"; Action = {
        $vbs = Join-Path $global:GhidraDir "Ghidra.vbs"
        if (Test-Path $vbs) { Start-Process "wscript.exe" "`"$vbs`"" -WorkingDirectory $global:GhidraDir; Write-TuiInfo "已啟動 Ghidra 12.2！" } else { Write-TuiErr "尚未生成 Ghidra.vbs！" }
    } },
    @{ Key = "5"; Label = "變更 / 重新指定 Ghidra 目錄 (記憶於 HKCU)"; Color = "Yellow"; Action = {
        $custom = Read-TuiInput -Prompt "請輸入新的 Ghidra 目錄 (例如 C:\MyAPP\Sec\Ghidra)" -TrimQuotes
        if ($custom) {
            $global:GhidraDir = $custom
            Set-SavedAppPath -AppName "Ghidra" -Path $global:GhidraDir | Out-Null
            Write-TuiInfo "已切換並記憶目錄至：$global:GhidraDir"
        }
    } }
)
