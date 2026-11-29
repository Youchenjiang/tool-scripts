# ==============================================================================
# tool-scripts Master CLI (ts.ps1)
# Commands:
#   ts doctor | check            - Full environment & tool health check
#   ts list | ls                 - List all tools across 6 categories
#   ts install <tool>            - Run/install a tool
#   ts pack <tool|--all> [-Out]  - Bundle into single-file .ps1 + polyglot .bat
# ==============================================================================
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Command = "menu",

    [Parameter(Position = 1)]
    [string]$Target = "",

    [string]$Out = "",
    [switch]$All
)

$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$RepoRoot = $PSScriptRoot
foreach ($mod in @("Downloader", "JavaEnv", "CondaEnv", "Shortcut", "Tui")) {
    $p = Join-Path $RepoRoot "common\lib\ps\$mod.ps1"
    if (Test-Path $p) { . $p }
}

$Categories = @("ai", "automation", "data", "media", "security", "text")
$ToolAliases = @{
    "burp"   = "security\burpsuite-pro-installer\install.ps1"
    "ida"    = "security\ida-pro-bootstrapper\install.ps1"
    "ghidra" = "security\ghidra-bootstrapper\install.ps1"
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
    Write-TuiBanner -Title "tool-scripts 全倉庫工具清單 (6 大領域)"
    foreach ($cat in $Categories) {
        $catDir = Join-Path $RepoRoot $cat
        if (-not (Test-Path $catDir)) { continue }
        $tools = Get-ChildItem -Path $catDir -Directory | Sort-Object Name
        Write-Host "`n[$cat] ($($tools.Count) tools)" -ForegroundColor Cyan
        foreach ($t in $tools) {
            $psEntry = Join-Path $t.FullName "install.ps1"
            $tag = ""
            if (Test-Path $psEntry) {
                $head = Get-Content $psEntry -TotalCount 8 -ErrorAction SilentlyContinue
                if ($head -match '@use:') { $tag = " [Bundler-Ready]" } else { $tag = " [PS1]" }
            }
            Write-Host "  - $($t.Name)$tag" -ForegroundColor $(if ($tag -match "Bundler") { "Green" } else { "Gray" })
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
    "install" {
        if (-not $Target) { Write-TuiErr "請指定工具名稱，例如: ts install ida"; exit 1 }
        $resolved = if ($ToolAliases.ContainsKey($Target.ToLower())) {
            Join-Path $RepoRoot $ToolAliases[$Target.ToLower()]
        } else {
            $found = Get-ChildItem -Path $RepoRoot -Recurse -Filter "install.ps1" | Where-Object { $_.Directory.Name -eq $Target } | Select-Object -First 1
            if ($found) { $found.FullName } else { $null }
        }
        if (-not $resolved -or -not (Test-Path $resolved)) {
            Write-TuiErr "找不到工具：$Target"
            exit 1
        }
        & $resolved
    }
    "pack" {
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
            @{ Key = "2"; Label = "啟動 Burp Suite Pro 工具箱"; Color = "White"; Action = { & (Join-Path $RepoRoot $ToolAliases["burp"]) } },
            @{ Key = "3"; Label = "啟動 IDA Pro 9.1 工具箱"; Color = "White"; Action = { & (Join-Path $RepoRoot $ToolAliases["ida"]) } },
            @{ Key = "4"; Label = "啟動 Ghidra 12.2 工具箱"; Color = "White"; Action = { & (Join-Path $RepoRoot $ToolAliases["ghidra"]) } },
            @{ Key = "5"; Label = "一鍵熔合打包全部單檔至 dist\ (ts pack --all)"; Color = "Yellow"; Action = { & (Join-Path $RepoRoot "common\engine\bundle.ps1") -All -OutputDir (Join-Path $RepoRoot "dist") } },
            @{ Key = "6"; Label = "列出全倉庫 6 大領域所有工具 (ts list)"; Color = "Gray"; Action = { Invoke-TsList } }
        )
    }
    default {
        Write-TuiBanner -Title "tool-scripts Master CLI (ts)"
        Write-Host "  ts                     開啟互動式總控台選單" -ForegroundColor Cyan
        Write-Host "  ts doctor              全機環境健檢 (JDK 21/25, Conda, aria2c, 捷徑)" -ForegroundColor Cyan
        Write-Host "  ts list                列出全倉庫 6 大領域所有工具" -ForegroundColor White
        Write-Host "  ts install <tool>      啟動指定工具 (burp / ida / ghidra)" -ForegroundColor Green
        Write-Host "  ts pack <tool|--all>   熔合打包為單一 .ps1 + 雙棲 .bat (免 zip)" -ForegroundColor Yellow
        Write-Host ""
    }
}
