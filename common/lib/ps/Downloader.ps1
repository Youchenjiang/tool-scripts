# ==============================================================================
# Common Micro-Library: Downloader
# Provides resilient multi-engine downloads (aria2c / curl / WebRequest),
# SHA-256 verification, and fast archive extraction (tar.exe / Expand-Archive).
# ==============================================================================

function Get-DownloadEngine {
    <#
    .SYNOPSIS
        Detects the fastest available download engine (aria2c > curl > WebRequest).
    #>
    [CmdletBinding()]
    param(
        [string[]]$SearchPaths = @()
    )

    foreach ($dir in $SearchPaths) {
        if (-not $dir) { continue }
        $candidate = Join-Path $dir "aria2c.exe"
        if (Test-Path $candidate) {
            return @{ Type = "aria2c"; Path = $candidate }
        }
    }

    $cmdAria2 = Get-Command "aria2c" -ErrorAction SilentlyContinue
    if ($cmdAria2) {
        return @{ Type = "aria2c"; Path = $cmdAria2.Source }
    }

    $fallbackAria2 = "C:\MyAPP\Sec\BurpSuitePro\aria2c.exe"
    if (Test-Path $fallbackAria2) {
        return @{ Type = "aria2c"; Path = $fallbackAria2 }
    }

    $cmdCurl = Get-Command "curl.exe" -ErrorAction SilentlyContinue
    if ($cmdCurl) {
        return @{ Type = "curl"; Path = $cmdCurl.Source }
    }

    return @{ Type = "webrequest"; Path = $null }
}

function Install-Aria2c {
    <#
    .SYNOPSIS
        Downloads and extracts official aria2c.exe (64-bit) into TargetDir.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$TargetDir
    )

    if (-not (Test-Path $TargetDir)) {
        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    }

    $zipUrl = "https://github.com/aria2/aria2/releases/download/release-1.37.0/aria2-1.37.0-win-64bit-build1.zip"
    $zipFile = Join-Path $TargetDir "aria2-temp.zip"
    $tempDir = Join-Path $TargetDir "aria2-temp-extract"

    Write-Host "  -> 正在從 GitHub 官方下載 aria2c (約 2.4MB)..." -ForegroundColor Cyan
    try {
        $ok = Invoke-ResilientDownload -Url $zipUrl -OutFile $zipFile -ForceStandard
        if (-not $ok) { return $null }

        if (Test-Path $tempDir) { Remove-Item $tempDir -Recurse -Force }
        Expand-ArchiveFast -ArchivePath $zipFile -DestinationPath $tempDir

        $foundExe = Get-ChildItem -Path $tempDir -Filter "aria2c.exe" -Recurse | Select-Object -First 1
        if ($foundExe) {
            $dest = Join-Path $TargetDir "aria2c.exe"
            Move-Item -Path $foundExe.FullName -Destination $dest -Force
            Write-Host "  [+] aria2c.exe 配置完成 (已啟用 16 連線極速模式)" -ForegroundColor Green
            return $dest
        }
        Write-Host "  [!] 解壓縮未找到 aria2c.exe。" -ForegroundColor Red
        return $null
    } catch {
        Write-Host "  [!] 下載 aria2c 發生錯誤：$($_.Exception.Message)" -ForegroundColor Red
        return $null
    } finally {
        if (Test-Path $tempDir) { Remove-Item $tempDir -Recurse -Force -ErrorAction SilentlyContinue }
        if (Test-Path $zipFile) { Remove-Item $zipFile -Force -ErrorAction SilentlyContinue }
    }
}

function Invoke-ResilientDownload {
    <#
    .SYNOPSIS
        Downloads a file with resume support, size sanity check, and optional SHA-256 verification.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Url,

        [Parameter(Mandatory = $true)]
        [string]$OutFile,

        [long]$MinBytes = 0,
        [string]$ExpectedSha256 = "",
        [string[]]$EngineSearchPaths = @(),
        [switch]$ForceStandard
    )

    $outDir = Split-Path -Parent $OutFile
    $outName = Split-Path -Leaf $OutFile
    if ($outDir -and -not (Test-Path $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }

    $engine = Get-DownloadEngine -SearchPaths $EngineSearchPaths
    if ($ForceStandard -and $engine.Type -eq "aria2c") {
        $cmdCurl = Get-Command "curl.exe" -ErrorAction SilentlyContinue
        $engine = if ($cmdCurl) { @{ Type = "curl"; Path = $cmdCurl.Source } } else { @{ Type = "webrequest"; Path = $null } }
    }

    if ($engine.Type -eq "aria2c") {
        Write-Host "  [Speed] 使用 aria2c 多線程斷點續傳 (16 connections)..." -ForegroundColor DarkCyan
        & $engine.Path -c -x 16 -s 16 -k 1M --allow-overwrite=true -d $outDir -o $outName $Url
    } elseif ($engine.Type -eq "curl") {
        Write-Host "  [Standard] 使用 Windows 內建 curl.exe (斷點續傳)..." -ForegroundColor DarkYellow
        & $engine.Path -# -L -C - -A "Mozilla/5.0 (Windows NT 10.0; Win64; x64)" -o $OutFile $Url
    } else {
        Write-Host "  [Fallback] 使用 PowerShell WebRequest 下載..." -ForegroundColor Gray
        $ProgressPreference = 'Continue'
        Invoke-WebRequest -Uri $Url -OutFile $OutFile
    }

    if (-not (Test-Path $OutFile)) {
        Write-Host "  [!] 下載失敗：未產生目標檔案 $OutFile" -ForegroundColor Red
        return $false
    }

    $fileSize = (Get-Item $OutFile).Length
    if ($MinBytes -gt 0 -and $fileSize -lt $MinBytes) {
        Write-Host "  [!] 錯誤：下載檔案大小異常 ($([math]::Round($fileSize/1MB, 2)) MB < $([math]::Round($MinBytes/1MB, 2)) MB)" -ForegroundColor Red
        return $false
    }

    if ($ExpectedSha256) {
        $actualHash = (Get-FileHash -Path $OutFile -Algorithm SHA256).Hash.ToLower()
        if ($actualHash -ne $ExpectedSha256.ToLower()) {
            Write-Host "  [!] SHA-256 校驗失敗！預期：$ExpectedSha256，實際：$actualHash" -ForegroundColor Red
            return $false
        }
    }

    return $true
}

function Expand-ArchiveFast {
    <#
    .SYNOPSIS
        Extracts .zip/.tar archives using native tar.exe when available, falling back to Expand-Archive.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ArchivePath,

        [Parameter(Mandatory = $true)]
        [string]$DestinationPath
    )

    if (-not (Test-Path $DestinationPath)) {
        New-Item -ItemType Directory -Path $DestinationPath -Force | Out-Null
    }

    $tarCmd = Get-Command "tar.exe" -ErrorAction SilentlyContinue
    if ($tarCmd) {
        & $tarCmd.Source -xf $ArchivePath -C $DestinationPath
        if ($LASTEXITCODE -eq 0) {
            return $true
        }
    }

    Expand-Archive -Path $ArchivePath -DestinationPath $DestinationPath -Force
    return $true
}
