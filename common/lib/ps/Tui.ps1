# ==============================================================================
# Common Micro-Library: Tui
# Provides unified ANSI status banners, diagnostic dashboards, and menu loops.
# ==============================================================================

function Write-TuiBanner {
    <#
    .SYNOPSIS
        Renders a clean, centered Cyan header banner.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title,

        [int]$Width = 64
    )

    $bar = "=" * $Width
    $padLeft = [Math]::Max(0, [Math]::Floor(($Width - $Title.Length) / 2))
    $centered = (" " * $padLeft) + $Title

    Write-Host $bar -ForegroundColor Cyan
    Write-Host $centered -ForegroundColor Cyan
    Write-Host $bar -ForegroundColor Cyan
}

function Write-TuiStep {
    param([string]$Message)
    Write-Host "  -> $Message" -ForegroundColor Cyan
}

function Write-TuiInfo {
    param([string]$Message)
    Write-Host "  [+] $Message" -ForegroundColor Green
}

function Write-TuiWarn {
    param([string]$Message)
    Write-Host "  [!] $Message" -ForegroundColor Yellow
}

function Write-TuiErr {
    param([string]$Message)
    Write-Host "  [X] $Message" -ForegroundColor Red
}

function Show-TuiDashboard {
    <#
    .SYNOPSIS
        Renders a structured key-value status dashboard.
    #>
    [CmdletBinding()]
    param(
        [string]$SectionTitle = "當前設定與環境狀態",

        [Parameter(Mandatory = $true)]
        [hashtable[]]$Items
    )

    Write-Host "【 $SectionTitle 】" -ForegroundColor White
    foreach ($item in $Items) {
        $label = $item.Label.PadRight(10)
        $color = if ($item.Color) { $item.Color } else { "Gray" }
        Write-Host "  - $label : $($item.Value)" -ForegroundColor $color
    }
    Write-Host ("-" * 64) -ForegroundColor DarkGray
}

function Invoke-TuiMenuLoop {
    <#
    .SYNOPSIS
        Runs an interactive TUI menu loop with dynamic status refresh and safe exit.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Title,

        [Parameter(Mandatory = $true)]
        [scriptblock]$GetStatusItems,

        [Parameter(Mandatory = $true)]
        [hashtable[]]$Options,

        [switch]$ClearScreenEachTurn
    )

    while ($true) {
        if ($ClearScreenEachTurn) { Clear-Host }
        Write-TuiBanner -Title $Title
        $items = & $GetStatusItems
        if ($items) {
            Show-TuiDashboard -Items $items
        }

        $validKeys = @()
        foreach ($opt in $Options) {
            $color = if ($opt.Color) { $opt.Color } else { "White" }
            Write-Host "  [$($opt.Key)] $($opt.Label)" -ForegroundColor $color
            $validKeys += $opt.Key
        }
        Write-Host "  [0] 離開" -ForegroundColor Gray
        Write-Host ("=" * 64) -ForegroundColor Cyan

        $rangeHint = if ($validKeys.Count -gt 0) { "$($validKeys[0])-$($validKeys[-1]), 0" } else { "0" }
        $choice = Read-Host "請輸入選項號碼 [$rangeHint]"
        $choice = if ($choice) { $choice.Trim() } else { "" }

        if ($choice -eq "0") { return }

        $matched = $Options | Where-Object { $_.Key -eq $choice } | Select-Object -First 1
        if ($matched -and $matched.Action) {
            & $matched.Action
            Write-Host ""
        } else {
            Write-TuiErr "無效選項，請重新輸入。"
        }
    }
}
