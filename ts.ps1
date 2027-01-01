# ==============================================================================
# @tool-id: ts
# @version: 2.0.0
# @use: Downloader, JavaEnv, CondaEnv, Shortcut, Tui
# tool-scripts Master CLI (ts.ps1)
# Commands:
#   ts [menu]                    - Interactive master console
#   ts doctor | check            - Full environment & tool health check
#   ts list | ls                 - List all tools in every category
#   ts install | run <tool>      - Run any PS1/Python/Node tool with auto sandbox
#   ts pack <tool|--all> [-Out]  - Bundle into single-file .ps1 + polyglot .bat
# ==============================================================================
# No param() block on purpose: PowerShell would bind a tool's short options (e.g. -o as -Out)
$Command = if ($args.Count -gt 0) { [string]$args[0] } else { "menu" }
$Target = if ($args.Count -gt 1) { [string]$args[1] } else { "" }
$ExtraArgs = @(if ($args.Count -gt 2) { $args[2..($args.Count - 1)] })

$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$RepoRoot = if ($PSScriptRoot) { $PSScriptRoot } elseif ($env:TS_POLYGLOT_DIR) { $env:TS_POLYGLOT_DIR.TrimEnd('\') } else { (Get-Location).Path }

# Auto-wire core.hooksPath and repo.directPush when running inside a local git checkout
if ((Test-Path (Join-Path $RepoRoot ".git")) -and (Test-Path (Join-Path $RepoRoot "scripts\hooks")) -and (Get-Command git -ErrorAction SilentlyContinue)) {
    $currentHooksPath = (& git -C $RepoRoot config --get core.hooksPath 2>$null)
    if ($currentHooksPath -ne "scripts/hooks") {
        & git -C $RepoRoot config core.hooksPath scripts/hooks 2>$null | Out-Null
    }
    $currentDirectPush = (& git -C $RepoRoot config --bool --get repo.directPush 2>$null)
    if ($currentDirectPush -ne "true") {
        & git -C $RepoRoot config repo.directPush true 2>$null | Out-Null
    }
}

#region CommonLibLoader
foreach ($mod in @("Downloader", "JavaEnv", "CondaEnv", "Shortcut", "Tui")) {
    $p = Join-Path $RepoRoot "common\lib\ps\$mod.ps1"
    if (Test-Path $p) { . $p }
}
#endregion CommonLibLoader

$Categories = @("documents", "web", "teaching", "setup", "security", "dev", "automation")   # automation: unfinished tools only
$ToolAliases = @{
    "burp"           = "setup\burpsuite-pro-installer"
    "ida"            = "setup\ida-pro-installer"
    "ghidra"         = "setup\ghidra-installer"
    "remote"         = "setup\remote-desktop-installer"
    "remote-desktop" = "setup\remote-desktop-installer"
}

function Resolve-ToolDirectory {
    param([string]$Name)
    if (-not $Name) { return $null }
    $key = $Name.ToLower()
    if ($ToolAliases.ContainsKey($key)) {
        return Join-Path $RepoRoot $ToolAliases[$key]
    }
    foreach ($cat in $Categories) {
        $candidate = Join-Path (Join-Path $RepoRoot $cat) $Name
        if (Test-Path $candidate -PathType Container) { return $candidate }
    }
    return $null
}

function Get-ToolRuntimeInfo {
    param([string]$ToolDir)

    $psEntry = Join-Path $ToolDir "install.ps1"
    if (Test-Path $psEntry) {
        $head = Get-Content $psEntry -TotalCount 8 -ErrorAction SilentlyContinue
        $badge = if ($head -match '@use:') { "Bundler-Ready" } else { "PS1" }
        return @{ Runtime = "ps1"; Entry = $psEntry; Badge = $badge }
    }

    $pyFiles = Get-ChildItem -Path $ToolDir -Filter "*.py" -File -ErrorAction SilentlyContinue
    if ($pyFiles -and $pyFiles.Count -gt 0) {
        # A script named after its folder wins, so helper modules beside it are never picked
        $named = "$((Split-Path $ToolDir -Leaf) -replace '-', '_').py"
        $entry = $pyFiles | Where-Object { $_.Name -eq $named } | Select-Object -First 1
        if (-not $entry) { $entry = $pyFiles | Where-Object { $_.Name -in @("main.py", "app.py", "run.py") } | Select-Object -First 1 }
        if (-not $entry) { $entry = $pyFiles | Select-Object -First 1 }
        return @{ Runtime = "python"; Entry = $entry.FullName; Badge = "Python" }
    }

    $jsFiles = Get-ChildItem -Path $ToolDir -Include "*.mjs", "*.js" -File -ErrorAction SilentlyContinue
    if ((Test-Path (Join-Path $ToolDir "package.json")) -or ($jsFiles -and $jsFiles.Count -gt 0)) {
        $entry = $jsFiles | Where-Object { $_.Name -in @("index.mjs", "index.js", "main.js", "cli.js") } | Select-Object -First 1
        if (-not $entry -and $jsFiles) { $entry = $jsFiles | Select-Object -First 1 }
        return @{ Runtime = "node"; Entry = $(if ($entry) { $entry.FullName } else { $null }); Badge = "Node.js" }
    }

    return @{ Runtime = "unknown"; Entry = $null; Badge = "Other" }
}

function Invoke-ToolRunner {
    param(
        [string]$ToolName,
        [string[]]$ForwardArgs = @()
    )

    # The exit code goes through a script variable: returning it would capture the tool's output
    $script:ToolExitCode = 0
    $toolDir = Resolve-ToolDirectory -Name $ToolName
    if (-not $toolDir) {
        # Remote fallback when ts.ps1 is executed standalone via irm | iex
        $releaseBase = "https://github.com/Youchenjiang/tool-scripts/releases/latest/download"
        $shortName = $ToolName.ToLower()
        if ($shortName -in @("burp", "ida", "ghidra")) {
            Write-TuiStep "正在從 GitHub Releases 載入 $shortName ..."
            Invoke-Expression (Invoke-RestMethod "$releaseBase/$shortName.ps1")
            $script:ToolExitCode = 0; return
        }
        Write-TuiStep "正在嘗試從 GitHub Releases 下載 $ToolName.bat ..."
        $tmpBat = Join-Path $env:TEMP "$ToolName.bat"
        if (Invoke-ResilientDownload -Url "$releaseBase/$ToolName.bat" -OutFile $tmpBat -ForceStandard) {
            & $tmpBat @ForwardArgs
            $script:ToolExitCode = $LASTEXITCODE; return
        }
        Write-TuiErr "找不到工具：$ToolName"
        $script:ToolExitCode = 1; return
    }

    $info = Get-ToolRuntimeInfo -ToolDir $toolDir
    switch ($info.Runtime) {
        "ps1" {
            & $info.Entry @ForwardArgs
            $script:ToolExitCode = $LASTEXITCODE; return
        }
        "python" {
            $prefix = Join-Path $toolDir ".conda"
            $pythonExe = New-ProjectCondaEnv -PrefixPath $prefix -PythonVersion "3.11"
            if (-not $pythonExe) { $script:ToolExitCode = 1; return }

            $reqFile = Join-Path $toolDir "requirements.txt"
            $stamp = Join-Path $prefix ".ts-reqs-ok"
            if (Test-Path $reqFile) {
                $needsInstall = (-not (Test-Path $stamp)) -or ((Get-Item $reqFile).LastWriteTime -gt (Get-Item $stamp).LastWriteTime)
                if ($needsInstall) {
                    Write-TuiStep "偵測到 requirements.txt，正在安裝相依套件至隔離 .conda..."
                    & $pythonExe -m pip install -r $reqFile --no-warn-script-location
                    if ($LASTEXITCODE -ne 0) { Write-TuiErr "pip install 失敗。"; $script:ToolExitCode = 1; return }
                    New-Item -ItemType File -Path $stamp -Force | Out-Null
                }
            }

            $pyLibParent = Join-Path $RepoRoot "common\lib"
            $env:PYTHONPATH = if ($env:PYTHONPATH) { "$pyLibParent;$($env:PYTHONPATH)" } else { $pyLibParent }
            $env:PYTHONUTF8 = "1"
            & $pythonExe $info.Entry @ForwardArgs
            $script:ToolExitCode = $LASTEXITCODE; return
        }
        "node" {
            if (-not (Get-Command node -ErrorAction SilentlyContinue)) {
                Write-TuiErr "未安裝 Node.js，無法執行此工具。"
                $script:ToolExitCode = 1; return
            }
            $pkgJson = Join-Path $toolDir "package.json"
            if ((Test-Path $pkgJson) -and -not (Test-Path (Join-Path $toolDir "node_modules"))) {
                Write-TuiStep "正在執行 npm install..."
                Push-Location $toolDir
                try { & npm install } finally { Pop-Location }
            }
            if (-not $info.Entry) { Write-TuiErr "找不到 Node.js 進入點檔案。"; $script:ToolExitCode = 1; return }
            & node $info.Entry @ForwardArgs
            $script:ToolExitCode = $LASTEXITCODE; return
        }
        default {
            Write-TuiErr "無法識別此工具的執行環境：$toolDir"
            $script:ToolExitCode = 1; return
        }
    }
}

function Invoke-TsDoctor {
    Write-TuiBanner -Title "tool-scripts 全機環境健檢 (ts doctor)"

    $jdk21 = Find-JavaJdk -MajorVersion 21
    $jdk25 = Find-JavaJdk -MinMajorVersion 25
    $conda = Find-CondaExe
    $engine = Get-DownloadEngine
    $gitCmd = Get-Command git -ErrorAction SilentlyContinue
    $ghCmd = Get-Command gh -ErrorAction SilentlyContinue
    $nodeCmd = Get-Command node -ErrorAction SilentlyContinue

    $items = @(
        @{ Label = "JDK 21 (Burp)"; Value = $(if ($jdk21) { "[OK] $($jdk21.Home)" } else { "[MISSING] 未偵測到 JDK 21" }); Color = $(if ($jdk21) { "Green" } else { "Yellow" }) },
        @{ Label = "JDK 25+ (Ghidra)"; Value = $(if ($jdk25) { "[OK] JDK $($jdk25.Version) @ $($jdk25.Home)" } else { "[MISSING] 未偵測到 JDK 25+" }); Color = $(if ($jdk25) { "Green" } else { "Yellow" }) },
        @{ Label = "Conda/Miniforge"; Value = $(if ($conda) { "[OK] $conda" } else { "[MISSING] 未找到 conda" }); Color = $(if ($conda) { "Green" } else { "Yellow" }) },
        @{ Label = "Download Engine"; Value = "[OK] $($engine.Type) ($($engine.Path))"; Color = $(if ($engine.Type -eq "aria2c") { "Green" } else { "Cyan" }) },
        @{ Label = "Git / GitHub CLI"; Value = "git: $(if($gitCmd){'OK'}else{'MISSING'}) | gh: $(if($ghCmd){'OK'}else{'MISSING'})"; Color = $(if ($gitCmd -and $ghCmd) { "Green" } else { "Yellow" }) },
        @{ Label = "Node.js"; Value = $(if ($nodeCmd) { "[OK] $(& node -v)" } else { "[MISSING] 未安裝 Node.js" }); Color = $(if ($nodeCmd) { "Green" } else { "Gray" }) }
    )
    Show-TuiDashboard -SectionTitle "核心執行環境 (Runtimes & CLI)" -Items $items

    $scBurp = Test-DualShortcuts -ShortcutName "Burp Suite Pro"
    $scIda = Test-DualShortcuts -ShortcutName "IDA Professional 9.1"
    $scGhidra = Test-DualShortcuts -ShortcutName "Ghidra"

    $toolItems = @(
        @{ Label = "Burp Suite Pro"; Value = "Desktop: $($scBurp.Desktop) | StartMenu: $($scBurp.StartMenu)"; Color = $(if ($scBurp.Desktop -or $scBurp.StartMenu) { "Green" } else { "Gray" }) },
        @{ Label = "IDA Pro 9.1"; Value = "Desktop: $($scIda.Desktop) | StartMenu: $($scIda.StartMenu)"; Color = $(if ($scIda.Desktop -or $scIda.StartMenu) { "Green" } else { "Gray" }) },
        @{ Label = "Ghidra 12.2"; Value = "Desktop: $($scGhidra.Desktop) | StartMenu: $($scGhidra.StartMenu)"; Color = $(if ($scGhidra.Desktop -or $scGhidra.StartMenu) { "Green" } else { "Gray" }) }
    )
    Show-TuiDashboard -SectionTitle "已註冊資安啟動器捷徑" -Items $toolItems
}

function Invoke-TsList {
    Write-TuiBanner -Title "tool-scripts 全倉庫工具清單 (依用途分類)"
    foreach ($cat in $Categories) {
        $catDir = Join-Path $RepoRoot $cat
        if (-not (Test-Path $catDir)) { continue }
        $tools = Get-ChildItem -Path $catDir -Directory | Sort-Object Name
        Write-Host "`n[$cat] ($($tools.Count) tools)" -ForegroundColor Cyan
        foreach ($t in $tools) {
            $info = Get-ToolRuntimeInfo -ToolDir $t.FullName
            $color = switch ($info.Badge) {
                "Bundler-Ready" { "Green" }
                "Python"        { "Yellow" }
                "Node.js"       { "DarkCyan" }
                default         { "Gray" }
            }
            Write-Host "  - $($t.Name) [$($info.Badge)]" -ForegroundColor $color
        }
    }
    Write-Host ""
}

switch ($Command.ToLower()) {
    { $_ -in @("doctor", "check", "status") } {
        Invoke-TsDoctor
    }
    { $_ -in @("list", "ls") } {
        Invoke-TsList
    }
    { $_ -in @("install", "run") } {
        if (-not $Target) { Write-TuiErr "請指定工具名稱，例如: ts run pdf-contrast-enhancer"; exit 1 }
        Invoke-ToolRunner -ToolName $Target -ForwardArgs $ExtraArgs
        exit $script:ToolExitCode
    }
    "pack" {
        # -Out and -All belong to pack only, so they are read here
        $Out = ""
        $All = $false
        $Target = ""
        for ($i = 1; $i -lt $args.Count; $i++) {
            if ($args[$i] -eq "-Out") { $Out = [string]$args[++$i] }
            elseif ($args[$i] -eq "-All") { $All = $true }
            elseif (-not $Target) { $Target = [string]$args[$i] }
        }
        $bundler = Join-Path $RepoRoot "common\engine\bundle.ps1"
        $outDir = if ($Out) { $Out } else { Join-Path $RepoRoot "dist" }
        if ($All -or -not $Target -or $Target -eq "--all" -or $Target -eq "all") {
            & $bundler -All -OutputDir $outDir
        } else {
            & $bundler -Tool $Target -OutputDir $outDir
        }
    }
    "menu" {
        Invoke-TuiMenuLoop -Title "tool-scripts 總指揮官主控台 (ts)" -GetStatusItems {
            $jdk21 = Find-JavaJdk -MajorVersion 21
            $jdk25 = Find-JavaJdk -MinMajorVersion 25
            $conda = Find-CondaExe
            @(
                @{ Label = "倉庫路徑"; Value = $RepoRoot; Color = "Cyan" },
                @{ Label = "JDK 21"; Value = $(if ($jdk21) { "[OK] $($jdk21.Home)" } else { "[未安裝]" }); Color = $(if ($jdk21) { "Green" } else { "Yellow" }) },
                @{ Label = "JDK 25+"; Value = $(if ($jdk25) { "[OK] $($jdk25.Home)" } else { "[未安裝]" }); Color = $(if ($jdk25) { "Green" } else { "Yellow" }) },
                @{ Label = "Conda"; Value = $(if ($conda) { "[OK] 已就緒" } else { "[未找到]" }); Color = $(if ($conda) { "Green" } else { "Yellow" }) }
            )
        } -Options @(
            @{ Key = "1"; Label = "全機環境健檢 (ts doctor)"; Color = "Cyan"; Action = { Invoke-TsDoctor } },
            @{ Key = "2"; Label = "啟動 Burp Suite Pro 工具箱"; Color = "White"; Action = { Invoke-ToolRunner -ToolName "burp" | Out-Null }; NoPause = $true },
            @{ Key = "3"; Label = "啟動 IDA Pro 9.1 工具箱"; Color = "White"; Action = { Invoke-ToolRunner -ToolName "ida" | Out-Null }; NoPause = $true },
            @{ Key = "4"; Label = "啟動 Ghidra 12.2 工具箱"; Color = "White"; Action = { Invoke-ToolRunner -ToolName "ghidra" | Out-Null }; NoPause = $true },
            @{ Key = "5"; Label = "啟動 遠端桌面工具箱 (Tailscale + Sunshine + Moonlight)"; Color = "Green"; Action = { Invoke-ToolRunner -ToolName "remote" | Out-Null }; NoPause = $true },
            @{ Key = "6"; Label = "一鍵熔合打包全部單檔至 dist\ (ts pack --all)"; Color = "Yellow"; Action = { & (Join-Path $RepoRoot "common\engine\bundle.ps1") -All -OutputDir (Join-Path $RepoRoot "dist") } },
            @{ Key = "7"; Label = "列出全倉庫 依用途分類所有工具 (ts list)"; Color = "Gray"; Action = { Invoke-TsList } }
        )
    }
    default {
        Write-TuiBanner -Title "tool-scripts Master CLI (ts)"
        Write-Host "  ts                     開啟互動式總控台選單" -ForegroundColor Cyan
        Write-Host "  ts doctor              全機環境健檢 (JDK 21/25, Conda, aria2c, 捷徑)" -ForegroundColor Cyan
        Write-Host "  ts list                列出全倉庫 依用途分類所有工具 (PS1 / Python / Node.js)" -ForegroundColor White
        Write-Host "  ts run <tool> [args]   啟動任何 PS1/Python/Node 工具 (自動建置 .conda/npm)" -ForegroundColor Green
        Write-Host "  ts pack <tool|--all>   熔合打包為單一 .ps1 + 雙棲 .bat (免 zip)" -ForegroundColor Yellow
        Write-Host ""
    }
}
