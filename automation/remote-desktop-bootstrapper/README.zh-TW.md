# 低延遲遠端桌面一鍵部署工具箱 (Tailscale + Sunshine + Moonlight)

[Read English Version](README.md)

專為取代商業遠端軟體 VIP 付費牆打造的全開源、低延遲遠端桌面自動化部署與診斷工具箱。

## 核心架構

- **被控端（實驗室 / 家裡主機）**：`Tailscale` + `Sunshine` + `Virtual Display Driver` + `MultiMonitorTool`（支援連線自動關閉實體螢幕防窺、斷線自動喚醒）。
- **主控端（筆電 / 隨身設備）**：`Tailscale` + `Moonlight` + 選配 `LocalSend`（補齊跨機文字剪貼簿與檔案互傳）。

## 快速使用

```powershell
# 透過總指揮官 CLI 啟動
.\ts.bat run remote-desktop

# 或從 Releases 單檔一行啟動
irm https://github.com/Youchenjiang/tool-scripts/releases/latest/download/remote-desktop.ps1 | iex
```
