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
