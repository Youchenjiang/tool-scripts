# Fix-ExplorerHang

[繁體中文版](README.zh-TW.md)

A one-click Windows 10 / 11 utility to recover a frozen, blank, or deadlocked Windows File Explorer (`explorer.exe`) caused by stale Quick Access caches, unreachable network/cloud paths, or broken virtual drive mount points.

## What It Does

1. **Sets default Explorer view to "This PC"** (`LaunchTo = 1`) and disables `ShowRecent` / `ShowFrequent` to prevent Home/Quick Access hangs on unreachable cloud or network shares.
2. **Clears Quick Access destination caches** (`AutomaticDestinations` and `CustomDestinations`).
3. **Optional virtual mount cleanup**: When `-MountPaths` is specified, checks and removes broken Reparse Points / Junctions (stopping `GoogleDriveFS` first if applicable).
4. **Cleanly terminates stuck `explorer.exe` instances** via WMI/CIM (`Win32_Process.Terminate`).
5. **Restarts a fresh `explorer.exe` instance** and reports PID and responsiveness.

## Usage

Double-click `Fix-ExplorerHang.bat`, or run via PowerShell:

```powershell
# Basic recovery
powershell -NoProfile -ExecutionPolicy Bypass -File .\Fix-ExplorerHang.ps1

# Also clean up a broken virtual drive mount point
powershell -NoProfile -ExecutionPolicy Bypass -File .\Fix-ExplorerHang.ps1 -MountPaths "D:\Google Drive"
```
