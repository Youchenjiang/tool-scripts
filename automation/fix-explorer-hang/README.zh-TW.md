# Fix-ExplorerHang（Windows 檔案總管凍結修復工具）

[English Version](README.md)

用於一鍵修復 Windows 10 / 11 檔案總管 (`explorer.exe`) 開啟即無回應、白屏或進入磁碟區卡死的問題。

## 處理項目

1. **將預設開啟位置改為「本機」(This PC)**（設定 `LaunchTo = 1`）並關閉 `ShowRecent` / `ShowFrequent`，避免載入「主資料夾 / 快速存取」時因雲端或網路路徑逾時而死鎖。
2. **清空損毀的捷徑與歷史目的地快取**（`AutomaticDestinations` 與 `CustomDestinations`）。
3. **選用清理損毀虛擬掛載點**：透過 `-MountPaths` 指定路徑時，檢查並移除損毀的 Reparse Point / Junction（若為 Google Drive 路徑會先停止 `GoogleDriveFS`）。
4. **透過 WMI/CIM 安全終止卡死的 `explorer.exe` 程序**（`Win32_Process.Terminate`）。
5. **重新啟動全新檔案總管實例**並回報 PID 與回應狀態。

## 使用方式

直接雙擊 `Fix-ExplorerHang.bat`，或以 PowerShell 執行：

```powershell
# 基本修復
powershell -NoProfile -ExecutionPolicy Bypass -File .\Fix-ExplorerHang.ps1

# 一併清理損毀的虛擬磁碟掛載點
powershell -NoProfile -ExecutionPolicy Bypass -File .\Fix-ExplorerHang.ps1 -MountPaths "D:\Google Drive"
```
