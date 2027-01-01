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

## 防窺模式

在安裝選單執行「啟用 / 重設防窺模式」。它會在 Sunshine 的 `Desktop`（以及選用的 `Desktop (Tablet)`）卡片加上 prep-cmd，並把 `Set-DisplayPrivacy.ps1` 與 `privacy-config.json` 部署到工具資料夾。腳本更新後，要再執行一次這個選單項目才會重新部署。

| 事件 | 行為 |
|---|---|
| 用戶端連入 | 啟用 VDD 並設為主螢幕；確認 VDD 已作用後，依設定的模式（見下方）關閉實體螢幕，並記下來供還原使用；透過排程工作 `RemoteDesktop-PrivacyWatchdog` 啟動 watchdog（在 Sunshine 程序樹之外）。 |
| 結束 app（Moonlight 的 app 卡片 → 結束 / Quit） | Sunshine undo 執行 `privacy-off.bat`：只關閉 session，約 1 秒內就返回，可以馬上重連；畫面在背景還原（如果你已經重連就略過）。不重啟 Sunshine。 |
| 只中斷串流、沒結束 app（Ctrl+Alt+Shift+Q、關閉視窗）/ 斷網 | Sunshine 會讓 session 停在暫停狀態，不會執行 undo。`graceSeconds`（預設 30 秒）內沒有重連就還原畫面，並重啟 SunshineService，確保下次連入會重新進入防窺模式。 |
| Sunshine 崩潰或停止 | watchdog 約 2 秒內發現程序消失並還原畫面。 |
| **Ctrl+Alt+Shift+R**（按住約半秒） | 手動還原；若連線仍在進行，也會重啟 Sunshine。有沒有 watchdog 都能用（開始功能表捷徑 → 排程 `RemoteDesktop-RestoreMonitors`）。遠端用戶端送來的按鍵同樣會觸發。 |
| 登入 Windows | `RemoteDesktop-RestoreMonitors` 自動還原畫面。 |

實體螢幕的處理模式（設定時詢問，存在 `privacy-config.json` 的 `physMode` / `physIds`）：

1. **全部關閉**（預設）：關掉所有亮著的實體螢幕，包括安裝後才接上的。
2. **只關閉指定的螢幕**。
3. **全部關閉，但保留指定的螢幕**。

螢幕以 Monitor ID（來自螢幕的 EDID）辨識，不用會變動的 `\\.\DISPLAYn` 編號。

還原順序：先啟用並確認實體螢幕，**之後**才停用 VDD，過程中永遠至少有一個作用中的螢幕；最後套用 `monitors-normal.cfg`。

`monitors-normal.cfg` 是存下來的本機排列（左右位置、解析度、主螢幕）。啟用防窺模式時會存一次，之後只有接著的螢幕組合改變時才會自動更新。如果只是在 Windows 設定裡調整同一組螢幕的位置，請用安裝選單的「儲存目前螢幕排列」或下面的指令重新儲存：

```powershell
powershell -ExecutionPolicy Bypass -File C:\MyAPP\Tools\Remote\Set-DisplayPrivacy.ps1 -Action save-layout
```

預設在連線結束後只把 VDD 從桌面卸下（裝置保持啟用），下次連入約一秒就能接回。若想改回停用整個 VDD 裝置（重連較慢，但 VDD 會從系統中消失），在 `privacy-config.json` 加上 `"vddOff": "device"`。

疑難排解：每個步驟都記錄在工具資料夾的 `privacy-ctl.log`（超過 1 MB 輪替成 `.1`），每行都附上該次執行開始後經過的秒數（`+N.NNs`），連線狀態存在 `privacy-state.json`。
