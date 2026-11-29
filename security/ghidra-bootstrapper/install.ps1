# ==============================================================================
# @tool-id: ghidra-bootstrapper
# @version: 2.0.0
# @use: Downloader, JavaEnv, Shortcut, Tui
# Ghidra SRE 12.2 + JDK 25 LTS Automated Installer & Zero-Console Bootstrapper
# ==============================================================================
[CmdletBinding()]
param(
    [string]$InstallDir = "C:\MyAPP\Sec\Ghidra"
)

$ErrorActionPreference = "Stop"
$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } elseif ($env:TS_POLYGLOT_DIR) { $env:TS_POLYGLOT_DIR.TrimEnd('\') } else { (Get-Location).Path }

#region CommonLibLoader
$__repoRoot = Split-Path -Parent (Split-Path -Parent $ScriptDir)
foreach ($__mod in @("Downloader", "JavaEnv", "Shortcut", "Tui")) {
    $__modPath = Join-Path $__repoRoot "common\lib\ps\$__mod.ps1"
    if (Test-Path $__modPath) { . $__modPath }
}
#endregion CommonLibLoader

function Install-GhidraDistribution {
    param([string]$TargetDir)

    if (Test-Path "$TargetDir\ghidraRun.bat") {
        Write-TuiInfo "Ghidra already exists at: $TargetDir"
        return
    }

    Write-TuiStep "Downloading Ghidra 12.2 (Official Release for JDK 25)..."
    $parentDir = Split-Path $TargetDir
    if (-not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    $url = "https://github.com/NationalSecurityAgency/ghidra/releases/download/Ghidra_12.2_build/ghidra_12.2_PUBLIC_20261016.zip"
    $zipPath = Join-Path $parentDir "ghidra_download.zip"

    $ok = Invoke-ResilientDownload -Url $url -OutFile $zipPath -MinBytes (200 * 1024 * 1024)
    if (-not $ok) { throw "Failed to download Ghidra 12.2." }

    Write-TuiStep "Extracting archive to target directory..."
    Expand-ArchiveFast -ArchivePath $zipPath -DestinationPath $parentDir | Out-Null
    Remove-Item $zipPath -Force -ErrorAction SilentlyContinue

    $extractedFolder = Join-Path $parentDir "ghidra_12.2_PUBLIC"
    if ((Test-Path $extractedFolder) -and ($extractedFolder -ne $TargetDir)) {
        if (Test-Path $TargetDir) { Remove-Item $TargetDir -Recurse -Force }
        Rename-Item $extractedFolder (Split-Path $TargetDir -Leaf)
    }

    Write-TuiInfo "Extracted and configured target directory: $TargetDir"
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

Write-TuiBanner -Title "Ghidra SRE 12.2 + JDK 25 Bootstrapper"

$jdk = Find-JavaJdk -MinMajorVersion 25
if (-not $jdk) {
    $jdk = Install-AdoptiumJdk -MajorVersion 25 -TargetBaseDir "C:\MyAPP\Dev\Env" -SetUserJavaHome
}
if (-not $jdk) {
    Write-TuiErr "Unable to provision JDK 25+."
    exit 1
}

Write-TuiInfo "Using JDK $($jdk.Version) at: $($jdk.Home)"
Install-GhidraDistribution -TargetDir $InstallDir
Configure-GhidraLaunchers -TargetDir $InstallDir -JdkPath $jdk.Home

$targetVbs = Join-Path $InstallDir "Ghidra.vbs"
$iconPath = Join-Path $InstallDir "support\ghidra.ico"
New-DualShortcuts -ShortcutName "Ghidra" -TargetPath "wscript.exe" -Arguments "`"$targetVbs`"" -WorkingDirectory $InstallDir -IconPath $iconPath -Description "Ghidra Software Reverse Engineering Framework" | Out-Null

Write-TuiInfo "Ghidra 12.2 setup completed successfully!"
