<#
.SYNOPSIS
    Downloads the pinned apktool.jar into this folder when it is missing.

.DESCRIPTION
    apktool.jar (about 24 MB) is not stored in the repository. This script fetches
    the pinned release from the official Apktool GitHub releases and checks its
    SHA-256 before putting it in place. patch-apk.ps1 runs it on first use.

.PARAMETER Force
    Replace an existing apktool.jar with the pinned build.
#>
param(
    [switch]$Force
)

$Version = '2.10.0'
$Sha256 = 'c0350abbab5314248dfe2ee0c907def4edd14f6faef1f5d372d3d4abd28f0431'
$Url = "https://github.com/iBotPeaches/Apktool/releases/download/v$Version/apktool_$Version.jar"
$JarPath = Join-Path $PSScriptRoot 'apktool.jar'
$TempPath = "$JarPath.download"

function Test-PinnedHash {
    param([string]$Path)
    return ((Get-FileHash -Path $Path -Algorithm SHA256).Hash -eq $Sha256)
}

if ((Test-Path $JarPath) -and -not $Force) {
    if (Test-PinnedHash $JarPath) {
        Write-Host "apktool.jar $Version is already present."
    }
    else {
        Write-Warning "apktool.jar is present but is not the pinned $Version build. Keeping it; use -Force to replace it."
    }
    exit 0
}

try {
    # Windows PowerShell 5.1 does not enable TLS 1.2 by default, and its progress bar slows downloads.
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'

    Write-Host "Downloading apktool $Version (about 24 MB)..."
    Invoke-WebRequest -Uri $Url -OutFile $TempPath -UseBasicParsing -ErrorAction Stop

    if (-not (Test-PinnedHash $TempPath)) {
        throw "SHA-256 mismatch for the downloaded file; expected $Sha256."
    }

    Move-Item -Path $TempPath -Destination $JarPath -Force -ErrorAction Stop
    Write-Host "Saved apktool.jar $Version to $JarPath"
    exit 0
}
catch {
    if (Test-Path $TempPath) {
        Remove-Item -Path $TempPath -Force -ErrorAction SilentlyContinue
    }
    Write-Host "ERROR: could not fetch apktool.jar: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Download it yourself from $Url and save it as $JarPath"
    exit 1
}
