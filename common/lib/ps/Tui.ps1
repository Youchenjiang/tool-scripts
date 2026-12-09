# ==============================================================================
# Common Micro-Library: Tui
# Provides unified ANSI status banners, diagnostic dashboards, and menu loops.
# ==============================================================================

$script:TuiLogFile = $null

# One-line scan status drawn in place. Write-Progress is not used for this:
# PowerShell 7 mis-measures CJK text when it erases its progress pane and
# corrupts the lines around it.
function Write-TuiScanStatus {
    param([string]$Activity, [string]$Status, [switch]$Completed)
    $width = 78
    try { $width = [Math]::Max(20, [Console]::WindowWidth - 1) } catch { }
    $blank = "`r" + (' ' * $width) + "`r"
    if ($Completed) {
        Write-Host $blank -NoNewline
        return
    }
    Write-Host ($blank + "  ... ${Activity}: $Status") -NoNewline -ForegroundColor DarkGray
}

function Disable-TuiQuickEdit {
    <#
    .SYNOPSIS
        Disables Windows Console QuickEdit mode so accidental mouse clicks do not freeze execution.
    #>
    try {
        if (-not ('TuiConsoleQuickEditGuard' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class TuiConsoleQuickEditGuard {
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern IntPtr GetStdHandle(int nStdHandle);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
    public static void Disable() {
        IntPtr h = GetStdHandle(-10);
        uint mode;
        if (GetConsoleMode(h, out mode)) {
            mode &= ~0x0040u; // ENABLE_QUICK_EDIT_MODE
            mode |= 0x0080u;  // ENABLE_EXTENDED_FLAGS
            SetConsoleMode(h, mode);
        }
    }
}
'@ -ErrorAction SilentlyContinue
        }
        [TuiConsoleQuickEditGuard]::Disable()
    } catch { }
}
Disable-TuiQuickEdit

function Set-TuiLogFile {
    param([string]$Path)
    $script:TuiLogFile = $Path
}

function Write-TuiLogLine {
    param([string]$Line)
    if ($script:TuiLogFile) {
        Add-Content -Path $script:TuiLogFile -Value ("{0} {1}" -f (Get-Date -Format 'HH:mm:ss'), $Line) -Encoding UTF8 -ErrorAction SilentlyContinue
    }
}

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
    Write-TuiLogLine "=== $Title ==="
}

function Write-TuiStep {
    param([string]$Message)
    Write-Host "  -> $Message" -ForegroundColor Cyan
    Write-TuiLogLine "-> $Message"
}

function Write-TuiInfo {
    param([string]$Message)
    Write-Host "  [+] $Message" -ForegroundColor Green
    Write-TuiLogLine "[+] $Message"
}

function Write-TuiWarn {
    param([string]$Message)
    Write-Host "  [!] $Message" -ForegroundColor Yellow
    Write-TuiLogLine "[!] $Message"
}

function Write-TuiErr {
    param([string]$Message)
    Write-Host "  [X] $Message" -ForegroundColor Red
    Write-TuiLogLine "[X] $Message"
}

# Inside a menu action, typing "q" at any prompt cancels the action and
# returns to the menu. Invoke-TuiMenuLoop turns this on only while an
# action runs, so standalone scripts never see the exception.
$global:TuiCancelEnabled = $false
function Test-TuiCancel([string]$Answer) {
    if ($global:TuiCancelEnabled -and $Answer -and $Answer.Trim() -match '^(?i)q$') {
        throw [System.OperationCanceledException]::new("TuiCancel")
    }
}
function Get-TuiCancelHint {
    if ($global:TuiCancelEnabled) { return " (q 取消)" }
    return ""
}

function Read-TuiConfirm {
    <#
    .SYNOPSIS
        Prompts the user for a Yes/No confirmation with a default choice.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt,

        [bool]$Default = $true
    )

    $hint = if ($Default) { "Y/n" } else { "y/N" }
    while ($true) {
        $ans = Read-Host "$Prompt [$hint]$(Get-TuiCancelHint)"
        Test-TuiCancel $ans
        if ([string]::IsNullOrWhiteSpace($ans)) { return $Default }
        $a = $ans.Trim()
        if ($a -match '^(?i)(y|yes)$') { return $true }
        if ($a -match '^(?i)(n|no)$') { return $false }
        # A stray key (e.g. "\" next to Enter) must not count as "No".
        Write-Host "  請輸入 Y 或 N (直接按 Enter = $(if ($Default) { 'Y' } else { 'N' }))" -ForegroundColor Yellow
    }
}

function Read-TuiInput {
    <#
    .SYNOPSIS
        Prompts the user for text input with an optional default value and quote trimming.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Prompt,

        [string]$Default = "",

        [switch]$TrimQuotes
    )

    $label = if ($Default) { "$Prompt [預設: $Default]" } else { $Prompt }
    $ans = Read-Host "$label$(Get-TuiCancelHint)"
    Test-TuiCancel $ans
    if ([string]::IsNullOrWhiteSpace($ans)) { return $Default }
    $val = $ans.Trim()
    if ($TrimQuotes) { $val = $val.Trim('"').Trim("'") }
    return $val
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

        [bool]$ClearScreenEachTurn = $true,

        [string]$ExitLabel = "離開",

        [string]$PausePrompt = "按 Enter 返回選單",

        [string]$SectionTitle = "當前設定與環境狀態"
    )

    while ($true) {
        # Collect status before clearing: progress bars drawn while scanning
        # can leave fragments over CJK text, and Clear-Host wipes them.
        $items = & $GetStatusItems
        if ($ClearScreenEachTurn) { Clear-Host }
        Write-TuiBanner -Title $Title
        if ($items) {
            Show-TuiDashboard -SectionTitle $SectionTitle -Items $items
        }

        $validKeys = @()
        foreach ($opt in $Options) {
            $color = if ($opt.Color) { $opt.Color } else { "White" }
            Write-Host "  [$($opt.Key)] $($opt.Label)" -ForegroundColor $color
            $validKeys += $opt.Key
        }
        Write-Host "  [0] $ExitLabel" -ForegroundColor Gray
        Write-Host ("=" * 64) -ForegroundColor Cyan

        $rangeHint = if ($validKeys.Count -gt 0) { "$($validKeys[0])-$($validKeys[-1]), 0" } else { "0" }
        while ($true) {
            $choice = Read-Host "請輸入選項號碼 [$rangeHint]"
            $choice = if ($choice) { $choice.Trim() } else { "" }

            if ($choice -eq "0") { return }
            if ($choice -eq "") { continue }

            $matched = $Options | Where-Object { $_.Key -eq $choice } | Select-Object -First 1
            if ($matched -and $matched.Action) {
                $prevCancel = $global:TuiCancelEnabled
                $global:TuiCancelEnabled = $true
                try {
                    & $matched.Action
                } catch [System.OperationCanceledException] {
                    Write-TuiWarn "已取消「$($matched.Label)」，返回選單。"
                    Start-Sleep -Milliseconds 800
                    break
                } catch {
                    # A failing action must not end the whole tool: run from a disposable
                    # console, that closes the window before the error can be read.
                    Write-TuiErr "執行「$($matched.Label)」時發生錯誤：$($_.Exception.Message)"
                    if ($_.InvocationInfo -and $_.InvocationInfo.PositionMessage) {
                        Write-Host $_.InvocationInfo.PositionMessage -ForegroundColor DarkGray
                    }
                    $null = Read-Host "`n按 Enter 返回選單"
                    break
                } finally {
                    $global:TuiCancelEnabled = $prevCancel
                }
                if (-not $matched.NoPause) {
                    if ($ClearScreenEachTurn) {
                        $null = Read-Host "`n$PausePrompt"
                    } else {
                        Write-Host ""
                    }
                }
                break
            } else {
                Write-TuiErr "無效選項 '$choice'，請重新輸入。"
            }
        }
    }
}
