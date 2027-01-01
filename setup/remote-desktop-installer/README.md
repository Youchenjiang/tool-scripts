# Remote Desktop Bootstrapper (Tailscale + Sunshine + Moonlight)

[閱讀繁體中文版](README.zh-TW.md)

Automated installer and diagnostics dashboard for a zero-cost, ultra-low-latency remote desktop stack replacing commercial VIP paywalls.

## Stack Components

- **Host (Controlled PC)**: `Tailscale` + `Sunshine` + `Virtual Display Driver` + `MultiMonitorTool` (auto-disables physical monitors when streaming for privacy).
- **Client (Laptop / Portable)**: `Tailscale` + `Moonlight` + optional `LocalSend` (LAN/Tailscale clipboard & file transfer).

## Quick Start

```powershell
# Run via Master CLI
.\ts.bat run remote-desktop

# Or standalone One-Liner (from Releases)
irm https://github.com/Youchenjiang/tool-scripts/releases/latest/download/remote-desktop.ps1 | iex
```

## Privacy Mode

Enable it from the installer menu ("Enable / reset privacy mode"). It adds Sunshine prep-cmds to the `Desktop` (and optional `Desktop (Tablet)`) app and deploys `Set-DisplayPrivacy.ps1` with `privacy-config.json` into the tools folder. After updating the scripts, run that menu item again to redeploy.

| Event | What happens |
|---|---|
| Client connects | VDD enabled and set as primary; once the VDD is active, physical monitors are disabled according to the chosen mode (see below) and recorded for the restore; the watchdog starts through the `RemoteDesktop-PrivacyWatchdog` scheduled task (outside Sunshine's process tree). |
| Quit the app (Moonlight app card → Quit) | Sunshine undo runs `privacy-off.bat`, which closes the session and returns within about a second so you can reconnect right away; the displays are restored in the background (skipped if you have already reconnected). Sunshine is not restarted. |
| Stream ended without quitting the app (Ctrl+Alt+Shift+Q, window closed) / network lost | Sunshine keeps the session paused and runs no undo. If no reconnect within `graceSeconds` (default 30), displays are restored and SunshineService is restarted so the next connection re-enters privacy mode. |
| Sunshine crashes or stops | The watchdog notices the process is gone within about 2 s and restores the displays. |
| **Ctrl+Alt+Shift+R** (hold for about half a second) | Manual restore. Restarts Sunshine too when a session was still active. Works with or without the watchdog (Start-menu shortcut → `RemoteDesktop-RestoreMonitors` task). Keys sent from the remote client also trigger it. |
| Windows logon | `RemoteDesktop-RestoreMonitors` restores the displays. |

Physical monitor modes (asked during setup, stored as `physMode` / `physIds` in `privacy-config.json`):

1. **Turn off all** (default): every active physical monitor, including monitors attached after setup.
2. **Turn off only the chosen monitors**.
3. **Turn off all except the chosen monitors**.

Monitors are identified by their Monitor ID (from the monitor's EDID), not by `\\.\DISPLAYn` numbers, which can change.

Restore order: physical monitors are enabled and verified **before** the VDD is disabled, so there is never a moment without an active display; `monitors-normal.cfg` is applied afterwards.

`monitors-normal.cfg` is the saved local arrangement (left/right positions, resolutions, primary). It is saved when privacy mode is enabled and updated automatically only when the set of connected monitors changes. After rearranging the same monitors in Windows settings, save it again with the installer menu item "save current monitor layout" or:

```powershell
powershell -ExecutionPolicy Bypass -File C:\MyAPP\Tools\Remote\Set-DisplayPrivacy.ps1 -Action save-layout
```

By default the VDD is only detached from the desktop after a session (the device stays enabled), so the next connection re-attaches it in about a second. To disable the whole VDD device instead (slower to reconnect, but the VDD disappears from the system), add `"vddOff": "device"` to `privacy-config.json`.

Troubleshooting: every step is logged to `privacy-ctl.log` in the tools folder (rotated to `.1` above 1 MB), with the seconds elapsed since that invocation started (`+N.NNs`). Session state lives in `privacy-state.json`.
