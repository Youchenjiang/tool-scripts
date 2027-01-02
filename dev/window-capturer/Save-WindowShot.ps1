<#
.SYNOPSIS
Launches a desktop program and saves a PNG of its window at one or more logical sizes.

.PARAMETER ExePath
Program to launch.

.PARAMETER ArgumentList
Command line passed to the program, as one string.

.PARAMETER Environment
"NAME=value" pairs set for the program, for example to point it at a throwaway data folder.

.PARAMETER WaitFor
UI element name that must exist before capturing.

.PARAMETER Click
UI element names to invoke in order (buttons, tabs, menu items) before capturing.

.PARAMETER Sizes
Logical window sizes (WxH, scaled by the monitor DPI). Omit to keep the window's own size.

.PARAMETER OutDir
Folder for the PNG files.

.PARAMETER Name
File name prefix. Defaults to the program name.

.EXAMPLE
.\Save-WindowShot.ps1 -ExePath .\MyApp.exe -Click Settings -Sizes 760x600,960x660 -Environment MYAPP_DATA=C:\temp\data
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ExePath,
    [string]$ArgumentList = "",
    [string[]]$Environment = @(),
    [string]$WaitFor = "",
    [string[]]$Click = @(),
    [string[]]$Sizes = @(),
    [string]$OutDir = "screenshots",
    [string]$Name = "",
    [int]$TimeoutSec = 15,
    [int]$SettleMs = 800
)

$ErrorActionPreference = "Stop"

# "powershell -File" delivers an array as one comma-separated string
$Click = @($Click | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$Sizes = @($Sizes | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
foreach ($size in $Sizes) {
    if ($size -notmatch '^\d+x\d+$') { throw "Invalid size '$size'. Expected WxH, for example 960x660." }
}

Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class WindowShotNative {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern int SetProcessDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr hWnd, uint flags);
    [DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint x, out uint y);
    [DllImport("user32.dll")] public static extern IntPtr GetWindowDpiAwarenessContext(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern int GetAwarenessFromDpiAwarenessContext(IntPtr value);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int cmd);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdc, uint flags);
}
"@

# Per-Monitor V2, so window rectangles are in physical pixels
[WindowShotNative]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null

function Find-Window([int]$ProcessId, [string]$ElementName) {
    $byPid = New-Object System.Windows.Automation.PropertyCondition(
        [System.Windows.Automation.AutomationElement]::ProcessIdProperty, $ProcessId)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $windows = [System.Windows.Automation.AutomationElement]::RootElement.FindAll(
            [System.Windows.Automation.TreeScope]::Children, $byPid)
        foreach ($window in $windows) {
            $hwnd = [IntPtr]$window.Current.NativeWindowHandle
            if ($hwnd -eq [IntPtr]::Zero) { continue }
            if (-not $ElementName) { return @{ Hwnd = $hwnd; Element = $null } }
            $byName = New-Object System.Windows.Automation.PropertyCondition(
                [System.Windows.Automation.AutomationElement]::NameProperty, $ElementName)
            $element = $window.FindFirst([System.Windows.Automation.TreeScope]::Descendants, $byName)
            if ($element) { return @{ Hwnd = $hwnd; Element = $element } }
        }
        Start-Sleep -Milliseconds 300
    }
    $what = if ($ElementName) { "a window containing '$ElementName'" } else { "a window" }
    throw "Did not find $what within $TimeoutSec s (process $ProcessId)."
}

# The named element is often a label; walk up to the control that can be activated
function Invoke-Element($Element) {
    $current = $Element
    for ($depth = 0; $depth -lt 5 -and $current; $depth++) {
        try { $current.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke(); return } catch {}
        try { $current.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select(); return } catch {}
        $current = [System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($current)
    }
    throw "Element '$($Element.Current.Name)' cannot be clicked."
}

function Get-MonitorDpi([IntPtr]$Hwnd) {
    [uint32]$x = 96; [uint32]$y = 96
    # 2 = nearest monitor
    [WindowShotNative]::GetDpiForMonitor([WindowShotNative]::MonitorFromWindow($Hwnd, 2), 0, [ref]$x, [ref]$y) | Out-Null
    return $x
}

function Save-Shot([IntPtr]$Hwnd, [string]$Path) {
    $rect = New-Object WindowShotNative+RECT
    for ($try = 1; $try -le 6; $try++) {
        [WindowShotNative]::GetWindowRect($Hwnd, [ref]$rect) | Out-Null
        $width = [Math]::Max(1, $rect.Right - $rect.Left)
        $height = [Math]::Max(1, $rect.Bottom - $rect.Top)
        # A DPI-unaware program draws at 96 DPI and Windows stretches it, so PrintWindow only fills that smaller area
        $context = [WindowShotNative]::GetWindowDpiAwarenessContext($Hwnd)
        if ([WindowShotNative]::GetAwarenessFromDpiAwarenessContext($context) -eq 0) {
            $scale = (Get-MonitorDpi $Hwnd) / 96.0
            $width = [int][Math]::Round($width / $scale)
            $height = [int][Math]::Round($height / $scale)
        }
        $bitmap = New-Object System.Drawing.Bitmap($width, $height)
        $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
        $hdc = $graphics.GetHdc()
        # 2 = PW_RENDERFULLCONTENT, needed for GPU-composited windows
        [WindowShotNative]::PrintWindow($Hwnd, $hdc, 2) | Out-Null
        $graphics.ReleaseHdc($hdc)
        $graphics.Dispose()

        # A black centre usually means the window has not painted yet
        $pixel = $bitmap.GetPixel([int]($width / 2), [int]($height / 2))
        $black = ($pixel.R + $pixel.G + $pixel.B) -eq 0
        if (-not $black -or $try -eq 6) {
            if ($black) { Write-Warning "Centre pixel is still black: $Path" }
            $bitmap.Save($Path, [System.Drawing.Imaging.ImageFormat]::Png)
            $bitmap.Dispose()
            Write-Host "[Shot] $Path (${width}x${height})"
            return
        }
        $bitmap.Dispose()
        Start-Sleep -Milliseconds 500
    }
}

$exe = (Resolve-Path -LiteralPath $ExePath).Path
if (-not $Name) { $Name = [System.IO.Path]::GetFileNameWithoutExtension($exe) }
$outFull = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
New-Item -ItemType Directory -Force -Path $outFull | Out-Null

$saved = @{}
$process = $null
try {
    foreach ($pair in $Environment) {
        $key, $value = $pair -split '=', 2
        if (-not $key -or $null -eq $value) { throw "Invalid -Environment entry '$pair'. Expected NAME=value." }
        if (-not $saved.ContainsKey($key)) { $saved[$key] = [Environment]::GetEnvironmentVariable($key) }
        [Environment]::SetEnvironmentVariable($key, $value)
    }

    $start = @{ FilePath = $exe; PassThru = $true }
    if ($ArgumentList) { $start.ArgumentList = $ArgumentList }
    $process = Start-Process @start

    $found = Find-Window $process.Id $WaitFor
    [WindowShotNative]::ShowWindow($found.Hwnd, 5) | Out-Null
    [WindowShotNative]::SetForegroundWindow($found.Hwnd) | Out-Null
    Start-Sleep -Milliseconds $SettleMs

    foreach ($label in $Click) {
        $found = Find-Window $process.Id $label
        Invoke-Element $found.Element
        Start-Sleep -Milliseconds $SettleMs
    }

    if (-not $Sizes) { Save-Shot $found.Hwnd (Join-Path $outFull "$Name.png") }
    foreach ($size in $Sizes) {
        $logicalWidth, $logicalHeight = $size -split 'x'
        $dpi = Get-MonitorDpi $found.Hwnd
        $width = [int][Math]::Round([int]$logicalWidth * $dpi / 96.0)
        $height = [int][Math]::Round([int]$logicalHeight * $dpi / 96.0)
        [WindowShotNative]::SetWindowPos($found.Hwnd, [IntPtr]::Zero, 40, 40, $width, $height, 0x0040) | Out-Null
        Start-Sleep -Milliseconds $SettleMs
        Save-Shot $found.Hwnd (Join-Path $outFull "${Name}_$size.png")
    }
}
finally {
    # Only the process started here is stopped; other running copies are left alone
    if ($process -and -not $process.HasExited) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue }
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) }
}
