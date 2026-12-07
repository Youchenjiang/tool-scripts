# ==============================================================================
# Remote Desktop Display Privacy Controller
# Manages VDD enable/disable, physical monitor toggle, AHK helper, and watchdog.
# ==============================================================================
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("on", "off", "watchdog")]
    [string]$Action,

    [int]$Width = 0,
    [int]$Height = 0,
    [int]$Scale = 0,
    [string]$ConfigPath = ""
)

$ErrorActionPreference = 'SilentlyContinue'

if (-not $ConfigPath) {
    $ConfigPath = Join-Path $PSScriptRoot "privacy-config.json"
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$toolsDir  = Split-Path -Parent $ConfigPath
$logFile   = Join-Path $toolsDir "privacy-ctl.log"

# Append one line to privacy-ctl.log (rotated to .1 above 1 MB). Never throws:
# logging must not interrupt a display restore.
function Write-PrivacyLog {
    param([string]$Message, [string]$Level = 'INFO')
    try {
        if ((Test-Path $logFile) -and ((Get-Item $logFile).Length -gt 1MB)) {
            Move-Item -Path $logFile -Destination "$logFile.1" -Force -ErrorAction SilentlyContinue
        }
        $line = "{0} [{1}] [{2}] {3} {4}`r`n" -f (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss.fffzzz'), $PID, $Action, $Level, $Message
        for ($i = 0; $i -lt 3; $i++) {
            try { [System.IO.File]::AppendAllText($logFile, $line, $utf8NoBom); break } catch { Start-Sleep -Milliseconds 50 }
        }
    } catch { }
}

if (-not (Test-Path $ConfigPath)) {
    Write-PrivacyLog "Config not found: $ConfigPath" 'ERROR'
    exit 1
}
$cfg = [System.IO.File]::ReadAllText($ConfigPath, $utf8NoBom) | ConvertFrom-Json

$stopFlag   = Join-Path $toolsDir "privacy-watchdog.stop"
$pidFile    = Join-Path $toolsDir "privacy-watchdog.pid"
$mmExe      = $cfg.mmExe
$physList   = @($cfg.physList)

# One machine-wide lock so on/off/watchdog restores never interleave
# (e.g. Sunshine undo racing the watchdog, or two restore hotkey paths at once).
$lockName = 'Global\RemoteDesktopPrivacyCtl'
$script:privacyLock = $null

function Enter-PrivacyLock {
    param([int]$TimeoutSec = 60)
    try {
        $script:privacyLock = New-Object System.Threading.Mutex($false, $lockName)
        $acquired = $false
        try {
            $acquired = $script:privacyLock.WaitOne([TimeSpan]::FromSeconds($TimeoutSec))
        } catch [System.Threading.AbandonedMutexException] {
            $acquired = $true
            Write-PrivacyLog "Previous lock holder exited without releasing; lock taken over" 'WARN'
        }
        if (-not $acquired) {
            # Restoring the display matters more than strict ordering: go on without the lock.
            Write-PrivacyLog "Lock wait timed out after ${TimeoutSec}s; continuing without lock" 'WARN'
            $script:privacyLock.Dispose()
            $script:privacyLock = $null
        }
    } catch {
        Write-PrivacyLog "Lock unavailable: $($_.Exception.Message)" 'WARN'
        $script:privacyLock = $null
    }
}

function Exit-PrivacyLock {
    if ($script:privacyLock) {
        try { $script:privacyLock.ReleaseMutex() } catch { }
        $script:privacyLock.Dispose()
        $script:privacyLock = $null
    }
}

function Invoke-WithPrivacyLock([scriptblock]$Body) {
    Enter-PrivacyLock
    try { & $Body } finally { Exit-PrivacyLock }
}

# Snapshot of every monitor MultiMonitorTool knows about (one CSV row each).
function Get-MonitorRows {
    $tmpCsv = Join-Path $env:TEMP ("mm_rows_{0}_{1}.csv" -f $PID, [guid]::NewGuid().ToString('N'))
    & $mmExe /scomma $tmpCsv | Out-Null
    $rows = @()
    if (Test-Path $tmpCsv) {
        $rows = @(Import-Csv $tmpCsv)
        Remove-Item $tmpCsv -Force -ErrorAction SilentlyContinue
    }
    return $rows
}

function Test-IsVddRow($Row) {
    return (($Row.Adapter -match 'Virtual Display Driver|MttVDD' -or $Row.'Monitor Name' -match 'VDD by MTT' -or $Row.'Short Monitor ID' -eq 'MTT1337') -and
        $Row.Adapter -notmatch 'GameViewer')
}

function Find-VddName {
    param([int]$Attempts = 20)
    for ($i = 0; $i -lt $Attempts; $i++) {
        Start-Sleep -Milliseconds 500
        $vRow = @(Get-MonitorRows) | Where-Object { Test-IsVddRow $_ } | Select-Object -First 1
        if ($vRow -and $vRow.Name) { return $vRow.Name }
    }
    return ""
}

function Stop-RemoteAhkHelper {
    Get-CimInstance Win32_Process -Filter "Name like 'AutoHotkey%.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*right-click-helper.ahk*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Start-RemoteAhkHelper {
    if (-not $cfg.ahkScript -or -not (Test-Path $cfg.ahkScript)) { return }
    $ahkExe = Get-ChildItem 'C:\Program Files\AutoHotkey', "$env:LOCALAPPDATA\Programs\AutoHotkey" -Filter 'AutoHotkey*.exe' -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^AutoHotkey(64|32)?\.exe$' } | Select-Object -First 1
    if ($ahkExe) {
        Start-Process -FilePath $ahkExe.FullName -ArgumentList "`"$($cfg.ahkScript)`""
    }
}

function Invoke-PrivacyOn {
    $targetW = if ($Width -gt 0) { $Width } else { [int]$cfg.width }
    $targetH = if ($Height -gt 0) { $Height } else { [int]$cfg.height }
    $targetS = if ($Scale -gt 0) { $Scale } else { [int]$cfg.scale }

    Write-PrivacyLog "Privacy on (target ${targetW}x${targetH}, scale $targetS)"
    if (Test-Path $stopFlag) { Remove-Item $stopFlag -Force -ErrorAction SilentlyContinue }
    if ($cfg.vddPnpId) {
        & pnputil /enable-device "$($cfg.vddPnpId)" | Out-Null
        Write-PrivacyLog "pnputil /enable-device exit $LASTEXITCODE"
    }

    $targetVdd = Find-VddName
    if (-not $targetVdd) {
        $targetVdd = $cfg.fallbackVdd
        Write-PrivacyLog "VDD not detected; using fallback $targetVdd" 'WARN'
    } else {
        Write-PrivacyLog "VDD detected as $targetVdd"
    }

    & $mmExe /enable $targetVdd | Out-Null
    Start-Sleep -Milliseconds 400
    & $mmExe /SetMonitors "Name=$targetVdd Width=$targetW Height=$targetH DisplayFrequency=60" | Out-Null
    Start-Sleep -Milliseconds 400
    & $mmExe /SetPrimary $targetVdd | Out-Null
    Start-Sleep -Milliseconds 400
    if ($targetS -gt 0) {
        & $mmExe /SetScale $targetVdd $targetS | Out-Null
        Start-Sleep -Milliseconds 400
    }

    $vRow = @(Get-MonitorRows) | Where-Object { $_.Name -eq $targetVdd } | Select-Object -First 1
    $vddActive = [bool]($vRow -and $vRow.Active -eq 'Yes')
    if ($vddActive -and $physList.Count -gt 0) {
        & $mmExe /disable @physList | Out-Null
        Write-PrivacyLog "Physical monitors disabled: $($physList -join ', ')"
    } else {
        Write-PrivacyLog "VDD active=$vddActive; physical monitors left enabled" 'WARN'
    }

    Start-RemoteAhkHelper

    $selfPath = $PSCommandPath
    Start-Process -FilePath 'powershell.exe' -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$selfPath`" -Action watchdog -ConfigPath `"$ConfigPath`"" -WindowStyle Hidden
}

function Invoke-PrivacyOff {
    param([switch]$RestartSunshine)

    Write-PrivacyLog "Privacy off (restart Sunshine: $([bool]$RestartSunshine))"
    [System.IO.File]::WriteAllText($stopFlag, "", $utf8NoBom)
    Stop-RemoteAhkHelper

    if ($cfg.vddPnpId) {
        & pnputil /disable-device "$($cfg.vddPnpId)" | Out-Null
        Write-PrivacyLog "pnputil /disable-device exit $LASTEXITCODE"
        Start-Sleep -Seconds 2
    } elseif ($cfg.fallbackVdd) {
        & $mmExe /disable $cfg.fallbackVdd | Out-Null
        Start-Sleep -Seconds 2
    }

    & DisplaySwitch.exe /extend | Out-Null
    Start-Sleep -Seconds 2

    if ($cfg.normalCfg -and (Test-Path $cfg.normalCfg)) {
        & $mmExe /LoadConfig "$($cfg.normalCfg)" | Out-Null
    } elseif ($physList.Count -gt 0) {
        & $mmExe /enable @physList | Out-Null
        if ($cfg.primaryPhys) {
            Start-Sleep -Milliseconds 500
            & $mmExe /SetPrimary $cfg.primaryPhys | Out-Null
        }
    }

    if ($RestartSunshine) {
        Write-PrivacyLog "Restarting SunshineService"
        Restart-Service 'SunshineService' -Force -ErrorAction SilentlyContinue
    }
    Write-PrivacyLog "Privacy off finished"
}

function Read-LogTailFromOffset([string]$path, [ref]$offset) {
    if (-not (Test-Path $path)) { return "" }
    $fs = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        if ($fs.Length -lt $offset.Value) { $offset.Value = 0 }
        if ($fs.Length -eq $offset.Value) { return "" }
        $fs.Seek($offset.Value, [System.IO.SeekOrigin]::Begin) | Out-Null
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        $text = $sr.ReadToEnd()
        $offset.Value = $fs.Position
        return $text
    } finally {
        $fs.Close()
    }
}

function Invoke-PrivacyWatchdog {
    if (Test-Path $pidFile) {
        $oldPid = (Get-Content $pidFile -Raw).Trim()
        if ($oldPid -and $oldPid -ne $PID) {
            Stop-Process -Id ([int]$oldPid) -Force -ErrorAction SilentlyContinue
        }
    }
    Set-Content -Path $pidFile -Value $PID -Encoding ASCII

    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class RestoreHotkey {
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vKey);
    public static bool IsPressed() {
        return ((GetAsyncKeyState(0x11) & 0x8000) != 0) &&
               ((GetAsyncKeyState(0x12) & 0x8000) != 0) &&
               ((GetAsyncKeyState(0x10) & 0x8000) != 0) &&
               ((GetAsyncKeyState(0x52) & 0x8000) != 0);
    }
}
'@ -ErrorAction SilentlyContinue

    $logPath = $cfg.sunshineLog
    $graceSec = if ($cfg.graceSeconds -gt 0) { [int]$cfg.graceSeconds } else { 3 }
    $graceTicks = $graceSec * 4

    [long]$offset = 0
    if ($logPath -and (Test-Path $logPath)) { $offset = (Get-Item $logPath).Length }

    Write-PrivacyLog "Watchdog started (grace ${graceSec}s, log $logPath)"
    $tick = 0
    while (-not (Test-Path $stopFlag)) {
        Start-Sleep -Milliseconds 250
        if (Test-Path $stopFlag) { break }
        if ([RestoreHotkey]::IsPressed()) {
            Write-PrivacyLog "Restore hotkey pressed"
            Invoke-WithPrivacyLock { Invoke-PrivacyOff -RestartSunshine }
            break
        }
        $tick++
        if ($tick -lt 8) { continue }
        $tick = 0
        $chunk = Read-LogTailFromOffset $logPath ([ref]$offset)
        if ($chunk -match 'CLIENT DISCONNECTED|Ping Timeout|Async encoder teardown complete') {
            Write-PrivacyLog "Disconnect detected; waiting ${graceSec}s for reconnect"
            $reconnected = $false
            $stopAfter = $false
            for ($i = 0; $i -lt $graceTicks; $i++) {
                Start-Sleep -Milliseconds 250
                if (Test-Path $stopFlag) { $reconnected = $true; break }
                if ([RestoreHotkey]::IsPressed()) {
                    Write-PrivacyLog "Restore hotkey pressed during grace period"
                    Invoke-WithPrivacyLock { Invoke-PrivacyOff -RestartSunshine }
                    $reconnected = $true
                    $stopAfter = $true
                    break
                }
                if (($i % 4) -eq 3) {
                    $more = Read-LogTailFromOffset $logPath ([ref]$offset)
                    if ($more -match 'Desktop resolution|Creating encoder|CLIENT CONNECTED') {
                        Write-PrivacyLog "Reconnect detected; restore cancelled"
                        $reconnected = $true; break
                    }
                }
            }
            if ($stopAfter) { break }
            if (-not $reconnected -and -not (Test-Path $stopFlag)) {
                Write-PrivacyLog "No reconnect within grace period"
                Invoke-WithPrivacyLock {
                    # Sunshine undo may have restored while we waited for the lock.
                    if (Test-Path $stopFlag) { Write-PrivacyLog "Already restored by another trigger; skipping" }
                    else { Invoke-PrivacyOff -RestartSunshine }
                }
                break
            }
        }
    }
    Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
    Write-PrivacyLog "Watchdog exited"
}

try {
    switch ($Action) {
        "on"       { Invoke-WithPrivacyLock { Invoke-PrivacyOn } }
        "off"      { Invoke-WithPrivacyLock { Invoke-PrivacyOff } }
        "watchdog" { Invoke-PrivacyWatchdog }
    }
} catch {
    Write-PrivacyLog "Unhandled error: $($_.Exception.Message)" 'ERROR'
}
