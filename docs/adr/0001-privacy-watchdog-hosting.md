# [ADR-0001] 以排程工作承載防窺 watchdog，脫離 Sunshine 程序樹

* **狀態 (Status)**: 已採納 (Accepted)，2026-12-07 修訂（多實例策略改為 Parallel，見第 5 節）
* **決策日期 (Date)**: 2026-12-07
* **參與者 (Deciders)**: Youchen Jiang / Claude（AI 代理人）
* **相關文件**: `docs/plans/2026-12-07-privacy-ctl-hardening.md`（P4、P5、P2）

---

## 1. 背景與核心痛點 (Context & Problem Statement)

`privacy-ctl.ps1 -Action watchdog` 負責處理「沒有正常 Quit」的情況：斷線逾時、Sunshine 崩潰、手動熱鍵。原本 watchdog 由 Sunshine 的 prep-cmd（privacy-on）以 `Start-Process` 帶起，所以是 Sunshine 程序樹的一部分。

根本矛盾：watchdog 的工作正是處理 Sunshine 出事的情況，生命週期卻綁在 Sunshine 身上。
- 斷線逾時後 watchdog 會呼叫 `Restart-Service SunshineService`。SunshineService 停止時通常會一併結束 sunshine.exe 的子孫程序，watchdog 可能在「停止」之後、「啟動」之前就被結束，導致 Sunshine 一直停著，遠端連不回來。
- Sunshine 崩潰後由服務復原機制重啟時，watchdog 也可能一起消失，本機螢幕就停在全黑。
- 單例靠 PID 檔加 `Stop-Process`，PID 被重用時會殺錯程序。

---

## 2. 決策考量與負面邊界 (Decision Drivers & Constraints)

* 🛑 **負面約束紅線 (Negative Constraints)**：
  - 不引入第三方依賴或常駐服務，只用 Windows 內建元件。
  - 不使用 Sunshine Web API（需要存放帳密）。
  - watchdog 必須在使用者的互動 session 中執行（要讀取熱鍵、要讓 `DisplaySwitch` / MultiMonitorTool 生效）。
  - 舊的安裝在重跑設定前不能壞掉。
* 🎯 **目標與驗收標準 (Acceptance Criteria)**：
  - Sunshine 停止或崩潰時，watchdog 仍然存活並能還原畫面。
  - watchdog 重啟 Sunshine 後，服務最終一定是 Running。
  - 任何時候只有一個 watchdog，而且不需要以 PID 殺程序。

---

## 3. 備選方案優缺點評估 (Considered Options)

### 方案 A: 排程工作承載 watchdog
* **概念架構**: install.ps1 註冊隨選執行的排程 `RemoteDesktop-PrivacyWatchdog`（目前使用者、Interactive、Highest、無執行時間上限、MultipleInstances = Parallel；原定 StopExisting，見第 5 節）。privacy-on 寫入 `privacy-state.json` 後執行 `schtasks /run`；watchdog 從狀態檔取得自己負責的 session。
* 👍 **優點**:
  - 由 Task Scheduler 啟動，完全不在 Sunshine 程序樹內，可以安全地重啟 Sunshine，也能在 Sunshine 崩潰後存活。
  - 舊 watchdog 依狀態檔的 sessionId 自行結束，不需要 PID 檔。
  - 沿用專案既有的 `RemoteDesktop-RestoreMonitors` 排程模式。
* 👎 **缺點**:
  - 需要修改 install.ps1，舊安裝要重跑一次「啟用 / 重設防窺模式」。
  - 新舊 watchdog 可能短暫並存（舊的會在 200ms 內自行結束）。

### 方案 B: watchdog 留在原處，只把重啟 Sunshine 交給排程工作
* **概念架構**: 新增 `RemoteDesktop-RestartSunshine` 排程，watchdog 逾時時以 `schtasks /run` 觸發重啟。
* 👍 **優點**:
  - 改動較小。
* 👎 **缺點**:
  - watchdog 仍可能隨 Sunshine 崩潰而消失，崩潰偵測失效。
  - 單例問題需要另外處理。

### 方案 C: 以 WMI `Win32_Process.Create` 啟動 watchdog
* **概念架構**: 透過 WMI 建立程序，脫離呼叫者的程序樹。
* 👍 **優點**:
  - 不需修改安裝流程。
* 👎 **缺點**:
  - 本機 WMI 建立的程序不在使用者的互動桌面，讀不到熱鍵，`DisplaySwitch` 也無效，違反負面約束。**不可行。**

---

## 4. 最終決策結果與妥協代價 (Decision Outcome & Trade-offs)

### 選擇方案
**選定：方案 A（排程工作承載 watchdog）**

### 決策理由 (Why this option?)
1. 從根本切斷 watchdog 與 Sunshine 的生命週期綁定，一次解決 P4（重啟時自我結束）與 P5（崩潰時消失）。
2. 靠狀態檔的 sessionId 讓舊 watchdog 自行結束，徹底移除以 PID 殺程序的做法（P2）。
3. 沿用專案既有的排程模式，沒有新增依賴。

### 妥協代價與負面影響 (Consequences & Tech Debt Accepted)
* ⚠️ **已知代價**:
  - 舊安裝在重跑設定之前，watchdog 仍以子程序方式啟動，P4、P5 的風險仍在。
  - 排程以 Interactive 登入類型執行，只有在使用者已登入時才能運作（與 Sunshine 串流桌面的前提一致）。
* 🛡️ **緩解措施**:
  - privacy-ctl 在排程不存在時退回舊的啟動方式，並在 `privacy-ctl.log` 寫入 WARN，方便發現尚未升級的安裝。
  - `Invoke-SunshineRestart` 在重啟後確認服務為 Running，否則補呼叫 `Start-Service`。

---

## 5. 修訂紀錄

### 2026-12-07：MultipleInstances 由 StopExisting 改為 Parallel
* **原因**：獨立審查指出，StopExisting 會在新 session 執行 `schtasks /run` 時由系統強制結束舊 watchdog。若舊 watchdog 正在重啟 Sunshine、剛好停在「服務已停止、尚未啟動」之間，SunshineService 會一直停著；這屬於正常停止，服務的失敗復原機制不會介入。
* **決定**：改用 Parallel，Task Scheduler 不再結束執行中的 watchdog；舊 watchdog 依 sessionId 自行結束。另外，重啟 Sunshine 前會重新讀取狀態，若已有新 session 就不重啟，避免把剛連上的用戶端踢掉。
* **影響**：已安裝的版本在重跑「啟用 / 重設防窺模式」前仍是 StopExisting。
