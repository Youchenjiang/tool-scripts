<#
.SYNOPSIS
Measures how long a desktop program takes to show its window, and its memory once idle.

.PARAMETER ExePath
Program to launch.

.PARAMETER ArgumentList
Command line passed to the program, as one string.

.PARAMETER Environment
"NAME=value" pairs set for the program, for example to point it at a throwaway data folder.

.PARAMETER Iterations
Number of launches.

.PARAMETER SettleMs
Wait after the window appears before sampling memory.

.OUTPUTS
One object per launch (Run, AppearMs, WorkingSetMB, PrivateMB), then a median line on the console.

.EXAMPLE
.\Measure-AppStartup.ps1 -ExePath .\MyApp.exe -Iterations 10 | Export-Csv startup.csv -NoTypeInformation
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ExePath,
    [string]$ArgumentList = "",
    [string[]]$Environment = @(),
    [ValidateRange(1, 1000)][int]$Iterations = 5,
    [int]$SettleMs = 800,
    [int]$TimeoutSec = 15
)

$ErrorActionPreference = "Stop"

Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

function Get-Median([double[]]$Values) {
    $sorted = @($Values | Sort-Object)
    $middle = [int][Math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2) { return $sorted[$middle] }
    return ($sorted[$middle - 1] + $sorted[$middle]) / 2
}

$exe = (Resolve-Path -LiteralPath $ExePath).Path
$start = @{ FilePath = $exe; PassThru = $true }
if ($ArgumentList) { $start.ArgumentList = $ArgumentList }

$saved = @{}
$results = @()
try {
    foreach ($pair in $Environment) {
        $key, $value = $pair -split '=', 2
        if (-not $key -or $null -eq $value) { throw "Invalid -Environment entry '$pair'. Expected NAME=value." }
        if (-not $saved.ContainsKey($key)) { $saved[$key] = [Environment]::GetEnvironmentVariable($key) }
        [Environment]::SetEnvironmentVariable($key, $value)
    }

    for ($run = 1; $run -le $Iterations; $run++) {
        $process = $null
        try {
            $watch = [System.Diagnostics.Stopwatch]::StartNew()
            $process = Start-Process @start
            $byPid = New-Object System.Windows.Automation.PropertyCondition(
                [System.Windows.Automation.AutomationElement]::ProcessIdProperty, $process.Id)
            $shown = $false
            while (-not $shown -and $watch.Elapsed.TotalSeconds -lt $TimeoutSec) {
                $windows = [System.Windows.Automation.AutomationElement]::RootElement.FindAll(
                    [System.Windows.Automation.TreeScope]::Children, $byPid)
                foreach ($window in $windows) {
                    if ($window.Current.NativeWindowHandle -ne 0) { $shown = $true }
                }
                if (-not $shown) { Start-Sleep -Milliseconds 20 }
            }
            $watch.Stop()
            if (-not $shown) { throw "No window within $TimeoutSec s (run $run)." }

            Start-Sleep -Milliseconds $SettleMs
            $process.Refresh()
            if ($process.HasExited) { throw "The program exited before its memory could be sampled (run $run)." }
            $result = [pscustomobject]@{
                Run          = $run
                AppearMs     = [Math]::Round($watch.Elapsed.TotalMilliseconds, 1)
                WorkingSetMB = [Math]::Round($process.WorkingSet64 / 1MB, 2)
                PrivateMB    = [Math]::Round($process.PrivateMemorySize64 / 1MB, 2)
            }
            $results += $result
            $result
        }
        finally {
            # Only the process started here is stopped; other running copies are left alone
            if ($process -and -not $process.HasExited) {
                Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
                $process.WaitForExit(5000) | Out-Null
            }
        }
    }
}
finally {
    foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) }
}

Write-Host ("Median of {0}: appear {1} ms, working set {2} MB, private {3} MB" -f $results.Count,
    (Get-Median $results.AppearMs), (Get-Median $results.WorkingSetMB), (Get-Median $results.PrivateMB))
