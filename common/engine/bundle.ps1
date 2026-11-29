# ==============================================================================
# Common Engine: Single-File Polyglot Bundler (bundle.ps1)
# Reads # @use pragmas from tool scripts, resolves transitive # @requires
# from common/lib/ps/, and emits:
#   1. Standalone <tool>.ps1 (for irm | iex or PowerShell execution)
#   2. Standalone Polyglot <tool>.bat (double-clickable single file, no zip)
# ==============================================================================
[CmdletBinding()]
param(
    [string]$Tool = "",
    [string]$OutputDir = "",
    [switch]$All
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$LibDir = Join-Path $RepoRoot "common\lib\ps"
if (-not $OutputDir) {
    $OutputDir = Join-Path $RepoRoot "dist"
}

$ToolAliases = @{
    "burp"   = "security\burpsuite-pro-installer\install.ps1"
    "burpsuite-pro-installer" = "security\burpsuite-pro-installer\install.ps1"
    "ida"    = "security\ida-pro-bootstrapper\install.ps1"
    "ida-pro-bootstrapper" = "security\ida-pro-bootstrapper\install.ps1"
    "ghidra" = "security\ghidra-bootstrapper\install.ps1"
    "ghidra-bootstrapper" = "security\ghidra-bootstrapper\install.ps1"
}

function Get-ModuleDependencies {
    param([string[]]$InitialModules)

    $resolved = New-Object System.Collections.Generic.List[string]
    $visiting = @{}
    $visited = @{}

    function Visit-Module {
        param([string]$ModName)
        $clean = $ModName.Trim()
        if (-not $clean -or $visited.ContainsKey($clean)) { return }
        if ($visiting.ContainsKey($clean)) {
            throw "Circular dependency detected involving module: $clean"
        }

        $modFile = Join-Path $LibDir "$clean.ps1"
        if (-not (Test-Path $modFile)) {
            throw "Module not found in common/lib/ps: $clean ($modFile)"
        }

        $visiting[$clean] = $true
        $content = [System.IO.File]::ReadAllText($modFile, [System.Text.Encoding]::UTF8)
        if ($content -match '(?m)^#\s*@requires:\s*(.+)$') {
            $reqs = $Matches[1] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
            foreach ($r in $reqs) {
                Visit-Module -ModName $r
            }
        }
        $visiting.Remove($clean)
        $visited[$clean] = $true
        $resolved.Add($clean)
    }

    foreach ($m in $InitialModules) {
        Visit-Module -ModName $m
    }

    return $resolved
}

function Invoke-BundleTool {
    param(
        [string]$EntryScriptPath,
        [string]$DestDir
    )

    if (-not (Test-Path $EntryScriptPath)) {
        throw "Entry script not found: $EntryScriptPath"
    }

    $rawText = [System.IO.File]::ReadAllText($EntryScriptPath, [System.Text.Encoding]::UTF8)

    $toolId = Split-Path -Leaf (Split-Path -Parent $EntryScriptPath)
    if ($rawText -match '(?m)^#\s*@tool-id:\s*(.+)$') {
        $toolId = $Matches[1].Trim()
    }

    $usedModules = @()
    if ($rawText -match '(?m)^#\s*@use:\s*(.+)$') {
        $usedModules = $Matches[1] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    }

    $orderedModules = Get-ModuleDependencies -InitialModules $usedModules

    $inlinedBuilder = New-Object System.Text.StringBuilder
    $null = $inlinedBuilder.AppendLine("# --- BEGIN INLINED COMMON MICRO-LIBRARIES ($($orderedModules -join ', ')) ---")
    foreach ($mod in $orderedModules) {
        $modPath = Join-Path $LibDir "$mod.ps1"
        $modBody = [System.IO.File]::ReadAllText($modPath, [System.Text.Encoding]::UTF8)
        $null = $inlinedBuilder.AppendLine($modBody.TrimEnd())
        $null = $inlinedBuilder.AppendLine("")
    }
    $null = $inlinedBuilder.AppendLine("# --- END INLINED COMMON MICRO-LIBRARIES ---")

    $loaderPattern = '(?s)#region CommonLibLoader.*?#endregion CommonLibLoader'
    $inlinedText = $inlinedBuilder.ToString().TrimEnd()
    if ($rawText -match $loaderPattern) {
        $bundledPs1 = [regex]::Replace($rawText, $loaderPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $inlinedText })
    } else {
        $bundledPs1 = $inlinedText + "`r`n" + $rawText
    }

    # Validate bundled PowerShell syntax before emitting
    $parseErrors = $null
    [System.Management.Automation.Language.Parser]::ParseInput($bundledPs1, [ref]$null, [ref]$parseErrors) | Out-Null
    if ($parseErrors -and $parseErrors.Count -gt 0) {
        $errMsgs = ($parseErrors | ForEach-Object { "Line $($_.Extent.StartLineNumber): $($_.Message)" }) -join "`n"
        throw "Bundled script syntax error for ${toolId}:`n$errMsgs"
    }

    if (-not (Test-Path $DestDir)) {
        New-Item -ItemType Directory -Path $DestDir -Force | Out-Null
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)

    $outPs1Path = Join-Path $DestDir "$toolId.ps1"
    [System.IO.File]::WriteAllText($outPs1Path, $bundledPs1, $utf8NoBom)

    # Emit single-file Polyglot .bat (pure ASCII header + UTF-8 PowerShell payload)
    $polyglotHeader = @(
        '@echo off',
        'chcp 65001 >nul',
        'setlocal',
        'set "TS_POLYGLOT_DIR=%~dp0"',
        'powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw=[System.IO.File]::ReadAllText(''%~f0'',[System.Text.Encoding]::UTF8); $tag=''###__PS_''+''PAYLOAD__###''; $idx=$raw.IndexOf($tag); if($idx -lt 0){exit 1}; $code=$raw.Substring($idx+$tag.Length); $sb=[scriptblock]::Create($code); & $sb"',
        'set "ERR=%ERRORLEVEL%"',
        'if %ERR% NEQ 0 (',
        '    echo.',
        '    echo [!] Execution interrupted or error occurred. Press any key to exit...',
        '    pause >nul',
        ')',
        'exit /b %ERR%',
        '###__PS_PAYLOAD__###'
    ) -join "`r`n"

    $outBatPath = Join-Path $DestDir "$toolId.bat"
    [System.IO.File]::WriteAllText($outBatPath, ($polyglotHeader + "`r`n" + $bundledPs1), $utf8NoBom)

    Write-Host "[Bundled] $toolId -> $outPs1Path & $outBatPath (Modules: $($orderedModules -join ', '))" -ForegroundColor Green
}

if ($All) {
    $candidates = Get-ChildItem -Path $RepoRoot -Recurse -Filter "install.ps1" -File | Where-Object {
        $_.FullName -notlike "*\dist\*" -and $_.FullName -notlike "*\common\*"
    }
    foreach ($c in $candidates) {
        $text = [System.IO.File]::ReadAllText($c.FullName, [System.Text.Encoding]::UTF8)
        if ($text -match '(?m)^#\s*@use:') {
            Invoke-BundleTool -EntryScriptPath $c.FullName -DestDir $OutputDir
        }
    }
} elseif ($Tool) {
    $resolvedPath = if ($ToolAliases.ContainsKey($Tool.ToLower())) {
        Join-Path $RepoRoot $ToolAliases[$Tool.ToLower()]
    } elseif (Test-Path $Tool) {
        (Resolve-Path $Tool).Path
    } else {
        throw "Unknown tool or path: $Tool"
    }
    Invoke-BundleTool -EntryScriptPath $resolvedPath -DestDir $OutputDir
} else {
    Write-Host "Usage: bundle.ps1 -Tool <burp|ida|ghidra|path> [-OutputDir <dir>] | -All" -ForegroundColor Yellow
}
