# ==============================================================================
# Common Micro-Library: JavaEnv
# @requires: Downloader
# Provides multi-version JDK detection (17/21/25), Adoptium portable setup,
# and dual-JDK isolation helpers.
# ==============================================================================

function Get-JavaMajorVersion {
    <#
    .SYNOPSIS
        Returns the major integer version of a given java.exe, or 0 if unreadable.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$JavaExe
    )

    if (-not (Test-Path $JavaExe)) { return 0 }
    try {
        $verOut = (& $JavaExe -version 2>&1) -join "`n"
        if ($verOut -match 'version\s+"(\d+)(?:\.(\d+))?') {
            $first = [int]$Matches[1]
            if ($first -eq 1 -and $Matches[2]) {
                return [int]$Matches[2]
            }
            return $first
        }
    } catch { }
    return 0
}

function Find-JavaJdk {
    <#
    .SYNOPSIS
        Finds a 64-bit JDK matching MajorVersion or MinMajorVersion without polluting global state.
    #>
    [CmdletBinding()]
    param(
        [int]$MajorVersion = 0,
        [int]$MinMajorVersion = 0,
        [string[]]$ExtraSearchDirs = @()
    )

    $candidateHomes = New-Object System.Collections.Generic.List[string]

    foreach ($dir in $ExtraSearchDirs) {
        if ($dir) {
            $candidateHomes.Add($dir)
            if ($MajorVersion -gt 0) {
                $candidateHomes.Add((Join-Path $dir "jdk-$MajorVersion"))
            }
        }
    }

    if ($MajorVersion -gt 0) {
        $candidateHomes.Add("C:\MyAPP\Dev\Env\jdk-$MajorVersion")
        $candidateHomes.Add("C:\Program Files\Java\jdk-$MajorVersion")
    }

    $standardRoots = @(
        "C:\MyAPP\Dev\Env",
        "C:\Program Files\Java",
        "C:\Program Files\Eclipse Adoptium",
        "C:\Java",
        "D:\Java"
    )

    foreach ($root in $standardRoots) {
        if (Test-Path $root) {
            Get-ChildItem -Path $root -Directory -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -match 'jdk|temurin|zulu|corretto'
            } | Sort-Object Name -Descending | ForEach-Object {
                $candidateHomes.Add($_.FullName)
            }
        }
    }

    foreach ($reg in @("HKLM:\SOFTWARE\JavaSoft\JDK\*", "HKLM:\SOFTWARE\JavaSoft\Java Development Kit\*")) {
        Get-ItemProperty -Path $reg -ErrorAction SilentlyContinue | ForEach-Object {
            if ($_.JavaHome) { $candidateHomes.Add($_.JavaHome) }
        }
    }

    if ($env:JAVA_HOME) {
        $candidateHomes.Add($env:JAVA_HOME)
    }

    $seen = @{}
    foreach ($jdkHome in $candidateHomes) {
        if (-not $jdkHome) { continue }
        $norm = $jdkHome.TrimEnd('\')
        if ($seen.ContainsKey($norm)) { continue }
        $seen[$norm] = $true

        $javaExe = Join-Path $norm "bin\java.exe"
        if (-not (Test-Path $javaExe)) { continue }

        $ver = Get-JavaMajorVersion -JavaExe $javaExe
        if ($ver -le 0) { continue }

        $matched = $true
        if ($MajorVersion -gt 0 -and $ver -ne $MajorVersion) { $matched = $false }
        if ($MinMajorVersion -gt 0 -and $ver -lt $MinMajorVersion) { $matched = $false }

        if ($matched) {
            return @{
                Home     = $norm
                JavaExe  = $javaExe
                JavawExe = (Join-Path $norm "bin\javaw.exe")
                Version  = $ver
            }
        }
    }

    return $null
}

function Install-AdoptiumJdk {
    <#
    .SYNOPSIS
        Downloads and deploys a portable Eclipse Temurin OpenJDK to TargetBaseDir\jdk-<MajorVersion>.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [int]$MajorVersion,

        [string]$TargetBaseDir = "C:\MyAPP\Dev\Env",
        [switch]$SetUserJavaHome
    )

    if (-not (Test-Path $TargetBaseDir)) {
        New-Item -ItemType Directory -Path $TargetBaseDir -Force | Out-Null
    }

    $zipPath = Join-Path $TargetBaseDir "temurin-jdk-$MajorVersion.zip"
    $tempExtract = Join-Path $TargetBaseDir "temurin-extract-$MajorVersion"
    $finalHome = Join-Path $TargetBaseDir "jdk-$MajorVersion"
    $apiUrl = "https://api.adoptium.net/v3/binary/latest/$MajorVersion/ga/windows/x64/jdk/hotspot/normal/eclipse"

    Write-Host "  -> 正在從 Adoptium 官方下載 Eclipse Temurin JDK $MajorVersion 綠色版..." -ForegroundColor Cyan
    $ok = Invoke-ResilientDownload -Url $apiUrl -OutFile $zipPath -MinBytes (100 * 1024 * 1024)
    if (-not $ok) {
        Write-Host "  [!] JDK $MajorVersion 下載失敗。" -ForegroundColor Red
        return $null
    }

    try {
        if (Test-Path $tempExtract) { Remove-Item $tempExtract -Recurse -Force }
        Expand-ArchiveFast -ArchivePath $zipPath -DestinationPath $tempExtract | Out-Null

        $javaExe = Get-ChildItem -Path $tempExtract -Filter "java.exe" -Recurse | Select-Object -First 1
        if (-not $javaExe) {
            Write-Host "  [!] 解壓後未找到 java.exe。" -ForegroundColor Red
            return $null
        }

        $extractedRoot = Split-Path -Parent (Split-Path -Parent $javaExe.FullName)
        if (Test-Path $finalHome) { Remove-Item $finalHome -Recurse -Force }
        Move-Item -Path $extractedRoot -Destination $finalHome -Force

        if ($SetUserJavaHome) {
            [Environment]::SetEnvironmentVariable('JAVA_HOME', $finalHome, 'User')
            $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
            $binDir = Join-Path $finalHome "bin"
            if ($userPath -notlike "*$binDir*") {
                [Environment]::SetEnvironmentVariable('Path', "$binDir;$userPath", 'User')
            }
        }

        Write-Host "  [+] JDK $MajorVersion 綠色版部署完成：$finalHome" -ForegroundColor Green
        return @{
            Home     = $finalHome
            JavaExe  = (Join-Path $finalHome "bin\java.exe")
            JavawExe = (Join-Path $finalHome "bin\javaw.exe")
            Version  = $MajorVersion
        }
    } finally {
        if (Test-Path $tempExtract) { Remove-Item $tempExtract -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path $zipPath) { Remove-Item $zipPath -Force -ErrorAction SilentlyContinue }
    }
}
