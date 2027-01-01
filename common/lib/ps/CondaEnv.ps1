# ==============================================================================
# Common Micro-Library: CondaEnv
# Provides Miniforge/Conda discovery, project-local .conda prefix isolation,
# and isolated pip package provisioning.
# ==============================================================================

function Find-CondaExe {
    <#
    .SYNOPSIS
        Locates conda.bat or conda.exe across Miniforge/Miniconda standard paths and PATH.
    #>
    [CmdletBinding()]
    param()

    $commonPaths = @(
        "C:\MyAPP\Dev\Env\Miniforge3\condabin\conda.bat",
        "C:\MyAPP\Dev\Env\Miniforge3\Scripts\conda.exe",
        "$env:USERPROFILE\miniforge3\condabin\conda.bat",
        "$env:USERPROFILE\miniconda3\condabin\conda.bat",
        "$env:LOCALAPPDATA\miniforge3\condabin\conda.bat",
        "$env:ProgramData\miniforge3\condabin\conda.bat",
        "$env:USERPROFILE\anaconda3\condabin\conda.bat"
    )

    foreach ($p in $commonPaths) {
        if ($p -and (Test-Path $p)) {
            return $p
        }
    }

    foreach ($cmdName in @("conda.bat", "conda.exe", "conda")) {
        $found = Get-Command $cmdName -ErrorAction SilentlyContinue
        if ($found) {
            return $found.Source
        }
    }

    return $null
}

function New-ProjectCondaEnv {
    <#
    .SYNOPSIS
        Ensures an isolated .conda prefix environment exists at PrefixPath with the pinned PythonVersion.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PrefixPath,

        [string]$PythonVersion = "3.11"
    )

    $pythonExe = Join-Path $PrefixPath "python.exe"
    if (Test-Path $pythonExe) {
        Write-Host "  [+] 本地隔離環境已就緒：$PrefixPath" -ForegroundColor Green
        return $pythonExe
    }

    $condaExe = Find-CondaExe
    if (-not $condaExe) {
        Write-Host "  [!] 錯誤：未在系統中找到 Conda/Miniforge，無法建立 Python $PythonVersion 環境。" -ForegroundColor Red
        return $null
    }

    $parentDir = Split-Path -Parent $PrefixPath
    if ($parentDir -and -not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    Write-Host "  -> 正在建立隔離 .conda 環境：$PrefixPath (Python $PythonVersion)..." -ForegroundColor Cyan
    & $condaExe create -p $PrefixPath "python=$PythonVersion" -y | Out-Host

    if (Test-Path $pythonExe) {
        Write-Host "  [+] 成功建立 .conda (Python $PythonVersion)！" -ForegroundColor Green
        return $pythonExe
    }

    Write-Host "  [!] 建立 .conda 環境失敗。" -ForegroundColor Red
    return $null
}

function Install-CondaPipPackages {
    <#
    .SYNOPSIS
        Installs pip packages into an isolated .conda environment.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PrefixPath,

        [Parameter(Mandatory = $true)]
        [string[]]$Packages,

        [switch]$Quiet
    )

    $pythonExe = Join-Path $PrefixPath "python.exe"
    if (-not (Test-Path $pythonExe)) {
        Write-Host "  [!] 錯誤：找不到 $pythonExe，請先建立 .conda 環境。" -ForegroundColor Red
        return $false
    }

    $pipArgs = @("-m", "pip", "install")
    if ($Quiet) { $pipArgs += "-q" }
    $pipArgs += $Packages

    & $pythonExe @pipArgs
    return ($LASTEXITCODE -eq 0)
}
