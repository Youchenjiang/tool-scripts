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
if (-not (Test-Path $ConfigPath)) { exit 1 }

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$cfg = [System.IO.File]::ReadAllText($ConfigPath, $utf8NoBom) | ConvertFrom-Json

$toolsDir   = Split-Path -Parent $ConfigPath
$stopFlag   = Join-Path $toolsDir "privacy-watchdog.stop"
$pidFile    = Join-Path $toolsDir "privacy-watchdog.pid"
$mmExe      = $cfg.mmExe
$physList   = @($cfg.physList)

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

    if (Test-Path $stopFlag) { Remove-Item $stopFlag -Force -ErrorAction SilentlyContinue }
    if ($cfg.vddPnpId) { & pnputil /enable-device "$($cfg.vddPnpId)" | Out-Null }

    $tmpCsv = Join-Path $env:TEMP "mm_vdd_find_$PID.csv"
    $targetVdd = ""
    for ($i = 0; $i -lt 20; $i++) {
        Start-Sleep -Milliseconds 500
        & $mmExe /scomma $tmpCsv | Out-Null
        if (Test-Path $tmpCsv) {
            $rows = Import-Csv $tmpCsv
            $vRow = $rows | Where-Object {
                ($_.Adapter -match 'Virtual Display Driver|MttVDD' -or $_.'Monitor Name' -match 'VDD by MTT' -or $_.'Short Monitor ID' -eq 'MTT1337') -and
                $_.Adapter -notmatch 'GameViewer'
            } | Select-Object -First 1
            if ($vRow -and $vRow.Name) {
                $targetVdd = $vRow.Name
                break
            }
        }
    }
    Remove-Item $tmpCsv -Force -ErrorAction SilentlyContinue
    if (-not $targetVdd) { $targetVdd = $cfg.fallbackVdd }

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

    & $mmExe /scomma $tmpCsv | Out-Null
    $vddActive = $false
    if (Test-Path $tmpCsv) {
        $rows = Import-Csv $tmpCsv
        $vRow = $rows | Where-Object { $_.Name -eq $targetVdd } | Select-Object -First 1
        if ($vRow -and $vRow.Active -eq 'Yes') { $vddActive = $true }
        Remove-Item $tmpCsv -Force -ErrorAction SilentlyContinue
    }
    if ($vddActive -and $physList.Count -gt 0) {
        & $mmExe /disable @physList | Out-Null
    }

    Start-RemoteAhkHelper

    $selfPath = $PSCommandPath
    Start-Process -FilePath 'powershell.exe' -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$selfPath`" -Action watchdog -ConfigPath `"$ConfigPath`"" -WindowStyle Hidden
}

function Invoke-PrivacyOff {
    param([switch]$RestartSunshine)

    [System.IO.File]::WriteAllText($stopFlag, "", $utf8NoBom)
    Stop-RemoteAhkHelper

    if ($cfg.vddPnpId) {
        & pnputil /disable-device "$($cfg.vddPnpId)" | Out-Null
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
        Restart-Service 'SunshineService' -Force -ErrorAction SilentlyContinue
    }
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

    $tick = 0
    while (-not (Test-Path $stopFlag)) {
        Start-Sleep -Milliseconds 250
        if (Test-Path $stopFlag) { break }
        if ([RestoreHotkey]::IsPressed()) {
            Invoke-PrivacyOff -RestartSunshine
            break
        }
        $tick++
        if ($tick -lt 8) { continue }
        $tick = 0
        $chunk = Read-LogTailFromOffset $logPath ([ref]$offset)
        if ($chunk -match 'CLIENT DISCONNECTED|Ping Timeout|Async encoder teardown complete') {
            $reconnected = $false
            $stopAfter = $false
            for ($i = 0; $i -lt $graceTicks; $i++) {
                Start-Sleep -Milliseconds 250
                if (Test-Path $stopFlag) { $reconnected = $true; break }
                if ([RestoreHotkey]::IsPressed()) {
                    Invoke-PrivacyOff -RestartSunshine
                    $reconnected = $true
                    $stopAfter = $true
                    break
                }
                if (($i % 4) -eq 3) {
                    $more = Read-LogTailFromOffset $logPath ([ref]$offset)
                    if ($more -match 'Desktop resolution|Creating encoder|CLIENT CONNECTED') {
                        $reconnected = $true; break
                    }
                }
            }
            if ($stopAfter) { break }
            if (-not $reconnected -and -not (Test-Path $stopFlag)) {
                Invoke-PrivacyOff -RestartSunshine
                break
            }
        }
    }
    Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
}

switch ($Action) {
    "on"       { Invoke-PrivacyOn }
    "off"      { Invoke-PrivacyOff }
    "watchdog" { Invoke-PrivacyWatchdog }
}
