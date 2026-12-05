# ==============================================================================
# @tool-id: burp
# @version: 2.1.0
# @use: Downloader, JavaEnv, PathScanner, Shortcut, Tui
# Burp Suite Pro - 一鍵自動化安裝、配置與維護腳本
# ==============================================================================
[CmdletBinding()]
param (
    [Parameter(Position = 0)]
    [string]$InstallPath,

    [Parameter(Position = 1)]
    [string]$LoaderUrl
)

$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ScriptSourceDir = if ($PSScriptRoot) { $PSScriptRoot } elseif ($env:TS_POLYGLOT_DIR) { $env:TS_POLYGLOT_DIR.TrimEnd('\') } else { (Get-Location).Path }

#region CommonLibLoader
$__repoRoot = Split-Path -Parent (Split-Path -Parent $ScriptSourceDir)
foreach ($__mod in @("Downloader", "JavaEnv", "PathScanner", "Shortcut", "Tui")) {
    $__modPath = Join-Path $__repoRoot "common\lib\ps\$__mod.ps1"
    if (Test-Path $__modPath) { . $__modPath }
}
#endregion CommonLibLoader

$global:InstallDir = if (-not [string]::IsNullOrWhiteSpace($InstallPath)) {
    $InstallPath.Trim('"')
} elseif (Get-ChildItem -Path $ScriptSourceDir -Filter "burpsuite_pro*.jar" -File -ErrorAction SilentlyContinue | Select-Object -First 1) {
    $ScriptSourceDir
} else {
    $detected = Find-InstalledAppPath -MarkerFile "Burp.bat" -AppName "BurpSuitePro" -DirNamePatterns @("*Burp*")
    if ($detected) { $detected } else { "C:\MyAPP\Sec\BurpSuitePro" }
}
Set-SavedAppPath -AppName "BurpSuitePro" -Path $global:InstallDir | Out-Null

function Set-TargetDirectory {
    param ([string]$NewPath)
    if ([string]::IsNullOrWhiteSpace($NewPath)) {
        $inputPath = Read-TuiInput -Prompt "請輸入目標安裝目錄路徑" -Default $global:InstallDir -TrimQuotes
        if ([string]::IsNullOrWhiteSpace($inputPath) -or $inputPath -eq $global:InstallDir) { return }
        $NewPath = $inputPath
    }

    if (-not (Test-Path $NewPath)) {
        Write-TuiStep "目標目錄不存在，正在建立: $NewPath"
        New-Item -ItemType Directory -Path $NewPath -Force | Out-Null
    }

    $global:InstallDir = (Resolve-Path $NewPath).Path
    Set-SavedAppPath -AppName "BurpSuitePro" -Path $global:InstallDir | Out-Null
    Write-TuiInfo "目前目標安裝目錄已設定並記憶為: $global:InstallDir"

    if ($global:InstallDir -ne $ScriptSourceDir) {
        foreach ($f in @("installer.ico", "aria2c.exe", "install.bat", "How.txt")) {
            $src = Join-Path $ScriptSourceDir $f
            $dst = Join-Path $global:InstallDir $f
            if ((Test-Path $src) -and (-not (Test-Path $dst))) {
                Copy-Item $src $dst -Force
            }
        }
    }
}

function Get-BurpJarFile {
    $jars = Get-ChildItem -Path $global:InstallDir -Filter "burpsuite_pro*.jar" -File -ErrorAction SilentlyContinue
    if ($jars -and $jars.Count -gt 0) { return $jars[0].Name }
    return $null
}

function Download-BurpJar {
    param ([string]$TargetName = "burpsuite_pro_v2025.jar")
    Write-TuiStep "正在從 PortSwigger 官網下載最新 Burp Suite Pro (約 650MB)..."
    $url = "https://portswigger.net/burp/releases/download?product=pro&type=Jar"
    $outFile = Join-Path $global:InstallDir $TargetName
    $ok = Invoke-ResilientDownload -Url $url -OutFile $outFile -MinBytes (300 * 1024 * 1024) -EngineSearchPaths @($global:InstallDir, $ScriptSourceDir)
    if ($ok) {
        Write-TuiInfo "Burp Suite Pro 主程式下載完成！"
        return $true
    }
    Write-TuiErr "下載失敗，請檢查網路狀態。"
    return $false
}

function Create-StartupScripts {
    param (
        [string]$JavaExePath,
        [string]$BurpJarName,
        [string]$MaxMem = "4096m"
    )

    Write-TuiStep "正在生成可攜式啟動腳本 (純 GUI 無黑框模式)..."
    $vmOptions = "--enable-native-access=ALL-UNNAMED --add-opens=java.desktop/javax.swing=ALL-UNNAMED --add-opens=java.base/java.lang=ALL-UNNAMED --add-opens=java.base/jdk.internal.org.objectweb.asm=ALL-UNNAMED --add-opens=java.base/jdk.internal.org.objectweb.asm.tree=ALL-UNNAMED --add-opens=java.base/jdk.internal.org.objectweb.asm.Opcodes=ALL-UNNAMED"
    $javawExePath = $JavaExePath -replace "(?i)java\.exe$", "javaw.exe"

    $batPath = Join-Path $global:InstallDir "Burp.bat"
    $batContent = @"
@echo off
setlocal enabledelayedexpansion
cd /d "%~dp0"

if exist "%~dp0jdk-21\bin\javaw.exe" (
    set "JAVA_EXE=%~dp0jdk-21\bin\javaw.exe"
) else (
    set "JAVA_EXE=$javawExePath"
)

set "BURP_JAR="
for %%f in ("%~dp0burpsuite_pro*.jar") do (
    set "BURP_JAR=%%f"
)
if not defined BURP_JAR set "BURP_JAR=%~dp0$BurpJarName"

set "JAVA_MEM=-Xms1024m -Xmx$MaxMem -XX:+UseG1GC"
set "VM_OPTIONS=$vmOptions"

start "" "!JAVA_EXE!" !JAVA_MEM! !VM_OPTIONS! -javaagent:"%~dp0loader.jar" -noverify -jar "!BURP_JAR!"
"@
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($batPath, $batContent, $utf8NoBom)

    $vbsPath = Join-Path $global:InstallDir "Burp-Suite-Pro.vbs"
    New-SilentVbsLauncher -VbsPath $vbsPath -TargetRelativeOrFullCommand "Burp.bat" | Out-Null
    Write-TuiInfo "成功生成 Burp.bat 與 Burp-Suite-Pro.vbs 於 $global:InstallDir"
}

function Ensure-LoaderJar {
    param ([string]$CustomUrl)
    $loaderPath = Join-Path $global:InstallDir "loader.jar"
    if (Test-Path $loaderPath) { return $true }

    $srcLoader = Join-Path $ScriptSourceDir "loader.jar"
    if (Test-Path $srcLoader) {
        Copy-Item $srcLoader $loaderPath -Force
        Write-TuiInfo "已自來源目錄同步 loader.jar 至目標目錄。"
        return $true
    }

    if (-not [string]::IsNullOrWhiteSpace($CustomUrl)) {
        Write-TuiStep "正在從自訂網址下載 loader.jar..."
        if (Invoke-ResilientDownload -Url $CustomUrl -OutFile $loaderPath -MinBytes (10 * 1024) -EngineSearchPaths @($global:InstallDir, $ScriptSourceDir)) {
            return $true
        }
    }

    Write-TuiWarn "目標目錄未找到 loader.jar：[1] 輸入自訂下載連結  [0] 略過"
    $c = Read-TuiInput -Prompt "請輸入選項" -Default "1"
    if ($c -eq "1") {
        $url = Read-TuiInput -Prompt "請貼上 loader.jar 下載網址 (URL)" -TrimQuotes
        if (-not [string]::IsNullOrWhiteSpace($url)) {
            if (Invoke-ResilientDownload -Url $url -OutFile $loaderPath -MinBytes (10 * 1024) -EngineSearchPaths @($global:InstallDir, $ScriptSourceDir)) {
                Write-TuiInfo "loader.jar 下載成功！"
                return $true
            }
            Write-TuiErr "下載失敗，請檢查網址有效性。"
        }
    }
    return (Test-Path $loaderPath)
}

function Clean-TempFiles {
    Write-TuiStep "正在搜尋並清理暫存檔..."
    $count = 0
    foreach ($pat in @("*.aria2", "jdk-*.exe", "jdk-*.zip", "*.tmp")) {
        Get-ChildItem -Path $global:InstallDir -Filter $pat -File -ErrorAction SilentlyContinue | ForEach-Object {
            Remove-Item $_.FullName -Force -ErrorAction SilentlyContinue
            $count++
        }
    }
    if ($count -eq 0) { Write-TuiInfo "無任何暫存檔案需清理。" } else { Write-TuiInfo "清理完成，共刪除 $count 個檔案！" }
}

function Register-BurpShortcuts {
    $vbsPath = Join-Path $global:InstallDir "Burp-Suite-Pro.vbs"
    $icoPath = Join-Path $global:InstallDir "installer.ico"
    if (-not (Test-Path $icoPath)) { $icoPath = Join-Path $ScriptSourceDir "installer.ico" }
    New-DualShortcuts -ShortcutName "Burp Suite Pro" -TargetPath "wscript.exe" -Arguments "`"$vbsPath`"" -WorkingDirectory $global:InstallDir -IconPath $icoPath -Description "Burp Suite Professional (Portable Launcher)" | Out-Null
}

function Run-FullSetup {
    Write-Host "`n【目標目錄確認】: $global:InstallDir" -ForegroundColor Cyan
    if (Read-TuiConfirm -Prompt "是否需要變更目標安裝目錄？" -Default $false) { Set-TargetDirectory }

    $jdk = Find-JavaJdk -MajorVersion 21 -ExtraSearchDirs @($global:InstallDir, $ScriptSourceDir)
    if (-not $jdk) {
        $jdk = Install-AdoptiumJdk -MajorVersion 21 -TargetBaseDir $global:InstallDir
    }
    if (-not $jdk) {
        Write-TuiErr "缺少 JDK 21，無法繼續配置。"
        return
    }

    $jarName = Get-BurpJarFile
    if (-not $jarName) {
        if (-not (Download-BurpJar)) { return }
        $jarName = Get-BurpJarFile
    } else {
        Write-TuiInfo "偵測到現有 Burp 主程式：$jarName"
    }

    Ensure-LoaderJar -CustomUrl $LoaderUrl | Out-Null
    Create-StartupScripts -JavaExePath $jdk.JavaExe -BurpJarName $jarName
    Register-BurpShortcuts
    Write-TuiInfo "Burp Suite Pro 一鍵自動化配置完成！"
}

function Invoke-BurpRepairMenu {
    Invoke-TuiMenuLoop -Title "Burp Suite Pro 單獨補裝與修復" -SectionTitle "組件狀態" -ExitLabel "返回主選單" -PausePrompt "按 Enter 返回選單" -GetStatusItems {
        $jdk = Find-JavaJdk -MajorVersion 21 -ExtraSearchDirs @($global:InstallDir, $ScriptSourceDir)
        $jar = Get-BurpJarFile
        $hasLoader = Test-Path (Join-Path $global:InstallDir "loader.jar")
        $engine = Get-DownloadEngine -SearchPaths @($global:InstallDir, $ScriptSourceDir)
        $sc = Test-DualShortcuts -ShortcutName "Burp Suite Pro"

        @(
            @{ Label = "JDK 21";     Value = $(if ($jdk) { "[已就緒]" } else { "[未安裝]" }); Color = $(if ($jdk) { "Green" } else { "Red" }) },
            @{ Label = "Burp JAR";   Value = $(if ($jar) { "[已就緒] $jar" } else { "[未下載]" }); Color = $(if ($jar) { "Green" } else { "Yellow" }) },
            @{ Label = "loader.jar"; Value = $(if ($hasLoader) { "[已就緒]" } else { "[未配置]" }); Color = $(if ($hasLoader) { "Green" } else { "Yellow" }) },
            @{ Label = "下載核心";   Value = $(if ($engine.Type -eq "aria2c") { "[極速] aria2c" } else { "[標準] $($engine.Type)" }); Color = $(if ($engine.Type -eq "aria2c") { "Green" } else { "Yellow" }) },
            @{ Label = "系統捷徑";   Value = $(if ($sc.Desktop -or $sc.StartMenu) { "[已就緒]" } else { "[未建立]" }); Color = $(if ($sc.Desktop -or $sc.StartMenu) { "Green" } else { "Yellow" }) }
        )
    } -Options @(
        @{ Key = "1"; Label = "下載 / 更新 Burp Suite Pro 主程式"; Color = "White"; Action = { Download-BurpJar } },
        @{ Key = "2"; Label = "檢查 / 下載 loader.jar"; Color = "White"; Action = { Ensure-LoaderJar -CustomUrl $LoaderUrl } },
        @{ Key = "3"; Label = "重新生成啟動腳本 (Burp.bat / VBS)"; Color = "White"; Action = {
            $jdk = Find-JavaJdk -MajorVersion 21 -ExtraSearchDirs @($global:InstallDir, $ScriptSourceDir)
            $jar = Get-BurpJarFile
            if ($jdk -and $jar) { Create-StartupScripts -JavaExePath $jdk.JavaExe -BurpJarName $jar } else { Write-TuiErr "缺少 JDK 21 或 Burp JAR！" }
        } },
        @{ Key = "4"; Label = "重新建立桌面與開始功能表捷徑"; Color = "White"; Action = { Register-BurpShortcuts } },
        @{ Key = "5"; Label = "下載 / 啟用 aria2c.exe (16 連線極速加速器)"; Color = "Cyan"; Action = { Install-Aria2c -TargetDir $global:InstallDir } }
    )
}

function Invoke-BurpSettingsMenu {
    Invoke-TuiMenuLoop -Title "Burp Suite Pro 目錄與清理" -SectionTitle "目錄設定" -ExitLabel "返回主選單" -PausePrompt "按 Enter 返回選單" -GetStatusItems {
        @(
            @{ Label = "目標目錄"; Value = $global:InstallDir; Color = "Cyan" }
        )
    } -Options @(
        @{ Key = "1"; Label = "變更目標安裝目錄"; Color = "White"; Action = { Set-TargetDirectory } },
        @{ Key = "2"; Label = "清理暫存檔案 (*.aria2 / *.zip / *.tmp)"; Color = "Gray"; Action = { Clean-TempFiles } }
    )
}

Invoke-TuiMenuLoop -Title "Burp Suite Pro 一鍵自動化維護工具箱" -GetStatusItems {
    $jdk = Find-JavaJdk -MajorVersion 21 -ExtraSearchDirs @($global:InstallDir, $ScriptSourceDir)
    $jar = Get-BurpJarFile
    $hasLoader = Test-Path (Join-Path $global:InstallDir "loader.jar")
    $engine = Get-DownloadEngine -SearchPaths @($global:InstallDir, $ScriptSourceDir)
    $sc = Test-DualShortcuts -ShortcutName "Burp Suite Pro"

    @(
        @{ Label = "目標目錄";   Value = $global:InstallDir; Color = "Cyan" },
        @{ Label = "下載核心";   Value = $(if ($engine.Type -eq "aria2c") { "[極速] aria2c (16 連線)" } else { "[標準] $($engine.Type)" }); Color = $(if ($engine.Type -eq "aria2c") { "Green" } else { "Yellow" }) },
        @{ Label = "JDK 21";     Value = $(if ($jdk) { "[已就緒] $($jdk.Home)" } else { "[未安裝] 需安裝 JDK 21" }); Color = $(if ($jdk) { "Green" } else { "Red" }) },
        @{ Label = "Burp JAR";   Value = $(if ($jar) { "[已就緒] $jar" } else { "[未下載]" }); Color = $(if ($jar) { "Green" } else { "Yellow" }) },
        @{ Label = "loader.jar"; Value = $(if ($hasLoader) { "[已就緒]" } else { "[未配置]" }); Color = $(if ($hasLoader) { "Green" } else { "Yellow" }) },
        @{ Label = "系統捷徑";   Value = $(if ($sc.Desktop -or $sc.StartMenu) { "[已就緒]" } else { "[未建立]" }); Color = $(if ($sc.Desktop -or $sc.StartMenu) { "Green" } else { "Yellow" }) }
    )
} -Options @(
    @{ Key = "1"; Label = "直接啟動 Burp Suite Pro"; Color = "Green"; Action = {
        $vbs = Join-Path $global:InstallDir "Burp-Suite-Pro.vbs"
        if (Test-Path $vbs) { Start-Process "wscript.exe" "`"$vbs`"" -WorkingDirectory $global:InstallDir } else { Write-TuiErr "尚未生成啟動腳本！" }
    } },
    @{ Key = "2"; Label = "一鍵全自動完整配置 (JDK 21 + 下載 + 腳本 + 捷徑)"; Color = "Cyan"; Action = { Run-FullSetup } },
    @{ Key = "3"; Label = "單獨補裝與修復   (JAR / loader / 腳本 / 捷徑 / aria2c)"; Color = "White"; Action = { Invoke-BurpRepairMenu }; NoPause = $true },
    @{ Key = "4"; Label = "目錄設定與清理   (變更安裝目錄 / 清理暫存檔)"; Color = "Yellow"; Action = { Invoke-BurpSettingsMenu }; NoPause = $true }
)
