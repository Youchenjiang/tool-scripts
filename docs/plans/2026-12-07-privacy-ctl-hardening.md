# privacy-ctl 防窺流程強化計畫

- 日期：2026-12-07
- 範圍：`automation/remote-desktop-bootstrapper/privacy-ctl.ps1`、`install.ps1`、README
- 狀態：**已實作**（branch `fix/privacy-ctl-hardening`），D1–D4 皆採用建議選項，等待在 Windows 主機執行第 6 節測試
- 決策紀錄：`docs/adr/0001-privacy-watchdog-hosting.md`
- 依據：2026-12-07 對話中確認的 9 項問題 + 2 項新發現（本文件以 P1–P11 編號）

---

## 1. 問題清單（實際對照程式碼後）

| 編號 | 問題 | 位置 | 嚴重度 |
|---|---|---|---|
| P1 | 同一段 log 內「斷線→重連」會被當成斷線，3 秒後還原並重啟 Sunshine，把剛連回來的人踢掉 | `privacy-ctl.ps1` L194–212 | 高（真 bug） |
| P2 | 舊 PID 未驗證身分就 `Stop-Process -Force`；重開機或 watchdog 被殺後留下舊 PID 檔，可能以高權限殺掉無關程序 | L154–158 | 高 |
| P3 | 還原順序：先停用 VDD 再喚醒實體螢幕，中間有「零螢幕」空窗；整段沒有驗證，LoadConfig 失敗不會退回 | L111–130 | 高 |
| P4 | Watchdog 在 Sunshine 程序樹內，`Restart-Service` 可能把自己一起結束，導致 Sunshine 停住不再啟動（遠端連不回來） | L133、L102 | 高（需實測確認） |
| P5 | Sunshine 崩潰時 log 不會出現斷線關鍵字，watchdog 永遠等待，本機螢幕一直黑 | watchdog 迴圈 | 中 |
| P6 | 沒有互斥鎖：undo 與 watchdog 逾時、watchdog 熱鍵與捷徑熱鍵，可能同時執行還原 | 全域 | 中 |
| P7 | 熱鍵只讀「當下按住」位元，且每 250ms 才檢查一次 | L166–172、L185 | 低 |
| P8 | `monitors-normal.cfg` 只在安裝時存一次，換螢幕後會過期 | `install.ps1` L1063 | 中 |
| P9 | 寬限期 3 秒，Wi-Fi 或網路斷線重連通常更久 | `install.ps1` L1084、ctl L177 | 低 |
| P10 | `ErrorActionPreference = SilentlyContinue` 且完全沒有 log，出錯無跡可查 | L17 | 中 |
| P11 | （順帶發現）單檔發行版（`irm ... \| iex`）沒有打包 `privacy-ctl.ps1`，`install.ps1` L1066 找不到檔案，防窺模式無法設定 | `common/engine/bundle.ps1` 只內嵌 `@use` 模組 | 中（既有 bug） |

已確認**不需修改**：排程身分（Interactive + Highest，正確）、AHK 依命令列比對結束（正確）、watchdog 從 log 檔尾開始讀與 log 縮小時歸零（正確）。

---

## 2. 目標、驗收標準、負面邊界

### 目標
任何結束連線的方式（正常 Quit、關視窗、斷網、Sunshine 崩潰、重開機、手動熱鍵）都能讓本機螢幕在可預期的時間內亮回來，且下一次遠端連入一定能重新進入防窺模式。

### 驗收標準（AC）
- **AC1**：正常 Quit 後 10 秒內實體螢幕亮起並成為主螢幕，且不重啟 Sunshine。
- **AC2**：關視窗或斷網後，於 `graceSeconds + 3` 秒內還原，SunshineService 最後一定是 Running，且下一次連入會重跑 privacy-on。
- **AC3**：寬限期內重連（包含斷線與重連落在同一秒的 log 內），**不得**觸發還原或重啟。
- **AC4**：Sunshine 程序崩潰（`taskkill /f /im sunshine.exe`）後，在 `graceSeconds + 5` 秒內還原。
- **AC5**：還原過程任何時刻都不會出現「沒有任何作用中螢幕」的狀態；實體螢幕無法啟用時保留 VDD 並記錄錯誤。
- **AC6**：同時觸發多個還原時只實際執行一次「重啟 Sunshine」；畫面還原可以重複，因為還原本身可重複執行。
- **AC7**：任何情況下都不會結束 watchdog 以外的程序。
- **AC8**：每次 on、off、restore、watchdog 的關鍵步驟與驗證結果都寫入 `privacy-ctl.log`。
- **AC9**：已安裝的舊版本在未重跑安裝前行為不變；重跑「啟用 / 重設防窺模式」後即升級。

### 負面邊界（不做的事）
- 不引入新的第三方依賴（只用 PowerShell 5.1 內建、MultiMonitorTool、pnputil、Task Scheduler）。
- 不使用 Sunshine Web API（需要帳密存放）。
- 不改變 `privacy-config.json` 既有欄位的意義，只新增欄位；舊設定檔需可直接被新腳本讀取。
- 還原流程在任何錯誤下都不可中途 throw 中止，畫面還原永遠優先。

---

## 3. 需要你決定的事

### D1　Watchdog 放在哪裡執行（對應 P4、P5，也影響 P2）
問題根源：watchdog 的生命週期綁在 Sunshine 身上，但它的工作正是處理 Sunshine 出事的情況。

| 選項 | 做法 | 優點 | 缺點 |
|---|---|---|---|
| **A（建議）** | 新增排程工作 `RemoteDesktop-PrivacyWatchdog`（使用者、Interactive、Highest、MultipleInstances = StopExisting、無執行時間上限）。privacy-on 寫好狀態檔後執行 `schtasks /run` | watchdog 完全脫離 Sunshine 程序樹，可以安全重啟 Sunshine、也能在 Sunshine 崩潰後存活；StopExisting 由系統保證只有一個實例，不再需要 PID 檔 | 要改 `install.ps1`，舊安裝需重跑一次設定；`New-ScheduledTaskSettingsSet` 不支援 StopExisting，要改用 CIM 屬性設定（值 3） |
| B | watchdog 留在原地，只把「重啟 Sunshine」交給另一個排程工作 `RemoteDesktop-RestartSunshine` | 改動較小 | P5（崩潰偵測）在 Sunshine 重啟時仍可能因 watchdog 被帶走而失效；PID 問題要另外處理 |
| C | 用 WMI `Win32_Process.Create` 啟動 watchdog 脫離程序樹 | 不用改安裝 | 本機 WMI 建立的程序在 session 0，讀不到鍵盤、`DisplaySwitch` 無效，**不可行** |

> 無論選哪個，排程工作不存在時（舊安裝）都退回現行的 `Start-Process`，並在 log 寫 WARN。

### D2　單檔發行版如何帶 `privacy-ctl.ps1`（P11）
| 選項 | 做法 | 評估 |
|---|---|---|
| **a（建議）** | bundler 支援 `# @embed: privacy-ctl.ps1` 指令，打包時把檔案內容以 here-string 內嵌到 `install.ps1`；`install.ps1` 有 sidecar 檔就讀檔，沒有就寫出內嵌內容 | 開發時仍維持單一來源，發行版自給自足 |
| b | 安裝時從同一個 Release 下載 `privacy-ctl.ps1` | 需要網路且要另外發佈 asset |
| c | 這次不處理，另開 issue | 發行版防窺模式持續無法使用 |

### D3　遠端的人按 Ctrl+Alt+Shift+R 也會觸發還原
建議**接受並寫進 README**。要分辨按鍵來自本機還是遠端的成本太高。

### D4　`graceSeconds` 預設值
建議從 3 改成 **10**。只影響新安裝或重跑設定的情況；既有的 `privacy-config.json` 可以手動修改。

---

## 4. 新設計總覽

### 4.1 狀態檔取代 stop 檔與 PID 檔
`privacy-state.json`（放在 ToolsDir），一律在互斥鎖內以「寫入暫存檔再 `Move-Item -Force`」的方式更新：

```json
{
  "active": true,
  "sessionId": "guid",
  "since": "2026-12-07T10:30:00+08:00",
  "sunshinePid": 1234,
  "sunshineStartUtc": "2026-12-07T02:00:00Z",
  "lastRestoreUtc": null,
  "lastRestoreBy": null
}
```
- privacy-on：`active = true`，產生新的 `sessionId`，記錄目前 sunshine.exe 的 PID 與啟動時間。
- 任何還原：`active = false`，填入 `lastRestore*`。
- watchdog：啟動時讀取 `sessionId`；每 250ms 檢查一次，`active = false` 或 `sessionId` 改變就結束。採用 D1-B 或退回舊行為時，也是靠這個機制讓舊的 watchdog 自行結束，**不再需要殺程序**（解決 P2）。
- 舊的 `privacy-watchdog.stop` 與 `.pid`：新版第一次執行時刪除，之後不再使用。

### 4.2 互斥鎖
- 名稱：`Global\RemoteDesktopPrivacyCtl`。on、off、restore、watchdog 觸發的還原全部在鎖內執行。
- 等待上限 60 秒；逾時就記 WARN 但**仍然繼續執行**，因為畫面還原優先。
- 遇到 `AbandonedMutexException` 視為已取得鎖。

### 4.3 觸發模式與決策表
新增 `-Action restore`（手動、熱鍵、登入排程用）；`off` 只保留給 Sunshine 的 undo 使用。

| 觸發來源 | Action | 進鎖後的狀態 | 還原畫面 | 重啟 Sunshine |
|---|---|---|---|---|
| Sunshine undo（正常 Quit） | `off` | 任何 | 是 | 否 |
| watchdog：斷線超過寬限期 | 內部 | `active` 且 `sessionId` 相同 | 是 | **是** |
| watchdog：斷線超過寬限期 | 內部 | 已非 `active` 或 `sessionId` 不同 | 否（已由其他觸發處理） | 否 |
| watchdog：sunshine.exe 消失或 PID 改變 | 內部 | `active` | 是 | 否（崩潰交給服務的復原機制重啟；服務被手動停止時尊重該操作，不主動 `Start-Service`） |
| 熱鍵（watchdog 或捷徑）、登入排程 | `restore` | `active` | 是 | 是（服務為 Running 時） |
| 同上 | `restore` | 非 `active` | 是（重複執行當保險） | 否 |

熱鍵同時觸發兩次時：第一個進鎖的會還原並重啟，第二個看到 `active = false`，只再做一次畫面還原（符合 AC6）。

### 4.4 新的標準還原流程 `Invoke-DisplayRestore`
「實體螢幕」的判定改用 `Test-IsVddRow`（與 privacy-on 相同的 Adapter / Monitor Name 規則）取反，**不依賴 `\\.\DISPLAYn` 編號**做驗證。

1. 結束 right-click-helper.ahk。
2. `/enable @physList` → `DisplaySwitch /extend` → 每 300ms 輪詢，最多 6 秒，直到至少一個實體螢幕 Active。
   - **若始終沒有實體螢幕 Active**：記 ERROR，**不停用 VDD**，跳到第 7 步（符合 AC5）。
3. `/SetPrimary primaryPhys`；若它不是 Active，就改設第一個 Active 的實體螢幕。
4. 停用 VDD：有 `vddPnpId` 用 `pnputil /disable-device` 並記錄 exit code，否則用 `mm /disable fallbackVdd`；輪詢最多 4 秒確認 VDD 不再 Active。
5. 存在 `normalCfg` 時 `/LoadConfig`，等 1.5 秒。
6. 驗證：至少一個實體 Active 且主螢幕是實體。失敗就執行 `/enable` + `/SetPrimary` + `DisplaySwitch /extend` 再驗一次，結果寫入 log。
7. 更新狀態檔、寫 log。

### 4.5 新的 watchdog 迴圈（單層狀態機，取代巢狀的寬限迴圈）
```
啟動：讀 state.sessionId、sunshinePid；log offset = 檔尾；pendingSince = null；carry = ""
每 100ms：熱鍵四鍵同時按住 → Invoke-Restore -Trigger hotkey → 結束
每 250ms：state 不是 active 或 sessionId 不同 → 結束
每 1s：
  chunk = carry + 新讀到的 log；carry = 最後一個換行之後的殘段（避免切到半行）
  log 縮小（Sunshine 重建 log）→ 視同 Sunshine 重啟事件
  ev = chunk 中「最後出現」的事件（依 regex 比對位置）：
       斷線：CLIENT DISCONNECTED | Ping Timeout | Async encoder teardown complete
       重連：CLIENT CONNECTED | Creating encoder | Desktop resolution
  ev = 斷線 且 pendingSince 為 null → pendingSince = now
  ev = 重連 → pendingSince = null
  sunshine.exe（原 PID 加啟動時間）連續 2 次檢查都不存在 → Sunshine 遺失路徑（見 4.3）→ 結束
  pendingSince 不為 null 且已超過 graceSeconds → 逾時路徑（見 4.3）→ 結束
```
P1 的修法是「最後出現的事件為準」並保留跨段殘行。P7 的修法是熱鍵輪詢改為 100ms，並在 README 註明「按住約半秒」。

---

## 5. 實作分階段

每個階段一個 commit（英文 Conventional Commits），開在 feature branch `fix/privacy-ctl-hardening`。**commit、push 需要你另外授權**；合併到 main 由你處理。

### 階段 0　實測確認 P4（不改程式，建議先做）
連線後直接關掉 Moonlight 視窗，等 10 秒，執行 `Get-Service SunshineService`。如果是 Stopped，P4 就確定存在。D1-A 不論結果如何都能解決，這一步只是用來留下證據寫進 ADR。

### 階段 1　基礎：log、狀態檔、互斥鎖（P10、P2 基礎、P6 基礎）
- 新增 `Write-PrivacyLog`：寫入 `privacy-ctl.log`，格式為 `ISO 時間 [PID] [Action] LEVEL 訊息`，超過 1 MB 就輪替成 `.1`；log 本身失敗時不影響主流程。
- 新增 `Get-MonitorRows`、`Test-IsVddRow`、`Get-PhysicalActiveRows`、`Get-VddRow`，抽出目前重複的 scomma 與 CSV 解析邏輯。
- 新增 `Read-PrivacyState`、`Write-PrivacyState`（原子寫入）、`Enter-PrivacyLock`、`Exit-PrivacyLock`。
- 保留 `$ErrorActionPreference = 'SilentlyContinue'`（還原不可中斷），但每個外部指令都記錄 `$LASTEXITCODE` 或驗證結果，最外層用 try/catch 把例外寫進 log。

### 階段 2　watchdog 改為狀態機（P1、P5、P7、P9）
- 依 4.5 重寫 `Invoke-PrivacyWatchdog`。
- 移除 PID 檔邏輯（P2 完成）。
- `graceSeconds` 缺值時的預設改為 10（D4）。

### 階段 3　還原流程（P3）
- 依 4.4 重寫成 `Invoke-DisplayRestore`。
- `Invoke-PrivacyOff`、`Invoke-PrivacyRestore`、watchdog 的內部路徑依 4.3 決策表包裝，全部在鎖內。
- 新增 `-Action restore`。

### 階段 4　watchdog 移出 Sunshine 程序樹（P4，依 D1）
- `privacy-ctl.ps1`：privacy-on 在鎖內寫入狀態檔後執行 `schtasks /run /tn RemoteDesktop-PrivacyWatchdog`；失敗就退回 `Start-Process` 並記 WARN。
- 重啟 Sunshine 改為 `Invoke-SunshineRestart`：`Restart-Service -Force`，之後輪詢 15 秒等 Running，沒起來就再 `Start-Service`，全程寫 log。
- `install.ps1`：
  - 新增 `Register-PrivacyWatchdogTask` / `Unregister-PrivacyWatchdogTask`（MultipleInstances 透過 `$settings.CimInstanceProperties['MultipleInstances'].Value = 3` 設為 StopExisting；`-ExecutionTimeLimit ([TimeSpan]::Zero)`）。
  - 在啟用防窺時註冊、停用時移除。

### 階段 5　privacy-on 接上新機制，並自動更新 normalCfg（P8）
- privacy-on 全部在鎖內執行，結束時寫入狀態檔。
- 在動任何螢幕設定**之前**：如果「VDD 不是 Active」而且「Active 的實體螢幕數量 ≥ physList 數量」，就 `/SaveConfig` 到暫存檔再取代 `normalCfg`；否則記 INFO 並略過，避免把壞掉的排列存進去。

### 階段 6　install.ps1 其他調整與文件
- 新增 `privacy-restore.bat`（`-Action restore`）；`RemoteDesktop-RestoreMonitors` 排程與選單 5「立即還原」改用它。`privacy-off.bat` 只給 undo 用。
- 設定檔的 `graceSeconds` 預設改為 10。
- 狀態頁顯示 watchdog 排程是否存在，以及 log 檔路徑。
- README（中英）更新流程圖、熱鍵說明（按住約半秒、遠端按下也會觸發，D3）、log 位置。
- 依 AGENTS.md 撰寫 `docs/adr/0001-privacy-watchdog-hosting.md`，記錄 D1 的選擇與理由。repo 目前沒有 `docs/adr/template.md`，會用最小格式：背景、限制、選項、決定、後果。

### 階段 7（依 D2）　單檔發行版內嵌 privacy-ctl
- `common/engine/bundle.ps1` 支援 `# @embed: <相對路徑>`，打包時把檔案內容以 here-string 指派給 `$EmbeddedFiles['privacy-ctl.ps1']`。
- `install.ps1`：sidecar 存在就讀 sidecar，否則寫出內嵌內容。
- 用 `ts pack remote-desktop` 驗證輸出能通過 parser 檢查，並確認內嵌內容與原檔一致。

---

## 6. 測試矩陣（在你的 Windows 主機上手動執行，每項都看 `privacy-ctl.log`）

| # | 情境 | 預期 | 對應 |
|---|---|---|---|
| T1 | 正常 Quit | 10 秒內實體亮起；Sunshine 沒有重啟（服務 PID 不變） | AC1 |
| T2 | 直接關 Moonlight 視窗 | grace 後還原；服務為 Running；再次連入會重跑 on | AC2 |
| T3 | 拔網路 15 秒 | 同 T2 | AC2 |
| T4 | 關視窗後 3 秒內重連 | 不還原、不重啟 | AC3 |
| T5 | 用 Moonlight「重新連線」造成 1 秒內斷線又重連 | 不還原（驗證 P1） | AC3 |
| T6 | 連線中 `taskkill /f /im sunshine.exe` | grace+5 秒內還原 | AC4 |
| T7 | 連線中按 Ctrl+Alt+Shift+R | 只重啟 Sunshine 一次；log 顯示第二個觸發略過重啟 | AC6 |
| T8 | 沒有連線時按熱鍵 | 畫面還原（冪等）；不重啟 | AC6 |
| T9 | 連線中重開機 | 登入後自動還原；狀態檔變成非 active | — |
| T10 | 把 `normalCfg` 改名後還原 | 走 fallback，實體成為主螢幕 | AC5 |
| T11 | `vddPnpId` 改成錯誤值後還原 | 實體仍亮；log 記錄 pnputil 失敗 | AC5、AC8 |
| T12 | 留一個假的舊 `privacy-watchdog.pid`（寫入記事本的 PID）後連入 | 記事本不會被關掉；舊檔被清除 | AC7 |
| T13 | 先連 Desktop 再立刻改連 Desktop (Tablet) | 只剩一個 watchdog（工作管理員確認） | — |
| T14 | 不重跑安裝，直接換上新的 privacy-ctl.ps1 | 排程不存在 → 退回 Start-Process，log 有 WARN，其他功能正常 | AC9 |
| T15（D2） | 用單檔發行版執行「啟用防窺模式」 | 成功寫出 privacy-ctl.ps1 | P11 |

靜態檢查：兩個檔案都要通過 `[System.Management.Automation.Language.Parser]::ParseFile` 且沒有錯誤。

---

## 7. 部署與相容性
- `install.ps1` 會把 `privacy-ctl.ps1` **複製**到 ToolsDir，所以修改後要在選單執行一次「啟用 / 重設防窺模式」才會生效。這一步會重新產生 bat 檔、設定檔與排程工作，也會重存一次 normalCfg。
- 舊的 `privacy-config.json` 可以直接被新版讀取；新欄位都有預設值。
- 舊的 `.stop` / `.pid` 檔會在新版第一次執行時清除。

## 8. 回滾
- 在選單執行「停用 / 還原防窺模式」會移除 prep-cmd 與所有排程工作。
- 用 git 還原 `privacy-ctl.ps1` / `install.ps1` 後重跑設定，就會回到舊版行為。

## 9. 這次不處理
- 改成依 Adapter 動態找出實體螢幕來 `/enable`、`/disable`。目前的驗證已改用 Adapter 判定；但 physList 依賴 `\\.\DISPLAYn` 編號，若重插螢幕後編號改變仍可能失準，等觀察到再處理。
- privacy-on 其他邏輯（解析度、縮放流程）。

---

## 10. 獨立審查後的修正（2026-12-07）

由沒參與實作的 agent 唯讀審查後，修正以下問題（各一個 commit）：

| 編號 | 問題 | 修正 |
|---|---|---|
| N1（高） | `File.Replace(..., $null)`：PowerShell 把 `$null` 轉成空字串，狀態檔第一次之後就寫不進去，P2、P6、E2、AC1、AC6 實際失效 | 改傳 `[NullString]::Value` |
| N2（中） | watchdog 從自己啟動時的 log 結尾讀起，privacy-on 執行期間的斷線會漏掉 | 開 session 時記錄 log 長度，watchdog 從那裡讀起 |
| N3（中） | 鎖外重啟 Sunshine，加上排程 StopExisting，可能在重啟途中結束 watchdog，或踢掉剛重連的 session | 排程改為 Parallel；重啟前若已有新 session 就略過（ADR-0001 第 5 節） |
| N4（中） | 最外層 try 讓任一步驟的例外中止整個還原 | 每個還原步驟以 `Invoke-Safely` 執行並記錄錯誤 |
| L1（低） | 手動還原沒檢查服務狀態，使用者停掉的 Sunshine 會被重新啟動 | 服務為 Running 才重啟 |
| L4（低） | 同一個工作階段殘留的內嵌內容蓋過開發版 | 腳本旁有 sidecar 時優先使用 sidecar |

接受不修：排程在使用者未登入時不會執行（推測，與串流桌面的前提一致）、升級當下舊 watchdog 可能多觸發一次、熱鍵同時觸發時畫面還原兩次（AC6 允許）、還原失敗時 session 仍標記為已關閉（僅記錄 log）。

