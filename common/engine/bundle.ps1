# ==============================================================================
# Common Engine: Single-File Polyglot Bundler (bundle.ps1)
# Reads # @use (PS1) or # @use-py (Python) pragmas, resolves dependencies from
# common/lib/, and emits standalone single-file scripts + polyglot .bat wrappers.
# ==============================================================================
[CmdletBinding()]
param(
    [string]$Tool = "",
    [string]$OutputDir = "",
    [switch]$All
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$PsLibDir = Join-Path $RepoRoot "common\lib\ps"
$PyLibDir = Join-Path $RepoRoot "common\lib\py"
$Categories = @("documents", "web", "teaching", "setup", "security", "dev", "automation")   # automation: unfinished tools only

if (-not $OutputDir) {
    $OutputDir = Join-Path $RepoRoot "dist"
}

$ToolAliases = @{
    "burp"   = "setup\burpsuite-pro-installer\install.ps1"
    "burpsuite-pro-installer" = "setup\burpsuite-pro-installer\install.ps1"
    "ida"    = "setup\ida-pro-installer\install.ps1"
    "ida-pro-installer" = "setup\ida-pro-installer\install.ps1"
    "ghidra" = "setup\ghidra-installer\install.ps1"
    "ghidra-installer" = "setup\ghidra-installer\install.ps1"
    "remote" = "setup\remote-desktop-installer\install.ps1"
    "remote-desktop" = "setup\remote-desktop-installer\install.ps1"
}

function Get-PsModuleDependencies {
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

        $modFile = Join-Path $PsLibDir "$clean.ps1"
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

function Invoke-BundlePsTool {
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

    # '# @embed: a.ps1, b.json' ships text sidecar files (relative to the entry script)
    # inside the single-file bundle as plain single-quoted lines, plus a
    # Write-EmbeddedFile function that writes one back to disk. Plain text rather than
    # base64: decoding a blob into a script file is a classic dropper pattern that
    # antivirus heuristics flag.
    $embedFiles = @()
    if ($rawText -match '(?m)^#\s*@embed:\s*(.+)$') {
        $embedFiles = @($Matches[1] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }

    $orderedModules = Get-PsModuleDependencies -InitialModules $usedModules

    $inlinedBuilder = New-Object System.Text.StringBuilder
    if ($embedFiles.Count -gt 0) {
        $entryDir = Split-Path -Parent $EntryScriptPath
        $null = $inlinedBuilder.AppendLine("# --- BEGIN EMBEDDED FILES ($($embedFiles -join ', ')) ---")
        $null = $inlinedBuilder.AppendLine('$script:TsEmbeddedFiles = @{}')
        foreach ($rel in $embedFiles) {
            $embedPath = Join-Path $entryDir $rel
            if (-not (Test-Path $embedPath)) {
                throw "Embedded file not found for ${toolId}: $embedPath"
            }
            $leaf = Split-Path -Leaf $rel
            $null = $inlinedBuilder.AppendLine("`$script:TsEmbeddedFiles['$leaf'] = @(")
            foreach ($line in [System.IO.File]::ReadAllLines($embedPath, [System.Text.Encoding]::UTF8)) {
                $null = $inlinedBuilder.AppendLine("    '" + $line.Replace("'", "''") + "'")
            }
            $null = $inlinedBuilder.AppendLine(")")
        }
        $null = $inlinedBuilder.AppendLine('function Write-EmbeddedFile([string]$Name, [string]$Path) {')
        $null = $inlinedBuilder.AppendLine('    $text = ($script:TsEmbeddedFiles[$Name] -join "`r`n") + "`r`n"')
        $null = $inlinedBuilder.AppendLine('    [System.IO.File]::WriteAllText($Path, $text, (New-Object System.Text.UTF8Encoding($false)))')
        $null = $inlinedBuilder.AppendLine('}')
        $null = $inlinedBuilder.AppendLine("# --- END EMBEDDED FILES ---")
    }
    $null = $inlinedBuilder.AppendLine("# --- BEGIN INLINED COMMON MICRO-LIBRARIES ($($orderedModules -join ', ')) ---")
    foreach ($mod in $orderedModules) {
        $modPath = Join-Path $PsLibDir "$mod.ps1"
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

    Write-Host "[Bundled PS1] $toolId -> $outPs1Path & $outBatPath (Modules: $($orderedModules -join ', '))" -ForegroundColor Green
}

function Invoke-BundlePyTool {
    param(
        [string]$EntryScriptPath,
        [string]$DestDir
    )

    if (-not (Test-Path $EntryScriptPath)) {
        throw "Python entry script not found: $EntryScriptPath"
    }

    $toolDir = Split-Path -Parent $EntryScriptPath
    $toolId = Split-Path -Leaf $toolDir
    $rawText = [System.IO.File]::ReadAllText($EntryScriptPath, [System.Text.Encoding]::UTF8)

    if ($rawText -match '(?m)^#\s*@tool-id:\s*(.+)$') {
        $toolId = $Matches[1].Trim()
    }

    $pyModules = @()
    if ($rawText -match '(?m)^#\s*@use-py:\s*(.+)$') {
        $pyModules = $Matches[1] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }
    }

    # "# @use-local:" names modules beside the entry script; the entry imports them at top level
    $localModules = @()
    if ($rawText -match '(?m)^#\s*@use-local:\s*(.+)$') {
        $localModules = @($Matches[1] -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    }

    $inlinedBuilder = New-Object System.Text.StringBuilder
    foreach ($mod in $localModules) {
        $modPath = Join-Path $toolDir "$mod.py"
        if (-not (Test-Path $modPath)) { throw "Local Python module not found: $modPath" }
        $null = $inlinedBuilder.AppendLine("# --- BEGIN INLINED LOCAL MODULE ($mod) ---")
        $null = $inlinedBuilder.AppendLine([System.IO.File]::ReadAllText($modPath, [System.Text.Encoding]::UTF8).TrimEnd())
        $null = $inlinedBuilder.AppendLine("# --- END INLINED LOCAL MODULE ($mod) ---")
        $null = $inlinedBuilder.AppendLine("")
    }
    if ($pyModules.Count -gt 0) {
        $null = $inlinedBuilder.AppendLine("# --- BEGIN INLINED COMMON PYTHON HELPERS ($($pyModules -join ', ')) ---")
        foreach ($mod in $pyModules) {
            $modPath = Join-Path $PyLibDir "$mod.py"
            if (-not (Test-Path $modPath)) { throw "Python module not found: $modPath" }
            $modBody = [System.IO.File]::ReadAllText($modPath, [System.Text.Encoding]::UTF8)
            $null = $inlinedBuilder.AppendLine($modBody.TrimEnd())
            $null = $inlinedBuilder.AppendLine("")
        }
        $null = $inlinedBuilder.AppendLine("# --- END INLINED COMMON PYTHON HELPERS ---")
    }

    $cleanedSource = [regex]::Replace($rawText, '(?m)^from\s+py\.\w+\s+import\s+.*$', '')
    foreach ($mod in $localModules) {
        $cleanedSource = [regex]::Replace($cleanedSource, "(?m)^from\s+$mod\s+import\s+.*$", '')
    }
    $loaderPattern = '(?s)#\s*region CommonPyLoader.*?#\s*endregion CommonPyLoader'
    $inlinedText = $inlinedBuilder.ToString().TrimEnd()
    if ($cleanedSource -match $loaderPattern) {
        $bundledPy = [regex]::Replace($cleanedSource, $loaderPattern, [System.Text.RegularExpressions.MatchEvaluator]{ param($m) $inlinedText })
    } elseif ($inlinedText) {
        $bundledPy = $inlinedText + "`r`n" + $cleanedSource
    } else {
        $bundledPy = $cleanedSource
    }

    if (-not (Test-Path $DestDir)) {
        New-Item -ItemType Directory -Path $DestDir -Force | Out-Null
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $outPyPath = Join-Path $DestDir "$toolId.py"
    [System.IO.File]::WriteAllText($outPyPath, $bundledPy, $utf8NoBom)

    # Read requirements.txt if present
    $reqFile = Join-Path $toolDir "requirements.txt"
    $pipCmd = ""
    if (Test-Path $reqFile) {
        $pkgs = Get-Content $reqFile | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith("#") }
        if ($pkgs.Count -gt 0) {
            $quoted = ($pkgs | ForEach-Object { '"' + $_ + '"' }) -join ' '
            $pipCmd = "    `"%PY_BIN%`" -m pip install -q $quoted"
        }
    }

    $batLines = @(
        '@echo off',
        'chcp 65001 >nul',
        'setlocal',
        'set "PYTHONUTF8=1"',
        'set "TS_PY_ENV=%~dp0.conda"',
        'if exist "%TS_PY_ENV%\python.exe" goto :run_py',
        'set "CONDA_EXE="',
        'for %%c in ("C:\MyAPP\Dev\Env\Miniforge3\condabin\conda.bat" "%USERPROFILE%\miniforge3\condabin\conda.bat" "%USERPROFILE%\miniconda3\condabin\conda.bat") do (',
        '    if exist %%c set "CONDA_EXE=%%~c"',
        ')',
        'if defined CONDA_EXE (',
        '    call "%CONDA_EXE%" create -p "%TS_PY_ENV%" python=3.11 -y',
        ')',
        ':run_py',
        'set "PY_BIN=python"',
        'if exist "%TS_PY_ENV%\python.exe" set "PY_BIN=%TS_PY_ENV%\python.exe"',
        'if not exist "%~dp0.ts-deps-ok" (',
        $(if ($pipCmd) { $pipCmd } else { '    rem no external pip dependencies' }),
        '    type nul > "%~dp0.ts-deps-ok"',
        ')',
        'set "TMP_PY=%TEMP%\%~n0_%RANDOM%.py"',
        'powershell -NoProfile -ExecutionPolicy Bypass -Command "$raw=[System.IO.File]::ReadAllText(''%~f0'',[System.Text.Encoding]::UTF8); $tag=''###__PY_''+''PAYLOAD__###''; $idx=$raw.IndexOf($tag); [System.IO.File]::WriteAllText($env:TMP_PY,$raw.Substring($idx+$tag.Length),(New-Object System.Text.UTF8Encoding($false)))"',
        '"%PY_BIN%" "%TMP_PY%" %*',
        'set "ERR=%ERRORLEVEL%"',
        'del /q "%TMP_PY%" >nul 2>&1',
        'exit /b %ERR%',
        '###__PY_PAYLOAD__###'
    ) -join "`r`n"

    $outBatPath = Join-Path $DestDir "$toolId.bat"
    [System.IO.File]::WriteAllText($outBatPath, ($batLines + "`r`n" + $bundledPy), $utf8NoBom)

    Write-Host "[Bundled PY] $toolId -> $outPyPath & $outBatPath (PyHelpers: $($pyModules -join ', '))" -ForegroundColor Green
}

if ($All) {
    $psCandidates = Get-ChildItem -Path $RepoRoot -Recurse -Filter "*.ps1" -File | Where-Object {
        $_.FullName -notlike "*\dist\*" -and $_.FullName -notlike "*\common\*"
    }
    foreach ($c in $psCandidates) {
        $text = [System.IO.File]::ReadAllText($c.FullName, [System.Text.Encoding]::UTF8)
        if ($text -match '(?m)^#\s*@use:') {
            Invoke-BundlePsTool -EntryScriptPath $c.FullName -DestDir $OutputDir
        }
    }

    foreach ($cat in $Categories) {
        $catDir = Join-Path $RepoRoot $cat
        if (-not (Test-Path $catDir)) { continue }
        Get-ChildItem -Path $catDir -Directory | ForEach-Object {
            $pyFiles = Get-ChildItem -Path $_.FullName -Filter "*.py" -File -ErrorAction SilentlyContinue
            if (-not $pyFiles -or $pyFiles.Count -eq 0) { return }
            $tagged = $pyFiles | Where-Object {
                ([System.IO.File]::ReadAllText($_.FullName, [System.Text.Encoding]::UTF8)) -match '(?m)^#\s*@use-(py|local):'
            } | Select-Object -First 1
            if ($tagged) {
                Invoke-BundlePyTool -EntryScriptPath $tagged.FullName -DestDir $OutputDir
            } elseif ($pyFiles.Count -eq 1) {
                Invoke-BundlePyTool -EntryScriptPath $pyFiles[0].FullName -DestDir $OutputDir
            }
        }
    }
} elseif ($Tool) {
    $resolvedPath = $null
    if ($ToolAliases.ContainsKey($Tool.ToLower())) {
        $resolvedPath = Join-Path $RepoRoot $ToolAliases[$Tool.ToLower()]
    } elseif (Test-Path $Tool -PathType Leaf) {
        $resolvedPath = (Resolve-Path $Tool).Path
    } else {
        foreach ($cat in $Categories) {
            $dir = Join-Path (Join-Path $RepoRoot $cat) $Tool
            if (Test-Path $dir -PathType Container) {
                $psEntry = Join-Path $dir "install.ps1"
                if (Test-Path $psEntry) { $resolvedPath = $psEntry; break }
                $named = "$($Tool -replace '-', '_').py"
                $pyEntry = Get-ChildItem -Path $dir -Filter "*.py" -File | Sort-Object { $_.Name -ne $named }, Name | Select-Object -First 1
                if ($pyEntry) { $resolvedPath = $pyEntry.FullName; break }
            }
        }
    }

    if (-not $resolvedPath -or -not (Test-Path $resolvedPath)) {
        throw "Unknown tool or path: $Tool"
    }

    if ($resolvedPath -like "*.py") {
        Invoke-BundlePyTool -EntryScriptPath $resolvedPath -DestDir $OutputDir
    } else {
        Invoke-BundlePsTool -EntryScriptPath $resolvedPath -DestDir $OutputDir
    }
} else {
    Write-Host "Usage: bundle.ps1 -Tool <name|path> [-OutputDir <dir>] | -All" -ForegroundColor Yellow
}
