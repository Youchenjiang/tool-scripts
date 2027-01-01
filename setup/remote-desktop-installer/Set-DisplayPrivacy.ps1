# ==============================================================================
# Remote Desktop Display Privacy Controller
# Manages VDD enable/disable, physical monitor toggle, AHK helper, and watchdog.
# ==============================================================================
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("on", "off", "off-restore", "restore", "restore-hotkey", "watchdog", "save-layout")]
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
$actionClock = [System.Diagnostics.Stopwatch]::StartNew()
$toolsDir  = Split-Path -Parent $ConfigPath
$logFile   = Join-Path $toolsDir "privacy-ctl.log"

# Append one line to privacy-ctl.log (rotated to .1 above 1 MB). Each line carries
# the seconds elapsed since this invocation started, so slow steps stand out.
# Never throws: logging must not interrupt a display restore.
function Write-PrivacyLog {
    param([string]$Message, [string]$Level = 'INFO')
    try {
        if ((Test-Path $logFile) -and ((Get-Item $logFile).Length -gt 1MB)) {
            Move-Item -Path $logFile -Destination "$logFile.1" -Force -ErrorAction SilentlyContinue
        }
        $line = "{0} [{1}] [{2}] +{3:N2}s {4} {5}`r`n" -f (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss.fffzzz'), $PID, $Action, $actionClock.Elapsed.TotalSeconds, $Level, $Message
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

$stateFile  = Join-Path $toolsDir "privacy-state.json"
# Written by privacy-on before it waits for the lock: a background undo restore
# that is still running stops early instead of making the reconnect wait for it.
$onPendingFile = Join-Path $toolsDir "privacy-on.pending"
$mmExe      = $cfg.mmExe
$physList   = @($cfg.physList)
$primaryPhysId = [string]$cfg.primaryPhysId
# Which physical monitors privacy-on turns off:
#   all  - every active physical monitor (default; also for configs without physMode)
#   only - only the monitors in physIds (Monitor IDs; legacy physList names if physIds is empty)
#   keep - every active physical monitor except those in physIds
$physMode = if ($cfg.physMode) { ([string]$cfg.physMode).ToLowerInvariant() } else { 'all' }
$physIds  = @($cfg.physIds | Where-Object { $_ })
# How the VDD is switched off after a session:
#   detach - remove it from the desktop with MultiMonitorTool; the device stays
#            enabled, so the next connection re-attaches it in about a second (default)
#   device - disable the whole device with pnputil (slower: Windows needs several
#            seconds to start it again, but the VDD disappears from the system)
$vddOff = if ($cfg.vddOff -eq 'device') { 'device' } else { 'detach' }

# One machine-wide lock so on/off/watchdog restores never interleave
# (e.g. Sunshine undo racing the watchdog, or two restore hotkey paths at once).
$lockName = 'Global\RemoteDesktopPrivacyCtl'
# Held by a running watchdog. The Start-menu shortcut hotkey (restore-hotkey)
# defers to it, because shortcut hotkeys also fire on keys a remote client
# injects, while the watchdog only accepts a physical keyboard.
$watchdogMutexName = 'Global\RemoteDesktopPrivacyWatchdog'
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

# Set by Invoke-PrivacyOff; the restart itself runs after the lock is released.
$script:sunshineRestartPending = $false

$script:restoreLogOffset = -1
$script:reapplyTarget = @(0, 0, 0)
function Test-ReconnectDuringRestore {
    if ($script:restoreLogOffset -lt 0 -or -not $cfg.sunshineLog) { return $false }
    [long]$off = $script:restoreLogOffset
    $read = Read-LogTailFromOffset $cfg.sunshineLog ([ref]$off)
    if ($read.Reset) { return $false }
    return ($read.Text -match 'CLIENT CONNECTED|New streaming session started')
}

function Invoke-WithPrivacyLock([scriptblock]$Body) {
    Enter-PrivacyLock
    try { & $Body } finally { Exit-PrivacyLock }
    # Stopping Sunshine can make it run its undo command (privacy-off), which waits
    # for this lock; restarting while holding it would stall until the lock timeout.
    if ($script:sunshineRestartPending) {
        $script:sunshineRestartPending = $false
        # The restore closed the session; if one is active again, a client reconnected
        # while we waited and restarting now would drop that fresh session.
        $now = Read-PrivacyState
        if ($now -and $now.active) {
            Write-PrivacyLog "New session $($now.sessionId) is active; Sunshine restart skipped"
        } elseif (Test-ReconnectDuringRestore) {
            # The client resumed the paused session, which runs no privacy-on;
            # restarting would cut it off. Switch the displays back for it instead.
            Write-PrivacyLog "A client reconnected during the restore; Sunshine restart skipped, privacy applied again"
            $t = @($script:reapplyTarget)
            Invoke-WithPrivacyLock { Invoke-PrivacyOn $t[0] $t[1] $t[2] }
        } else {
            Invoke-SunshineRestart
        }
    }
}

# privacy-state.json replaces the old stop flag and PID file. A watchdog only
# serves the session it was started for and exits by itself once that session
# is closed or replaced, so no process ever has to be killed by PID.
function New-PrivacyState {
    return [pscustomobject]@{ active = $false; sessionId = ''; since = ''; sunshinePid = 0; sunshineStartUtc = ''; logOffset = 0; disabledPhys = @(); lastRestoreUtc = ''; lastRestoreBy = ''; pendingApply = $false }
}

# Returns the state, a fresh inactive state when the file does not exist, or
# $null when the file exists but cannot be read right now.
function Read-PrivacyState {
    if (-not (Test-Path $stateFile)) { return New-PrivacyState }
    for ($i = 0; $i -lt 3; $i++) {
        try {
            $s = [System.IO.File]::ReadAllText($stateFile, $utf8NoBom) | ConvertFrom-Json
            if ($s) { return $s }
        } catch { }
        Start-Sleep -Milliseconds 50
    }
    return $null
}

# Atomic replace; retried because a watchdog may be reading the file at that moment.
function Write-PrivacyState($State) {
    $tmp = "$stateFile.$PID.tmp"
    $err = $null
    for ($i = 0; $i -lt 5; $i++) {
        try {
            [System.IO.File]::WriteAllText($tmp, ($State | ConvertTo-Json -Depth 3), $utf8NoBom)
            # PowerShell turns $null into '' for .NET string parameters, which File.Replace
            # rejects as a backup path; NullString passes a real null (= no backup).
            if (Test-Path $stateFile) { [System.IO.File]::Replace($tmp, $stateFile, [System.Management.Automation.Language.NullString]::Value) }
            else { [System.IO.File]::Move($tmp, $stateFile) }
            return
        } catch {
            $err = $_.Exception.Message
            Start-Sleep -Milliseconds 100
        }
    }
    Write-PrivacyLog "Failed to write state: $err" 'ERROR'
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
}

function Get-SunshineProcess {
    return Get-Process -Name 'sunshine' -ErrorAction SilentlyContinue | Select-Object -First 1
}

function Get-ProcessStartUtc($Proc) {
    try { return $Proc.StartTime.ToUniversalTime().ToString('o') } catch { return '' }
}

# The sunshine.exe instance that served the session is still the one running.
function Test-SunshineAlive([int]$ProcId, [string]$StartUtc) {
    $p = Get-Process -Id $ProcId -ErrorAction SilentlyContinue
    if (-not $p -or $p.ProcessName -ne 'sunshine') { return $false }
    if ($StartUtc) {
        $now = Get-ProcessStartUtc $p
        if ($now -and $now -ne $StartUtc) { return $false }
    }
    return $true
}

function Open-PrivacySession {
    $prev = Read-PrivacyState
    if (-not $prev) { $prev = New-PrivacyState }
    $sun = Get-SunshineProcess
    $s = [pscustomobject]@{
        active           = $true
        sessionId        = [guid]::NewGuid().ToString()
        since            = (Get-Date).ToString('o')
        sunshinePid      = $(if ($sun) { $sun.Id } else { 0 })
        sunshineStartUtc = $(if ($sun) { Get-ProcessStartUtc $sun } else { '' })
        # Sunshine log length when the session opened: the watchdog starts reading
        # here, so a disconnect logged while privacy-on is still running is not missed.
        logOffset        = $(if ($cfg.sunshineLog -and (Test-Path $cfg.sunshineLog)) { [long](Get-Item $cfg.sunshineLog).Length } else { 0 })
        disabledPhys     = @()
        lastRestoreUtc   = $prev.lastRestoreUtc
        lastRestoreBy    = $prev.lastRestoreBy
        pendingApply     = $false
    }
    Write-PrivacyState $s
    Write-PrivacyLog "Session $($s.sessionId) opened (sunshine pid $($s.sunshinePid))"
    return $s
}

# Marks the session closed and returns the state as it was before closing.
function Close-PrivacySession([string]$By) {
    $prev = Read-PrivacyState
    if (-not $prev) { $prev = New-PrivacyState }
    $s = [pscustomobject]@{
        active           = $false
        sessionId        = $prev.sessionId
        since            = $prev.since
        sunshinePid      = $prev.sunshinePid
        sunshineStartUtc = $prev.sunshineStartUtc
        logOffset        = $prev.logOffset
        disabledPhys     = @($prev.disabledPhys | Where-Object { $_ })
        lastRestoreUtc   = (Get-Date).ToUniversalTime().ToString('o')
        lastRestoreBy    = $By
        # Kept so the restore knows the displays were never switched.
        pendingApply     = [bool]$prev.pendingApply
    }
    Write-PrivacyState $s
    return $prev
}

# Remember which physical monitors this session turned off, so the restore turns
# exactly those back on (plus the configured physList).
function Set-SessionDisabledPhysical([string[]]$Names) {
    $s = Read-PrivacyState
    if (-not $s) { return }
    $s | Add-Member -NotePropertyName disabledPhys -NotePropertyValue @($Names) -Force
    Write-PrivacyState $s
}

# Physical monitors a restore must enable: whatever the last session recorded as
# disabled (Monitor IDs) plus the legacy physList names from older configs.
function Get-RecordedDisabledPhysical {
    $s = Read-PrivacyState
    if ($s) { return @($s.disabledPhys | Where-Object { $_ }) }
    return @()
}

# Monitors that must be on after a restore. In all/keep mode local use means every
# connected physical monitor is on, so they are all required -- a monitor that was
# already off when the session started (or that a stale monitors-normal.cfg turns
# off) is brought back too. In only mode just the monitors the session turned off.
# A display switch deferred because the session was locked (see Invoke-PrivacyOn).
function Set-SessionPending([bool]$Pending, [int]$W = 0, [int]$H = 0, [int]$S = 0) {
    $st = Read-PrivacyState
    if (-not $st) { return }
    $st | Add-Member -NotePropertyName pendingApply -NotePropertyValue $Pending -Force
    $st | Add-Member -NotePropertyName pendingWidth -NotePropertyValue $W -Force
    $st | Add-Member -NotePropertyName pendingHeight -NotePropertyValue $H -Force
    $st | Add-Member -NotePropertyName pendingScale -NotePropertyValue $S -Force
    Write-PrivacyState $st
}

# LogonUI runs while the session is locked (or at the sign-in screen). Windows
# lets only the process on the current input desktop change display settings,
# so nothing can be switched until the user signs in.
function Test-SessionLocked {
    return [bool](Get-Process -Name 'LogonUI' -ErrorAction SilentlyContinue)
}

function Get-RestoreRequired {
    $req = @(Get-RecordedDisabledPhysical)
    if ($physMode -ne 'only') {
        $req += @(Get-MonitorRows | Where-Object { -not (Test-IsVirtualRow $_) -and $_.Disconnected -ne 'Yes' } |
            ForEach-Object { Get-MonitorKey $_ })
    }
    return @($req | Where-Object { $_ } | Select-Object -Unique)
}

# True only when the state is readable and no longer belongs to $SessionId.
function Test-SessionClosed([string]$SessionId) {
    $s = Read-PrivacyState
    if (-not $s) { return $false }
    return (-not $s.active -or $s.sessionId -ne $SessionId)
}

function Remove-LegacyPrivacyFiles {
    foreach ($name in @("privacy-watchdog.stop", "privacy-watchdog.pid")) {
        $f = Join-Path $toolsDir $name
        if (Test-Path $f) {
            Remove-Item $f -Force -ErrorAction SilentlyContinue
            Write-PrivacyLog "Removed legacy file $name"
        }
    }
}

# Snapshot of every monitor MultiMonitorTool knows about (one CSV row each).
function Get-MonitorRows {
    $tmpCsv = Join-Path $env:TEMP ("mm_rows_{0}_{1}.csv" -f $PID, [guid]::NewGuid().ToString('N'))
    $rows = @()
    try {
        & $mmExe /scomma $tmpCsv | Out-Null
        if (Test-Path $tmpCsv) { $rows = @(Import-Csv $tmpCsv) }
    } catch {
        Write-PrivacyLog "Monitor query failed: $($_.Exception.Message)" 'ERROR'
    }
    Remove-Item $tmpCsv -Force -ErrorAction SilentlyContinue
    return $rows
}

function Test-IsVddRow($Row) {
    return (($Row.Adapter -match 'Virtual Display Driver|MttVDD' -or $Row.'Monitor Name' -match 'VDD by MTT' -or $Row.'Short Monitor ID' -eq 'MTT1337') -and
        $Row.Adapter -notmatch 'GameViewer')
}

# Any virtual display (ours or third-party). "Physical" means not virtual, judged by
# adapter/monitor name rather than \\.\DISPLAYn numbers, which can shift.
function Test-IsVirtualRow($Row) {
    return (($Row.Adapter -match 'Virtual|MttVDD|VDD|IddSample|GameViewer') -or ($Row.'Monitor Name' -match 'Virtual|MttVDD|VDD|IddSample'))
}

# Stable identity of a monitor. \\.\DISPLAYn names can change (the VDD gets a new
# one on every enable); the EDID-based Monitor ID does not, and MultiMonitorTool
# accepts it in every command. Falls back to the name when no ID is reported.
function Get-MonitorKey($Row) {
    if ($Row.'Monitor ID') { return [string]$Row.'Monitor ID' }
    return [string]$Row.Name
}

function Select-PhysicalToDisable([object[]]$Rows) {
    $active = @($Rows | Where-Object { -not (Test-IsVirtualRow $_) -and $_.Active -eq 'Yes' })
    switch ($physMode) {
        'only' {
            if ($physIds.Count -gt 0) { return @($active | Where-Object { $physIds -contains $_.'Monitor ID' }) }
            return @($active | Where-Object { $physList -contains $_.Name })
        }
        'keep' { return @($active | Where-Object { $physIds -notcontains $_.'Monitor ID' }) }
        default { return $active }
    }
}

function Get-ActivePhysicalRows {
    return @(Get-MonitorRows | Where-Object { -not (Test-IsVirtualRow $_) -and $_.Active -eq 'Yes' })
}

function Find-VddRow {
    param([int]$Attempts = 20)
    for ($i = 0; $i -lt $Attempts; $i++) {
        Start-Sleep -Milliseconds 500
        $vRow = @(Get-MonitorRows) | Where-Object { Test-IsVddRow $_ } | Select-Object -First 1
        if ($vRow -and $vRow.Name) { return $vRow }
    }
    return $null
}

function Test-RowResolution($Row, [int]$W, [int]$H) {
    $n = [regex]::Matches([string]$Row.Resolution, '\d+')
    return ($n.Count -ge 2 -and [int]$n[0].Value -eq $W -and [int]$n[1].Value -eq $H)
}

function Stop-RemoteAhkHelper {
    # The CIM query (needed for command lines) is slow; skip it when no AutoHotkey runs.
    if (-not (Get-Process -Name 'AutoHotkey*' -ErrorAction SilentlyContinue)) { return }
    Get-CimInstance Win32_Process -Filter "Name like 'AutoHotkey%.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*right-click-helper.ahk*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Start-RemoteAhkHelper {
    if (-not $cfg.ahkScript -or -not (Test-Path $cfg.ahkScript)) { return }
    # Check the standard v2 install locations before falling back to a recursive search.
    $ahkExe = @(
        'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe',
        'C:\Program Files\AutoHotkey\v2\AutoHotkey.exe',
        "$env:LOCALAPPDATA\Programs\AutoHotkey\v2\AutoHotkey64.exe",
        "$env:LOCALAPPDATA\Programs\AutoHotkey\v2\AutoHotkey.exe"
    ) | Where-Object { Test-Path $_ } | ForEach-Object { Get-Item $_ } | Select-Object -First 1
    if (-not $ahkExe) {
        $ahkExe = Get-ChildItem 'C:\Program Files\AutoHotkey', "$env:LOCALAPPDATA\Programs\AutoHotkey" -Filter 'AutoHotkey*.exe' -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^AutoHotkey(64|32)?\.exe$' } | Select-Object -First 1
    }
    if ($ahkExe) {
        Start-Process -FilePath $ahkExe.FullName -ArgumentList "`"$($cfg.ahkScript)`""
    }
}

# Drop virtual displays (the VDD or other indirect displays) from a saved
# MultiMonitorTool config and renumber the [MonitorN] sections, so LoadConfig never
# re-attaches the VDD. Returns how many sections were removed.
function Remove-VirtualFromLayoutFile([string]$Path, [string[]]$VirtualKeys) {
    $prefix = New-Object System.Collections.Generic.List[string]
    $sections = New-Object System.Collections.Generic.List[object]
    $cur = $null
    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        if ($line -match '^\[(.+)\]\s*$') {
            $cur = @{ Header = $Matches[1]; Lines = (New-Object System.Collections.Generic.List[string]) }
            $sections.Add($cur)
        } elseif ($cur) {
            $cur.Lines.Add($line)
        } else {
            $prefix.Add($line)
        }
    }
    $out = New-Object System.Collections.Generic.List[string]
    $out.AddRange($prefix)
    $n = 0
    $removed = 0
    foreach ($s in $sections) {
        if ($s.Header -match '^Monitor\d+$') {
            $id = ''; $name = ''
            foreach ($l in $s.Lines) {
                if ($l -match '^MonitorID=(.*)$') { $id = $Matches[1].Trim() }
                elseif ($l -match '^Name=(.*)$') { $name = $Matches[1].Trim() }
            }
            if ($id -match 'MTT1337' -or ($id -and $VirtualKeys -contains $id) -or ($name -and $VirtualKeys -contains $name)) {
                $removed++
                continue
            }
            $out.Add("[Monitor$n]")
            $n++
        } else {
            $out.Add("[$($s.Header)]")
        }
        $out.AddRange($s.Lines)
    }
    [System.IO.File]::WriteAllLines($Path, $out)
    return $removed
}

# Save the current layout as monitors-normal.cfg, the layout restores replay.
# Requires every connected physical monitor on and a physical primary (positions
# cannot be validated, which is why this no longer runs on every connection).
function Save-NormalLayout([string]$Reason) {
    if (-not $cfg.normalCfg) { return $false }
    $rows = @(Get-MonitorRows)
    $connected = @($rows | Where-Object { -not (Test-IsVirtualRow $_) -and $_.Disconnected -ne 'Yes' })
    $phys = @($connected | Where-Object { $_.Active -eq 'Yes' })
    $physPrimary = @($phys | Where-Object { $_.Primary -eq 'Yes' })
    if ($phys.Count -eq 0 -or $phys.Count -lt $connected.Count -or $physPrimary.Count -eq 0) {
        Write-PrivacyLog "Layout not saved ($Reason): physical active $($phys.Count)/$($connected.Count), physical primary $($physPrimary.Count)" 'WARN'
        return $false
    }
    $virtualKeys = @($rows | Where-Object { Test-IsVirtualRow $_ } | ForEach-Object { Get-MonitorKey $_; $_.Name })
    $tmp = "$($cfg.normalCfg).tmp"
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    Invoke-Safely "SaveConfig" { & $mmExe /SaveConfig $tmp | Out-Null }
    if (-not ((Test-Path $tmp) -and ((Get-Item $tmp).Length -gt 0))) {
        Remove-Item $tmp -Force -ErrorAction SilentlyContinue
        Write-PrivacyLog "Layout snapshot failed; keeping previous $($cfg.normalCfg)" 'WARN'
        return $false
    }
    $removed = 0
    try { $removed = Remove-VirtualFromLayoutFile $tmp $virtualKeys } catch {
        Write-PrivacyLog "Could not strip virtual displays from layout: $($_.Exception.Message)" 'WARN'
    }
    Move-Item -Path $tmp -Destination $cfg.normalCfg -Force
    Write-PrivacyLog "Saved current layout to $($cfg.normalCfg) ($Reason; $($phys.Count) physical, $removed virtual removed)"
    return $true
}

# Monitor IDs that are switched on (Width > 0) in a saved layout file.
function Get-LayoutFileMonitorIds([string]$Path) {
    $ids = @()
    $id = $null
    $w = 0
    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        if ($line -match '^\[') {
            if ($id -and $w -gt 0) { $ids += $id }
            $id = $null
            $w = 0
        } elseif ($line -match '^MonitorID=(.*)$') {
            $id = $Matches[1].Trim()
        } elseif ($line -match '^Width=(\d+)') {
            $w = [int]$Matches[1]
        }
    }
    if ($id -and $w -gt 0) { $ids += $id }
    return $ids
}

# Called by privacy-on before it touches any display. Keeps the saved layout as
# long as the same physical monitors are connected, so a layout that drifted once
# is never promoted to "normal"; saves automatically only when monitors were added,
# removed or replaced. Use -Action save-layout after rearranging monitors.
function Save-NormalLayoutIfMonitorsChanged {
    if (-not $cfg.normalCfg) { return }
    if (Test-Path $cfg.normalCfg) {
        $rows = @(Get-MonitorRows)
        $virtualKeys = @($rows | Where-Object { Test-IsVirtualRow $_ } | ForEach-Object { Get-MonitorKey $_ })
        $now = @($rows | Where-Object { -not (Test-IsVirtualRow $_) -and $_.Disconnected -ne 'Yes' } |
            ForEach-Object { Get-MonitorKey $_ } | Sort-Object -Unique)
        $saved = @(Get-LayoutFileMonitorIds $cfg.normalCfg |
            Where-Object { $_ -notmatch 'MTT1337' -and $virtualKeys -notcontains $_ } | Sort-Object -Unique)
        if (($now -join '|') -eq ($saved -join '|')) {
            Write-PrivacyLog "Monitor set unchanged; keeping saved layout"
            return
        }
        Write-PrivacyLog "Monitor set changed (saved: $($saved.Count), connected: $($now.Count))"
    }
    Save-NormalLayout 'monitor set changed' | Out-Null
}

# Run the watchdog from Task Scheduler so it lives outside Sunshine's process
# tree: it must survive Sunshine stopping or crashing, and be able to restart
# the service without being terminated along with it. The task is registered
# by install.ps1 with MultipleInstances=Parallel; an older watchdog exits by
# itself when its session is closed or replaced. Older installs without
# the task fall back to a child process (previous behaviour).
$watchdogTask = 'RemoteDesktop-PrivacyWatchdog'

# privacy-watchdog.ps1 (before 2026-12-07) read the hotkey with GetAsyncKeyState,
# so keys a client injects fired it too, and it then ran privacy-off.bat. One
# started before the upgrade keeps running until its stop flag appears, and the
# upgrade removes that flag. Stop it and retire the script.
function Stop-LegacyWatchdog {
    try {
        Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction Stop |
            Where-Object { $_.CommandLine -match 'privacy-watchdog\.ps1' } |
            ForEach-Object {
                Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
                Write-PrivacyLog "Stopped legacy watchdog (pid $($_.ProcessId))" 'WARN'
            }
    } catch { }
    $legacy = Join-Path $toolsDir "privacy-watchdog.ps1"
    if (Test-Path $legacy) {
        Move-Item $legacy "$legacy.retired" -Force -ErrorAction SilentlyContinue
        Write-PrivacyLog "Retired legacy privacy-watchdog.ps1"
    }
}

function Start-PrivacyWatchdog {
    & schtasks.exe /run /tn $watchdogTask 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-PrivacyLog "Watchdog started via scheduled task $watchdogTask"
        return
    }
    Write-PrivacyLog "Scheduled task $watchdogTask unavailable (exit $LASTEXITCODE); starting watchdog as a child process" 'WARN'
    $selfPath = $PSCommandPath
    Start-Process -FilePath 'powershell.exe' -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$selfPath`" -Action watchdog -ConfigPath `"$ConfigPath`"" -WindowStyle Hidden
}

# Turns off the physical monitors chosen by physMode (default: every active
# physical monitor, including ones attached after setup) and records them by
# Monitor ID for the restore. Returns $true when it turned any off.
function Disable-SessionPhysical([object[]]$Rows) {
    $physRows = @(Select-PhysicalToDisable $Rows)
    $toDisable = @($physRows | ForEach-Object { Get-MonitorKey $_ } | Where-Object { $_ } | Select-Object -Unique)
    if ($toDisable.Count -eq 0) { return $false }
    Set-SessionDisabledPhysical $toDisable
    & $mmExe /disable @toDisable | Out-Null
    Write-PrivacyLog "Physical monitors disabled ($physMode): $(($physRows | ForEach-Object { $_.Name }) -join ', ')"
    return $true
}

# $W/$H/$S override the -Width/-Height/-Scale arguments (used when privacy is
# applied again for a client that reconnected during a restore).
function Invoke-PrivacyOn([int]$W = 0, [int]$H = 0, [int]$S = 0) {
    $targetW = if ($W -gt 0) { $W } elseif ($Width -gt 0) { $Width } else { [int]$cfg.width }
    $targetH = if ($H -gt 0) { $H } elseif ($Height -gt 0) { $Height } else { [int]$cfg.height }
    $targetS = if ($S -gt 0) { $S } elseif ($Scale -gt 0) { $Scale } else { [int]$cfg.scale }

    Write-PrivacyLog "Privacy on (target ${targetW}x${targetH}, scale $targetS)"
    Remove-LegacyPrivacyFiles
    Open-PrivacySession | Out-Null
    $st = Read-PrivacyState
    if ($st) {
        # Kept for a reapply after a reconnect during a restore (tablet vs. desktop mode).
        $st | Add-Member -NotePropertyName targetWidth -NotePropertyValue $targetW -Force
        $st | Add-Member -NotePropertyName targetHeight -NotePropertyValue $targetH -Force
        $st | Add-Member -NotePropertyName targetScale -NotePropertyValue $targetS -Force
        Write-PrivacyState $st
    }
    if (Test-SessionLocked) {
        # The client sees the lock screen and signs in through the stream; the
        # watchdog switches the displays as soon as the session is unlocked.
        Set-SessionPending $true $targetW $targetH $targetS
        Write-PrivacyLog "Session is locked; display switch deferred until it is unlocked"
    } else {
        Invoke-PrivacyDisplayOn $targetW $targetH $targetS
    }
    Start-PrivacyWatchdog
}

# The display half of privacy-on: attach the VDD, turn the physical monitors off.
function Invoke-PrivacyDisplayOn([int]$targetW, [int]$targetH, [int]$targetS) {
    Save-NormalLayoutIfMonitorsChanged
    if ($cfg.vddPnpId) {
        & pnputil /enable-device "$($cfg.vddPnpId)" | Out-Null
        Write-PrivacyLog "pnputil /enable-device exit $LASTEXITCODE"
    }

    $vddRow = Find-VddRow
    if ($vddRow) {
        $targetVdd = $vddRow.Name
        Write-PrivacyLog "VDD detected as $targetVdd (active: $($vddRow.Active), $($vddRow.Resolution), scale: $($vddRow.'Current Scale'))"
    } else {
        $targetVdd = $cfg.fallbackVdd
        Write-PrivacyLog "VDD not detected; using fallback $targetVdd" 'WARN'
    }

    # Each MultiMonitorTool call takes about a second, so skip settings that are
    # already in effect. MultiMonitorTool applies a change before it exits.
    $freshlyEnabled = $false
    if (-not $vddRow -or $vddRow.Active -ne 'Yes') {
        $attachDelays = @(200, 600, 1200)
        $reRow = $null
        for ($attempt = 1; $attempt -le $attachDelays.Count; $attempt++) {
            # Attach directly at the target mode: /enable alone brings a detached VDD back
            # at the driver default (800x600), which then needed a second resolution change.
            & $mmExe /SetMonitors "Name=$targetVdd Width=$targetW Height=$targetH DisplayFrequency=60" | Out-Null
            Start-Sleep -Milliseconds $attachDelays[$attempt - 1]
            $reRow = @(Get-MonitorRows) | Where-Object { $_.Name -eq $targetVdd } | Select-Object -First 1
            if ($reRow -and $reRow.Active -eq 'Yes') { break }

            Write-PrivacyLog "SetMonitors did not attach the VDD (attempt $attempt/$($attachDelays.Count)); falling back to /enable" 'WARN'
            & $mmExe /enable $targetVdd | Out-Null
            Start-Sleep -Milliseconds $attachDelays[$attempt - 1]
            $reRow = @(Get-MonitorRows) | Where-Object { $_.Name -eq $targetVdd } | Select-Object -First 1
            if ($reRow -and $reRow.Active -eq 'Yes') { break }

            if ($attempt -lt $attachDelays.Count) {
                if ($cfg.vddPnpId) {
                    & pnputil /enable-device "$($cfg.vddPnpId)" | Out-Null
                }
                $refreshed = Find-VddRow
                if ($refreshed) {
                    $targetVdd = $refreshed.Name
                    if ($refreshed.Active -eq 'Yes') {
                        $reRow = $refreshed
                        break
                    }
                }
            }
        }
        $freshlyEnabled = $true
        if ($reRow -and $reRow.Active -eq 'Yes') {
            $vddRow = $reRow
            $freshlyEnabled = $false
            Write-PrivacyLog "VDD attached ($($vddRow.Resolution), scale: $($vddRow.'Current Scale'), primary: $($vddRow.Primary))"
        }
    }
    # Turn the physical monitors off as soon as the VDD is on the desktop: every
    # MultiMonitorTool call takes about a second, and the resolution and scale
    # fixes below used to leave the local screens showing the desktop being
    # rearranged for 7-8 s. The VDD becomes primary first, so Windows never has
    # to pick a new primary itself.
    $physOffEarly = $false
    if ($vddRow -and $vddRow.Active -eq 'Yes') {
        if ($vddRow.Primary -ne 'Yes') {
            & $mmExe /SetPrimary $targetVdd | Out-Null
            Start-Sleep -Milliseconds 200
        }
        $rowsNow = @(Get-MonitorRows)
        $fresh = $rowsNow | Where-Object { $_.Name -eq $targetVdd } | Select-Object -First 1
        if ($fresh) { $vddRow = $fresh }
        $physOffEarly = Disable-SessionPhysical $rowsNow
    }

    $resChanged = $false
    if ($freshlyEnabled -or -not (Test-RowResolution $vddRow $targetW $targetH)) {
        & $mmExe /SetMonitors "Name=$targetVdd Width=$targetW Height=$targetH DisplayFrequency=60" | Out-Null
        Start-Sleep -Milliseconds 200
        $resChanged = $true
    }
    # Primary=1 inside /SetMonitors proved unreliable; /SetPrimary does it in one call.
    if ($freshlyEnabled -or $vddRow.Primary -ne 'Yes') {
        & $mmExe /SetPrimary $targetVdd | Out-Null
        Start-Sleep -Milliseconds 200
    }
    # Windows may reset the scale when the resolution changes, so a scale read before
    # the resolution change cannot be trusted.
    if ($targetS -gt 0 -and ($freshlyEnabled -or $resChanged -or (([string]$vddRow.'Current Scale') -replace '\D', '') -ne "$targetS")) {
        & $mmExe /SetScale $targetVdd $targetS | Out-Null
        Start-Sleep -Milliseconds 200
    }

    $rows = @(Get-MonitorRows)
    $vRow = $rows | Where-Object { $_.Name -eq $targetVdd } | Select-Object -First 1
    if ($vRow) {
        Write-PrivacyLog "VDD final: $($vRow.Resolution), scale: $($vRow.'Current Scale'), primary: $($vRow.Primary), active: $($vRow.Active)"
    }
    if ($vRow -and $vRow.Active -eq 'Yes') {
        # Re-apply anything that did not stick (e.g. Windows applying a remembered mode
        # right after the display was re-attached).
        if (-not (Test-RowResolution $vRow $targetW $targetH)) {
            & $mmExe /SetMonitors "Name=$targetVdd Width=$targetW Height=$targetH DisplayFrequency=60" | Out-Null
            if ($targetS -gt 0) { & $mmExe /SetScale $targetVdd $targetS | Out-Null }
            Write-PrivacyLog "VDD resolution was $($vRow.Resolution); set ${targetW}x${targetH} again" 'WARN'
        } elseif ($targetS -gt 0 -and ((([string]$vRow.'Current Scale') -replace '\D', '') -ne "$targetS")) {
            & $mmExe /SetScale $targetVdd $targetS | Out-Null
            Write-PrivacyLog "VDD scale was $($vRow.'Current Scale'); set $targetS% again" 'WARN'
        }
        if ($vRow.Primary -ne 'Yes') {
            & $mmExe /SetPrimary $targetVdd | Out-Null
            Write-PrivacyLog "VDD was still not primary; ran SetPrimary again" 'WARN'
        }
    }
    $vddActive = [bool]($vRow -and $vRow.Active -eq 'Yes')
    if (-not $physOffEarly) {
        # The VDD only came up after the fixes above (e.g. the /enable fallback).
        if (-not $vddActive -or -not (Disable-SessionPhysical $rows)) {
            Write-PrivacyLog "VDD active=$vddActive; physical monitors left enabled" 'WARN'
        }
    }

    Start-RemoteAhkHelper
}

# Run one restore step; a terminating error (e.g. a missing executable) is logged
# instead of aborting the rest of the restore.
function Invoke-Safely([string]$Step, [scriptblock]$Body) {
    try { & $Body } catch { Write-PrivacyLog "$Step failed: $($_.Exception.Message)" 'ERROR' }
}

function Wait-PhysicalActive([int]$TimeoutMs = 6000) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        $active = @(Get-ActivePhysicalRows)
        if ($active.Count -gt 0) { return $active }
        Start-Sleep -Milliseconds 300
    } while ($sw.ElapsedMilliseconds -lt $TimeoutMs)
    return @()
}

# $Active: rows from a monitor query just made, to avoid running MultiMonitorTool again.
function Set-PhysicalPrimary([object[]]$Active = $null) {
    $active = if ($Active) { @($Active) } else { @(Get-ActivePhysicalRows) }
    if ($active.Count -eq 0) { return }
    # primaryPhysId (Monitor ID) wins; primaryPhys (a DISPLAYn name) is the legacy setting.
    $wanted = @($active | Where-Object {
        ($primaryPhysId -and $_.'Monitor ID' -eq $primaryPhysId) -or
        (-not $primaryPhysId -and $cfg.primaryPhys -and $_.Name -eq $cfg.primaryPhys)
    })
    if ($wanted.Count -gt 0) {
        if ($wanted[0].Primary -eq 'Yes') { return }
        $target = Get-MonitorKey $wanted[0]
    } else {
        # Configured primary is not active: any physical primary will do.
        if (@($active | Where-Object { $_.Primary -eq 'Yes' }).Count -gt 0) { return }
        $target = Get-MonitorKey $active[0]
    }
    Invoke-Safely "SetPrimary $target" { & $mmExe /SetPrimary $target | Out-Null }
    Start-Sleep -Milliseconds 200
}

function Disable-Vdd {
    if ($vddOff -eq 'detach') {
        $vddKeys = @(Get-MonitorRows | Where-Object { (Test-IsVddRow $_) -and $_.Active -eq 'Yes' } | ForEach-Object { Get-MonitorKey $_ })
        if ($vddKeys.Count -gt 0) {
            Invoke-Safely "detach VDD" { & $mmExe /disable @vddKeys | Out-Null }
            Write-PrivacyLog "VDD detached from the desktop"
        }
    } elseif ($cfg.vddPnpId) {
        Invoke-Safely "pnputil /disable-device" {
            & pnputil /disable-device "$($cfg.vddPnpId)" | Out-Null
            Write-PrivacyLog "pnputil /disable-device exit $LASTEXITCODE"
        }
    } elseif ($cfg.fallbackVdd) {
        Invoke-Safely "disable fallback VDD" { & $mmExe /disable $cfg.fallbackVdd | Out-Null }
    } else {
        return
    }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        Start-Sleep -Milliseconds 300
        $vddActive = @(Get-MonitorRows | Where-Object { (Test-IsVddRow $_) -and $_.Active -eq 'Yes' })
        if ($vddActive.Count -eq 0) { Write-PrivacyLog "VDD is off"; return }
    } while ($sw.ElapsedMilliseconds -lt 4000)
    Write-PrivacyLog "VDD still active 4s after disabling" 'WARN'
}

# A physical monitor is active and primary, and every monitor in $Required
# (Monitor IDs / names the session turned off) is active again.
function Test-DisplayRestored([string[]]$Required = @()) {
    $phys = @(Get-ActivePhysicalRows)
    if ($phys.Count -eq 0) { $script:restoreReason = 'no physical monitor is active'; return $false }
    if (@($phys | Where-Object { $_.Primary -eq 'Yes' }).Count -eq 0) {
        $script:restoreReason = 'no physical monitor is primary'
        return $false
    }
    $activeKeys = @($phys | ForEach-Object { Get-MonitorKey $_; $_.Name })
    $missing = @($Required | Where-Object { $_ -and $activeKeys -notcontains $_ })
    if ($missing.Count -gt 0) {
        $script:restoreMissing = $missing
        $script:restoreReason = "still off: $($missing -join ', ')"
        return $false
    }
    return $true
}

function Wait-DisplayRestored([int]$TimeoutMs = 3000, [string[]]$Required = @()) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    do {
        if (Test-DisplayRestored $Required) { return $true }
        Start-Sleep -Milliseconds 300
    } while ($sw.ElapsedMilliseconds -lt $TimeoutMs)
    return $false
}

# Bring the physical monitors back BEFORE removing the VDD so there is never a
# moment with no active display, then verify and fall back if the layout is wrong.
function Invoke-DisplayRestore {
    $st = Read-PrivacyState
    if ($st -and $st.pendingApply) {
        Write-PrivacyLog "Displays were never switched for this session (it stayed locked); restore skipped"
        Set-SessionPending $false
        return $true
    }
    Invoke-Safely "stop AHK helper" { Stop-RemoteAhkHelper }
    if (Test-RestoreCancelled "enabling physical monitors") { return $false }

    $required = @(Get-RestoreRequired)
    # Legacy physList names are enabled as well but not required: they may be stale.
    $targets = @(@($physList) + $required | Where-Object { $_ } | Select-Object -Unique)
    if ($targets.Count -gt 0) { Invoke-Safely "enable physical monitors" { & $mmExe /enable @targets | Out-Null } }
    Invoke-Safely "DisplaySwitch /extend" { & DisplaySwitch.exe /extend | Out-Null }
    $active = @(Wait-PhysicalActive 6000)
    if ($active.Count -eq 0) {
        Write-PrivacyLog "No physical monitor became active; VDD left enabled to avoid a blank desktop" 'ERROR'
        return $false
    }
    Write-PrivacyLog "Physical monitors active: $(($active | ForEach-Object { $_.Name }) -join ', ')"
    Set-PhysicalPrimary $active

    if (Test-RestoreCancelled "disabling the VDD") { return $false }
    Disable-Vdd

    if (Test-RestoreCancelled "LoadConfig") { return $false }
    if ($cfg.normalCfg -and (Test-Path $cfg.normalCfg)) {
        Invoke-Safely "LoadConfig" { & $mmExe /LoadConfig "$($cfg.normalCfg)" | Out-Null }
    }
    $script:restoreMissing = @()
    $script:restoreReason = ''
    if (Wait-DisplayRestored 3000 $required) {
        Write-PrivacyLog "Display layout restored"
        return $true
    }

    # e.g. a monitors-normal.cfg saved while a monitor was off turns it off again.
    Write-PrivacyLog "Layout check failed after restore ($script:restoreReason); applying fallback" 'WARN'
    if (Test-RestoreCancelled "the fallback restore") { return $false }
    if ($targets.Count -gt 0) { Invoke-Safely "enable physical monitors" { & $mmExe /enable @targets | Out-Null } }
    Invoke-Safely "DisplaySwitch /extend" { & DisplaySwitch.exe /extend | Out-Null }
    Set-PhysicalPrimary @(Wait-PhysicalActive 3000)
    # /extend attaches every connected display, the VDD included: detach it again.
    Disable-Vdd
    $ok = Wait-DisplayRestored 3000 $required
    Write-PrivacyLog "Fallback restore result: $ok" $(if ($ok) { 'INFO' } else { 'ERROR' })
    if (-not $ok) {
        # What MultiMonitorTool reports, to tell a real failure from a check that
        # misreads this machine's monitors.
        Write-PrivacyLog "Restore check: $script:restoreReason" 'ERROR'
        foreach ($r in @(Get-MonitorRows)) {
            Write-PrivacyLog ("  {0} | {1} | active {2} | primary {3} | disconnected {4} | {5}" -f $r.Name, $r.'Monitor Name', $r.Active, $r.Primary, $r.Disconnected, $r.'Monitor ID')
        }
    }
    return $ok
}

# Sunshine undo (privacy-off.bat). Sunshine waits for this command before it
# finishes the quit and accepts the next connection, and a full display restore
# takes 10+ s. So the undo only closes the session (watchdog exits, state is
# consistent) and hands the restore to a detached worker (-Action off-restore).
function Invoke-PrivacyUndo {
    # Sunshine also runs undo right after a watchdog or hotkey restore restarted
    # it; that restore already happened, so skip it.
    $s = Read-PrivacyState
    if ($s -and -not $s.active -and $s.lastRestoreUtc) {
        try {
            $last = [datetime]::Parse($s.lastRestoreUtc, $null, [System.Globalization.DateTimeStyles]::RoundtripKind)
            $age = ((Get-Date).ToUniversalTime() - $last.ToUniversalTime()).TotalSeconds
            if ($age -ge 0 -and $age -lt 60) {
                Write-PrivacyLog "Undo skipped: already restored by $($s.lastRestoreBy) $([int]$age)s ago"
                return
            }
        } catch { }
    }

    Close-PrivacySession 'undo' | Out-Null
    Write-PrivacyLog "Session closed by undo; display restore continues in the background"
    Start-Process -FilePath 'powershell.exe' -ArgumentList "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -Action off-restore -ConfigPath `"$ConfigPath`"" -WindowStyle Hidden
}

# Detached half of the undo. It waits for the lock, so a reconnect's privacy-on
# may have run first and opened a new session; that session's displays are
# already set up, and restoring now would show its screen on the local monitors.
function Test-OnPending {
    if (-not (Test-Path $onPendingFile)) { return $false }
    # Ignore a marker left behind by a privacy-on that died long ago.
    return (((Get-Date) - (Get-Item $onPendingFile).LastWriteTime).TotalSeconds -lt 120)
}

# Set only in the background undo restore: stop before the next step when a
# reconnect is waiting, since privacy-on will set up the displays again anyway.
$script:cancelOnReconnect = $false
$script:restoreCancelled = $false
function Test-RestoreCancelled([string]$NextStep) {
    if ($script:cancelOnReconnect -and (Test-OnPending)) {
        Write-PrivacyLog "Reconnect pending; restore stopped before $NextStep"
        $script:restoreCancelled = $true
        return $true
    }
    return $false
}

# After a restore that follows a disconnect, lock the session: the physical
# monitors are back on, and nobody at the machine should see or use the
# unlocked desktop. The next connection signs in through the stream, and
# privacy-on defers its display switch until then. Off with
# "lockOnRestore": false in privacy-config.json.
function Invoke-LockAfterRestore([string]$Trigger) {
    if ($cfg.PSObject.Properties['lockOnRestore'] -and -not [bool]$cfg.lockOnRestore) { return }
    if ($script:restoreCancelled) { return }
    if (Test-SessionLocked) { return }
    & rundll32.exe user32.dll,LockWorkStation
    Write-PrivacyLog "Workstation locked after the $Trigger restore"
}

function Invoke-PrivacyUndoRestore {
    $script:cancelOnReconnect = $true
    $s = Read-PrivacyState
    if ($s -and $s.active) {
        Write-PrivacyLog "Session $($s.sessionId) is active again; restore skipped"
        return
    }
    try {
        Invoke-DisplayRestore | Out-Null
    } catch {
        Write-PrivacyLog "Display restore aborted: $($_.Exception.Message)" 'ERROR'
    }
    Invoke-LockAfterRestore 'undo'
    Write-PrivacyLog "Undo restore finished"
}

# Restart Sunshine to discard a paused session, then make sure it is running again
# so the next connection still works.
function Invoke-SunshineRestart {
    $svc = Get-Service 'SunshineService' -ErrorAction SilentlyContinue
    if (-not $svc) {
        Write-PrivacyLog "SunshineService not installed; restart skipped" 'WARN'
        return
    }
    Write-PrivacyLog "Restarting SunshineService"
    Restart-Service 'SunshineService' -Force -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 500
        $svc.Refresh()
        if ($svc.Status -eq 'Running') {
            Write-PrivacyLog "SunshineService is running"
            return
        }
    }
    Write-PrivacyLog "SunshineService is $($svc.Status) 15s after restart; calling Start-Service" 'WARN'
    Start-Service 'SunshineService' -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
    $svc.Refresh()
    Write-PrivacyLog "SunshineService status: $($svc.Status)" $(if ($svc.Status -eq 'Running') { 'INFO' } else { 'ERROR' })
}

function Invoke-PrivacyOff {
    param([switch]$RestartSunshine, [string]$Trigger = 'manual')

    Write-PrivacyLog "Privacy off by $Trigger (restart Sunshine: $([bool]$RestartSunshine))"
    $prev = Close-PrivacySession $Trigger
    if ($RestartSunshine) {
        # Where the Sunshine log stood when the restore began, so a client that
        # reconnects meanwhile is noticed before Sunshine is restarted.
        $script:restoreLogOffset = if ($cfg.sunshineLog -and (Test-Path $cfg.sunshineLog)) { [long](Get-Item $cfg.sunshineLog).Length } else { -1 }
        $script:reapplyTarget = @([int]$prev.targetWidth, [int]$prev.targetHeight, [int]$prev.targetScale)
    }
    try {
        Invoke-DisplayRestore | Out-Null
    } catch {
        Write-PrivacyLog "Display restore aborted: $($_.Exception.Message)" 'ERROR'
    }
    # Manual triggers mean someone is at the machine; disconnects lock it.
    if ($Trigger -in @('watchdog', 'sunshine-lost')) { Invoke-LockAfterRestore $Trigger }

    if ($RestartSunshine) { $script:sunshineRestartPending = $true }
    Write-PrivacyLog "Privacy off finished"
}

function Stop-SunshineService {
    $svc = Get-Service 'SunshineService' -ErrorAction SilentlyContinue
    if (-not $svc) { return }
    Write-PrivacyLog "Stopping SunshineService to end the live stream"
    try {
        Stop-Service 'SunshineService' -Force -NoWait -ErrorAction Stop
    } catch {
        # e.g. run without elevation: restore the displays anyway.
        Write-PrivacyLog "Could not stop SunshineService: $($_.Exception.Message)" 'WARN'
        return
    }
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 500
        $svc.Refresh()
        if ($svc.Status -eq 'Stopped') {
            Write-PrivacyLog "SunshineService stopped"
            return
        }
    }
    Write-PrivacyLog "SunshineService is $($svc.Status) 15s after stop; restoring anyway" 'WARN'
}

# Manual restore (hotkey, Start-menu shortcut, logon task, installer menu).
# During a live stream, Sunshine keeps capturing the VDD and Windows keeps it
# attached: restoring first left the VDD active and primary, with the windows
# on a screen nobody can see. So end the stream first by stopping Sunshine,
# restore, then start Sunshine again for the next connection. Sunshine is
# stopped outside the lock because its undo command (privacy-off) waits for it;
# the session is closed first so that undo skips itself.
function Invoke-ManualRestore([string]$Trigger = 'manual') {
    $script:manualStopSunshine = $false
    Invoke-WithPrivacyLock {
        $prev = Read-PrivacyState
        $wasActive = (-not $prev) -or [bool]$prev.active
        $svc = Get-Service 'SunshineService' -ErrorAction SilentlyContinue
        if ($wasActive -and $svc -and $svc.Status -eq 'Running') {
            $script:manualStopSunshine = $true
            Close-PrivacySession $Trigger | Out-Null
        }
    }
    if ($script:manualStopSunshine) { Stop-SunshineService }
    Invoke-WithPrivacyLock { Invoke-PrivacyRestore -Trigger $Trigger }
    if ($script:manualStopSunshine) { Invoke-SunshineRestart }
}

# Display restore for a manual trigger. If another trigger already closed the
# session (including Invoke-ManualRestore above), only the (idempotent) display
# restore runs; a still-active session also gets Sunshine restarted afterwards.
function Invoke-PrivacyRestore {
    param([string]$Trigger = 'manual')
    $prev = Read-PrivacyState
    $wasActive = (-not $prev) -or [bool]$prev.active
    # Only restart a running service: a Sunshine the user stopped stays stopped.
    $svc = Get-Service 'SunshineService' -ErrorAction SilentlyContinue
    $running = [bool]($svc -and $svc.Status -eq 'Running')
    $restart = $wasActive -and $running
    if (-not $wasActive) { Write-PrivacyLog "No active session; display restore only" }
    elseif (-not $running) { Write-PrivacyLog "SunshineService is not running; restart skipped" }
    Invoke-PrivacyOff -Trigger $Trigger -RestartSunshine:$restart
}

# Returns @{ Text = <new text since offset>; Reset = <log was recreated> }.
function Read-LogTailFromOffset([string]$path, [ref]$offset) {
    $result = @{ Text = ""; Reset = $false }
    if (-not $path -or -not (Test-Path $path)) { return $result }
    # Sunshine may be rotating or recreating its log; a failed read is retried next second.
    try {
        $fs = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    } catch {
        return $result
    }
    try {
        if ($fs.Length -lt $offset.Value) { $offset.Value = 0; $result.Reset = $true }
        if ($fs.Length -eq $offset.Value) { return $result }
        $fs.Seek($offset.Value, [System.IO.SeekOrigin]::Begin) | Out-Null
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        $result.Text = $sr.ReadToEnd()
        $offset.Value = $fs.Position
        return $result
    } catch {
        return $result
    } finally {
        $fs.Close()
    }
}

$disconnectPattern = 'CLIENT DISCONNECTED|Ping Timeout|Async encoder teardown complete'
$reconnectPattern  = 'CLIENT CONNECTED|Creating encoder|Desktop resolution'

# 'disconnected', 'connected' or '' -- decided by whichever event appears LAST in
# the text, so a disconnect followed by a reconnect in the same read counts as
# connected.
function Get-LastSessionEvent([string]$Text) {
    if (-not $Text) { return '' }
    $opt = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    $d = [regex]::Matches($Text, $disconnectPattern, $opt)
    $c = [regex]::Matches($Text, $reconnectPattern, $opt)
    $dLast = if ($d.Count -gt 0) { $d[$d.Count - 1].Index } else { -1 }
    $cLast = if ($c.Count -gt 0) { $c[$c.Count - 1].Index } else { -1 }
    if ($dLast -lt 0 -and $cLast -lt 0) { return '' }
    if ($dLast -gt $cLast) { return 'disconnected' }
    return 'connected'
}

function Invoke-PrivacyWatchdog {
    $state = Read-PrivacyState
    if (-not $state -or -not $state.active) {
        Write-PrivacyLog "No active session; watchdog not needed"
        return
    }
    $sessionId = [string]$state.sessionId
    $sunPid    = [int]$state.sunshinePid
    $sunStart  = [string]$state.sunshineStartUtc
    $sunMisses = 0
    $deferred  = [bool]$state.pendingApply

    # Only a physical keyboard may trigger the restore hotkey. Keys a Moonlight
    # client sends arrive through Sunshine as injected input (SendInput), which
    # GetAsyncKeyState cannot tell apart; Raw Input reports them with no device
    # handle. A hidden window on a background thread receives the raw keyboard
    # input (RIDEV_INPUTSINK: even when another window has focus).
    $hotkeySource = @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
public static class RestoreHotkey {
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vKey);
    [DllImport("user32.dll", SetLastError = true)]
    static extern bool RegisterRawInputDevices(RAWINPUTDEVICE[] devices, uint count, uint size);
    [DllImport("user32.dll")]
    static extern uint GetRawInputData(IntPtr hRawInput, uint command, IntPtr data, ref uint size, uint headerSize);
    [StructLayout(LayoutKind.Sequential)]
    struct RAWINPUTDEVICE { public ushort UsagePage; public ushort Usage; public uint Flags; public IntPtr Target; }

    const int WM_INPUT = 0x00FF;
    const uint RID_INPUT = 0x10000003;
    const uint RIDEV_INPUTSINK = 0x00000100;
    const int VK_SHIFT = 0x10, VK_CONTROL = 0x11, VK_MENU = 0x12, VK_R = 0x52;

    static volatile bool pressed;
    static volatile bool injectedSeen;
    static bool ctrl, alt, shift;
    public static volatile bool Started;
    public static string Error = "";

    class SinkWindow : NativeWindow {
        public SinkWindow() { CreateHandle(new CreateParams()); }
        protected override void WndProc(ref Message m) {
            if (m.Msg == WM_INPUT) { try { OnInput(m.LParam); } catch { } }
            base.WndProc(ref m);
        }
    }

    public static void Start() {
        var ready = new ManualResetEvent(false);
        var t = new Thread(() => {
            try {
                var w = new SinkWindow();
                var dev = new RAWINPUTDEVICE[] { new RAWINPUTDEVICE { UsagePage = 1, Usage = 6, Flags = RIDEV_INPUTSINK, Target = w.Handle } };
                if (!RegisterRawInputDevices(dev, 1, (uint)Marshal.SizeOf(typeof(RAWINPUTDEVICE))))
                    throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
                Started = true;
                ready.Set();
                Application.Run();
            } catch (Exception e) { Error = e.Message; ready.Set(); }
        });
        t.IsBackground = true;
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        ready.WaitOne(3000);
    }

    static bool Down(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }
    static bool ChordHeld() { return Down(VK_CONTROL) && Down(VK_MENU) && Down(VK_SHIFT); }

    static void OnInput(IntPtr hRaw) {
        uint header = (uint)(8 + 2 * IntPtr.Size);
        uint size = 0;
        GetRawInputData(hRaw, RID_INPUT, IntPtr.Zero, ref size, header);
        if (size < header + 8) return;
        IntPtr buf = Marshal.AllocHGlobal((int)size);
        try {
            if (GetRawInputData(hRaw, RID_INPUT, buf, ref size, header) != size) return;
            if (Marshal.ReadInt32(buf, 0) != 1) return;              // RIM_TYPEKEYBOARD
            IntPtr device = Marshal.ReadIntPtr(buf, 8);
            int flags = Marshal.ReadInt16(buf, (int)header + 2) & 0xFFFF;
            int vkey = Marshal.ReadInt16(buf, (int)header + 6) & 0xFFFF;
            bool down = (flags & 1) == 0;                            // RI_KEY_BREAK = key up
            if (device == IntPtr.Zero) {
                if (down && vkey == VK_R && ChordHeld()) injectedSeen = true;
                return;
            }
            if (vkey == VK_CONTROL) ctrl = down;
            else if (vkey == VK_MENU) alt = down;
            else if (vkey == VK_SHIFT) shift = down;
            // The modifiers must be held on a physical keyboard too; the async
            // check guards against a key-up that was missed.
            else if (vkey == VK_R && down && ctrl && alt && shift && ChordHeld()) pressed = true;
        } finally { Marshal.FreeHGlobal(buf); }
    }

    public static bool PollPressed() { return ChordHeld() && Down(VK_R); }
    public static bool TakePressed() { if (!pressed) return false; pressed = false; return true; }
    public static bool TakeInjected() { if (!injectedSeen) return false; injectedSeen = false; return true; }
}
'@
    $rawHotkey = $false
    try {
        Add-Type -TypeDefinition $hotkeySource -ReferencedAssemblies System.Windows.Forms -ErrorAction Stop
        [RestoreHotkey]::Start()
        $rawHotkey = [RestoreHotkey]::Started
        if (-not $rawHotkey) { Write-PrivacyLog "Raw Input hotkey unavailable ($([RestoreHotkey]::Error)); polling the keyboard state, remote keys will also trigger it" 'WARN' }
    } catch {
        Write-PrivacyLog "Hotkey helper failed to load: $($_.Exception.Message)" 'WARN'
    }
    if (-not ('RestoreHotkey' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class RestoreHotkey {
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vKey);
    static bool Down(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }
    public static bool PollPressed() { return Down(0x11) && Down(0x12) && Down(0x10) && Down(0x52); }
}
'@ -ErrorAction SilentlyContinue
    }

    $logPath = $cfg.sunshineLog
    $graceSec = if ($cfg.graceSeconds -gt 0) { [int]$cfg.graceSeconds } else { 30 }

    [long]$offset = 0
    if ($logPath -and (Test-Path $logPath)) {
        $len = [long](Get-Item $logPath).Length
        $sessionOffset = [long]$state.logOffset
        $offset = if ($sessionOffset -gt 0 -and $sessionOffset -le $len) { $sessionOffset } else { $len }
    }
    $carry = ""
    $pendingSince = $null
    $encoderWarned = $false

    $watchdogMutex = $null
    try { $watchdogMutex = New-Object System.Threading.Mutex($true, $watchdogMutexName) } catch { }
    Stop-LegacyWatchdog
    Write-PrivacyLog "Watchdog started for session $sessionId (grace ${graceSec}s, sunshine pid $sunPid, log $logPath)"
    # The hotkey is checked every 100 ms (the Raw Input thread latches a press;
    # the polling fallback only sees keys held at that moment); session state
    # every 200 ms; the Sunshine log every second.
    $tick = 0
    while ($true) {
        Start-Sleep -Milliseconds 100
        $tick++
        if ((($tick % 2) -eq 0) -and (Test-SessionClosed $sessionId)) { break }
        if ($deferred -and (($tick % 2) -eq 0) -and -not (Test-SessionLocked)) {
            $deferred = $false
            Invoke-WithPrivacyLock {
                $now = Read-PrivacyState
                if ($now -and $now.active -and $now.sessionId -eq $sessionId -and $now.pendingApply) {
                    Write-PrivacyLog "Session unlocked; applying the deferred display switch"
                    Set-SessionPending $false
                    Invoke-PrivacyDisplayOn ([int]$now.pendingWidth) ([int]$now.pendingHeight) ([int]$now.pendingScale)
                }
            }
        }
        if ($rawHotkey -and [RestoreHotkey]::TakeInjected()) {
            Write-PrivacyLog "Restore hotkey from remote (injected) input ignored"
        }
        $hotkeyHit = if ($rawHotkey) { [RestoreHotkey]::TakePressed() } else { [RestoreHotkey]::PollPressed() }
        if ($hotkeyHit) {
            Write-PrivacyLog "Restore hotkey pressed"
            Invoke-ManualRestore 'hotkey'
            break
        }
        if (($tick % 10) -ne 0) { continue }

        # Once per second: consume new log lines. Only complete lines are matched;
        # a trailing partial line is carried over to the next read.
        $read = Read-LogTailFromOffset $logPath ([ref]$offset)
        if ($read.Reset) {
            $carry = ""
            Write-PrivacyLog "Sunshine log was recreated; reading from the start"
        }
        $text = $carry + $read.Text
        $nl = $text.LastIndexOf("`n")
        if ($nl -ge 0) {
            $complete = $text.Substring(0, $nl + 1)
            $carry = $text.Substring($nl + 1)
        } else {
            $complete = ""
            $carry = $text
        }
        if ($carry.Length -gt 65536) { $carry = "" }

        # Sunshine re-probes its encoders after the display switch. If none works
        # on the GPU the VDD renders on (hybrid laptops), the client gets no video
        # and drops after a few seconds; say so instead of just logging disconnects.
        if (-not $encoderWarned -and $complete -match "Couldn't find any working encoder") {
            $encoderWarned = $true
            $gpuLine = [regex]::Matches($complete, 'Device Description\s*:\s*(.+)') | Select-Object -Last 1
            $gpuName = if ($gpuLine) { $gpuLine.Groups[1].Value.Trim() } else { 'unknown' }
            Write-PrivacyLog "Sunshine found no working encoder on the capture GPU ($gpuName); the stream will have no video. On a hybrid-GPU PC set <gpu><friendlyname> in vdd_settings.xml to the discrete GPU and reboot" 'ERROR'
        }

        $ev = Get-LastSessionEvent $complete
        if ($ev -eq 'disconnected' -and $null -eq $pendingSince) {
            $pendingSince = Get-Date
            Write-PrivacyLog "Disconnect detected; waiting ${graceSec}s for reconnect"
        } elseif ($ev -eq 'connected' -and $null -ne $pendingSince) {
            $pendingSince = $null
            Write-PrivacyLog "Reconnect detected; restore cancelled"
        }

        # A crashed or stopped Sunshine never logs a disconnect. Two misses in a row
        # (2 s) mean the session is gone; Sunshine's own recovery restarts it, so
        # only the displays are restored here.
        if ($sunPid -gt 0) {
            if (Test-SunshineAlive $sunPid $sunStart) { $sunMisses = 0 } else { $sunMisses++ }
            if ($sunMisses -ge 2) {
                Write-PrivacyLog "Sunshine process $sunPid is gone; restoring displays" 'WARN'
                Invoke-WithPrivacyLock {
                    if (Test-SessionClosed $sessionId) { Write-PrivacyLog "Already restored by another trigger; skipping" }
                    else { Invoke-PrivacyOff -Trigger 'sunshine-lost' }
                }
                break
            }
        }

        if ($null -ne $pendingSince -and ((Get-Date) - $pendingSince).TotalSeconds -ge $graceSec) {
            Write-PrivacyLog "No reconnect within grace period"
            Invoke-WithPrivacyLock {
                # Sunshine undo may have restored while we waited for the lock.
                if (Test-SessionClosed $sessionId) { Write-PrivacyLog "Already restored by another trigger; skipping" }
                else { Invoke-PrivacyOff -RestartSunshine -Trigger 'watchdog' }
            }
            break
        }
    }
    if ($watchdogMutex) { try { $watchdogMutex.ReleaseMutex() } catch { }; $watchdogMutex.Dispose() }
    Write-PrivacyLog "Watchdog exited"
}

function Test-WatchdogRunning {
    $m = $null
    try {
        if ([System.Threading.Mutex]::TryOpenExisting($watchdogMutexName, [ref]$m)) { return $true }
    } catch [System.UnauthorizedAccessException] {
        return $true   # exists, owned by another account
    } catch { } finally { if ($m) { $m.Dispose() } }
    return $false
}

try {
    switch ($Action) {
        "on" {
            try { [System.IO.File]::WriteAllText($onPendingFile, $PID.ToString(), $utf8NoBom) } catch { }
            try { Invoke-WithPrivacyLock { Invoke-PrivacyOn } }
            finally { Remove-Item $onPendingFile -Force -ErrorAction SilentlyContinue }
        }
        "off" {
            # Sunshine sets SUNSHINE_APP_ID for its prep commands. Without it,
            # privacy-off was started by something else (an old watchdog, a stray
            # shortcut) while the Desktop app may still be running; reconnects then
            # resume that app without running privacy-on, so the physical monitors
            # stay on during every later stream. End the stream like a manual restore.
            if ($env:SUNSHINE_APP_ID) { Invoke-WithPrivacyLock { Invoke-PrivacyUndo } }
            else {
                Write-PrivacyLog "privacy-off was run outside Sunshine; handling it as a manual restore" 'WARN'
                Invoke-ManualRestore 'external-off'
            }
        }
        "off-restore" { Invoke-WithPrivacyLock { Invoke-PrivacyUndoRestore } }
        "restore"     { Invoke-ManualRestore 'manual' }
        "restore-hotkey" {
            if (Test-WatchdogRunning) { Write-PrivacyLog "Shortcut hotkey: watchdog is running and handles the hotkey; skipped" }
            else { Invoke-ManualRestore 'shortcut-hotkey' }
        }
        "watchdog"    { Invoke-PrivacyWatchdog }
        "save-layout" {
            $ok = $false
            Invoke-WithPrivacyLock { $script:saveOk = Save-NormalLayout 'manual' }
            $ok = [bool]$script:saveOk
            if ($ok) { Write-Host "Saved the current monitor layout to $($cfg.normalCfg)." }
            else { Write-Host "Layout NOT saved: every connected physical monitor must be on, with one of them primary. See $logFile." }
            if (-not $ok) { exit 2 }
        }
    }
} catch {
    Write-PrivacyLog "Unhandled error: $($_.Exception.Message)" 'ERROR'
}
