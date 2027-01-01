# 📜 Project Scaffold 演進與變更歷史 (Changelog & Architecture Evolution)

本文件完整記錄 `automation/project-scaffold` 從建立至今的架構演進脈絡。專案腳手架遵循「漸進式增強（Progressive Enhancement）」與「防禦性工程（Defensive Engineering）」原則，經歷了從最初的一鍵模板生成，逐步進化為支援雙層架構、企業安全管線、CI 錯峰保護、現代化環境治理，乃至認知層級的「寬進嚴出思考協議（Deliberation Gate）」。

---

## 🗺️ 演進歷程總覽 (Milestone Overview)

```
[v1.0 基礎奠基] 
  ├── 一鍵裝配 (Git Hook / 多語言 .gitignore / Commit 政策 / CI Workflows)
  └── PR-Agent AI 代碼審查與 CodeQL SAST 整合
         │
         ▼
[v2.0 企業級資安平台管線] 
  ├── PR Gate ➔ Post-Deploy ➔ Runtime 三層生命週期防護
  └── 整合 CycloneDX SBOM, Dependency-Track, DefectDojo, Faraday, Wazuh, OpenVAS
         │
         ▼
[v3.0 雙層架構與工程治理工具集] 
  ├── Archetypes (專案雛型) ➔ Features (可選模組) 雙層解耦
  ├── 動態 Scope 注入與 Commit Linter (防搭便車 Anti-Free-Riding)
  └── 模組化 PR 治理套件 (13 項自動化審核、診斷、發布與發散防護)
         │
         ▼
[v4.0 效能防禦、配額守門與錯峰排程] 
  ├── CD 解耦 (workflow_run) 與 Staging URL 零額度浪費守衛 (Zero-Waste)
  ├── 導入輕量 Nuclei CVE 巡檢 (~40s 極速掃描)
  └── Hash-based Jitter Scheduling (以專案名稱哈希實現分鐘/時段完全錯峰，防止 Self-DDoS)
         │
         ▼
[v5.0 現代化環境治理與單元庫支援] 
  ├── 支援 script-tool 雛型與 direct-push (免 PR 主幹原子推送模式)
  └── 支援 conda-env 模組 (Python 3.14 + Mamba/GPU 最佳化、env_tool 髒配置清洗與硬體健檢)
         │
         ▼
[v6.0 寬進嚴出與認知層思考網關 (當前版本)] 
  └── 注入 deliberation-gate.md (What/Why 優先、負面約束紅線、多方案 Trade-off、破除 XY Problem、主動反駁權)
```

---

## 🔖 詳細變更日誌 (Detailed Version Changelog)

### [v6.2.3] - 2026-12-26：Review Checklist 改為 agent 的自我檢查

> **核心痛點**：PR 模板把 Review Checklist 註明為「給審查者的提醒」，agent 因此只勾必填的 `External provider`，其餘五項留白，看不出到底有沒有檢查。

- **PR 模板** (`templates/github/pull_request_template.md`)：註解改為 agent 開 PR 前自己要做的檢查。做完才勾並寫下結果；沒做的不勾，並在同一行寫明原因。標題與六個項目不變。
- **Agent 規則** (`templates/agent-rules/git-discipline.md` 第 6 節)：新增同一規則，並說明 `External provider` 何時可勾，以及 `pr_helper.py generate` 的草稿只含這一項，其餘要從模板補上。
- **檢查工具不變**：`pr_preflight.py` 與 `policy.yml` 仍只強制 `External provider`，既有 PR 不會因此變紅。
- **已產生的 repo**：更新 `.github/pull_request_template.md`，並把第 6 節的新規則加進 `AGENTS.md` 與 `.agent/rules.md`。

### [v6.2.2] - 2026-12-12：沒有東西可推時 pre-push 不再報錯

- **`pre-push`**：沒有新東西可推時（`Everything up-to-date`、`git push --tags` 沒有新 tag），Git 仍會執行 hook，但 stdin 是空的。舊版把這當成錯誤並印出 `Git provided no pushed ref updates`，看起來像推送失敗。現在改為印一行 `No ref updates to push; nothing to check.` 並以 0 結束；有實際 ref 更新時的檢查完全不變（刪除分支／tag 仍被擋）。
- **測試**：`tests/test_pre_push_hook.py` 新增空推送、沒有新 tag 的 `--tags`、刪除分支仍被擋、空推送之後的真推送仍會被 lint 四個案例。
- **結尾提示的首個 commit** (`scaffold_engine.py`)：舊提示只印標題，照著做會被新的 `commit-msg` 擋下（沒有英文編號內文）。現在分成兩步印出：`git add -A`，以及完整可執行的 `git commit -m "標題" -m "1. …" -m "2. …"`（不用 `&&`，Windows PowerShell 5.1 無法解析；訊息不含 `"`、`$`、反引號，各 shell 的雙引號都安全），與 `--publish` 使用同一份訊息；`tests/test_publish.py` 新增測試，確認每種 archetype 的提示訊息都能通過 `lint_commits.validate_message`。
- **`chained-prs.md`**：驗證指令原本以 `&&` 串接，改為逐行列出。
- **已產生的 repo**：把新版 `scripts/hooks/pre-push` 複製進去，再重新執行 `scripts/install-hooks.py`。

### [v6.2.1] - 2026-12-12：Windows 可用的 Git Hook 與 policy.yml 修正

- **`policy.yml`**：direct-push 流程不會產生 `tools/pr_preflight.py`，但 workflow 仍會執行它，所以每個 PR 都失敗（不是 `actions/github-script` v9 的問題）。現在沒有該工具時，產生器會移除「PR body 契約」兩個步驟。
- **Git hook**：`commit-msg` 與 `pre-push` 改為 POSIX `sh`（Windows 的 Git 自帶，不再誤用 WSL 的 bash）。檢查規則只留在 `tools/lint_commits.py`（新增 `--message-file`）。
- **找 Python**：依序嘗試 `HOOK_PYTHON`、`git config hooks.python`、`python3`、`python`、`py -3`，會略過 Microsoft Store 假檔；找不到就明確報錯並擋下，不會跳過檢查。
- **已產生的 repo**：重新執行 `scripts/install-hooks.py`（或 `npm install`）前，需先把新版 `scripts/hooks/commit-msg`、`scripts/hooks/pre-push`、`tools/lint_commits.py` 複製進去；direct-push repo 另需刪除 `policy.yml` 中兩個 PR body 步驟。
### [v6.2.0] - 2026-12-07：授權分級依流程產生
> **核心痛點**：`core.md` 的授權分級每種流程都會放進去，但 Tier 3／Tier 4 是照 PR 流程寫的（「在 feature branch 上 commit」、「agent 不可 merge 進 main」）。direct-push 專案同時拿到 `direct-trunk.md` 的「直接在 main 工作」，兩份規則互相矛盾：agent 照 Tier 3 開了分支，又被 Tier 4 擋住不能併回 main。

* **流程區塊** (`scaffold_engine.py`)：新增 `render_flow_blocks`，規則模板中的 `<!-- flow:pr -->`／`<!-- flow:direct-push -->` 區塊只在專案流程相符時保留，標記本身不會出現在產出的 `AGENTS.md`。
* **授權分級** (`templates/agent-rules/core.md`)：PR 流程維持原文；direct-push 改為 Tier 3「在 main 上 commit／push（不開分支，commit 與 push 分開授權）」、Tier 4「force push、改寫已推送的歷史、刪除遠端 ref」。另外說明誤開的分支可在授權下以 `git merge --ff-only` 併回 main。
* **命名衝突** (`direct-trunk.md`、`git-discipline.md`)：檔案分類原本也叫「Tier 1–4」，與授權分級同名，改為 Category A–D。
* **測試**：`tests/test_scaffold_e2e.py` 新增流程區塊的單元測試，以及兩種流程各自只產生自己授權分級的 e2e 測試。
* **既有專案**：重新產生 `AGENTS.md`／`.agent/rules.md` 才會套用。

### [v6.1.2] - 2026-11-26：`pr_tool verify` 終於能用
> **核心痛點**：`pr_tool` 的 review／threads／verify 一直因 GraphQL 查詢多一個 `}` 而失敗；修好後才發現 `verify` 從不讀 PR 說明，且必要檢查寫死了 Clickra 的 job 名稱，導致用模板建立的 repo 永遠「不能合併」。

* **GraphQL 查詢** (`templates/tools/pr_tool.py`)：刪掉 review-thread 查詢多出的 `}`；測試攔下實際送出的查詢並檢查括號配對（原有測試全用假回應，所以一直沒抓到）。
* **讀取 PR 說明**：`inspect` 補上 `body` 欄位，`verify` 才能依說明判斷 top-level review finding 是否已處理。
* **必要檢查** (`templates/tools/pr_verification.py`)：預設改為模板 workflow 實際回報的 `PR and Commit Policy Validation` 與 `Continuous Integration`（加上外部分析器），移除 Clickra 專屬的 `PR and commit policy`、`PR governance script tests`；專案可在 `tools/project.json` 的 `required_checks` 列出自己的檢查，`PR_REQUIRED_CHECKS` 仍可覆寫。
* **worktree 推送** (`templates/git/hooks/pre-push`)：從 linked worktree 推送時 git 會以絕對路徑匯出 `GIT_DIR`，測試在暫存 repo 裡的 `git init`／`config`／`add` 因此改寫了真正 repo 的設定（`core.bare=true`、測試用身分）。hook 一開始就清掉 `GIT_DIR` 等位置變數。
* **repo hygiene** (`templates/tools/repo_hygiene.py`)：linked worktree 的 `.git` 是檔案，不再被當成多餘的根目錄檔案。

### [v6.1.1] - 2026-11-26：修正規範誤判與 CI 排隊
> **核心痛點**：用模板建立的 sec-range-kit 在遷移時連續踩到模板本身的問題：PR 說明中正確寫在反引號裡的 Windows 路徑被當成格式錯誤擋下、名稱含 `memory` 的一般文件被當成治理文件、hook 測試在 Linux 上形同沒測，以及同一個 PR 連推時舊的 CI 仍跑完。

* **PR 說明檢查** (`templates/github/workflows/policy.yml`)：比對「跳脫字元殘留」前先移除程式碼區塊與反引號內容，`` `C:\Tools\DFIR` `` 這類路徑不再被誤判；裸露的 `\npm test\` 仍會被擋下。
* **職責分離檢查** (`templates/tools/lint_commits.py`)：治理文件改以完整路徑段比對（`memory.md`、`docs/handover.md`、`.agent/` 目錄），`docs/disk-and-memory.md` 不再被誤判。
* **CI 併發** (`templates/github/workflows/ci.yml`)：加入 `concurrency`，同一個 PR 的新推送會取消仍在跑的舊一輪；推送到 `main` 不取消。
* **測試**：`tests/test_pre_push_hook.py` 複製 hook 後設定 0755（Linux 上的 git 會略過沒有執行權限的 hook）；`templates/tests/test_lint_commits.py` 與 `tests/test_scaffold_e2e.py` 涵蓋上述修正。

### [v6.1.0] - 2026-11-25：第一次推送 (Bootstrap) 與 `--publish`
> **核心痛點**：`pr` 流程的 `pre-push` 一律攔截直推 `main`，但新 repo 的遠端是空的、沒有 PR 可開，第一次推送只能用 `--no-verify` 整個略過 hook，連 commit lint 與測試都一併跳過。

* **`pre-push` 放行 Bootstrap 推送** (`templates/git/hooks/pre-push`)：
  1. 只在推送目標為 `main`/`master`、遠端該分支不存在，且 `git ls-remote --heads` 顯示遠端**完全沒有分支**時放行；查詢失敗一律視為非空並攔截。
  2. 略過 PR 說明檢查（尚無 PR），但 `lint_commits.py --range <pushed oid>` 檢查所有 commit，專案測試照跑。
* **`scaffold_engine.py --publish private|public`**（`Initialize-Project.ps1 -Publish`）：以固定訊息 `chore(setup): scaffold project from the <archetype> template` 建立第一個 commit、以 `gh repo create` 建立 repo（`origin` 已存在則略過），再以 `refs/heads/main:refs/heads/main` 推送。
* **腳手架結束印出下一步**：手動 commit／建 repo／第一次推送的指令，`pr` 流程另建議開啟 GitHub Ruleset 保護 `main`。
* **測試**：`tests/test_pre_push_hook.py`（空遠端放行、壞 commit 仍被 lint 攔下、遠端已有其他分支或已有 `main` 時攔截）與 `tests/test_publish.py`（所有 archetype 的訊息合規、端到端 publish 推到本機 bare repo）。

### [v6.0.0] - 2026-11-14：寬進嚴出思考協議 (Deliberation Gate) 與 ADR 決策框架
> **核心痛點**：AI 容易陷入「微管理陷阱」，使用者過早指定「怎麼做（How）」而扼殺架構空間；AI 預設過度順從，不敢反駁過度設計或陷入 XY Problem；此外，重大架構選型缺乏持久化的決策記錄，方案優缺點容易隨工作階段遺失。

* **新增 `deliberation-gate.md` 規範範本** (`templates/agent-rules/deliberation-gate.md`)：
  1. **What & Why over How**：將需求轉化為清晰目標與可測試驗收標準，抽離過度死板的實作步驟。
  2. **負面邊界（Negative Constraints）**：改以「禁止額外付費、不可破壞現有 Schema、資源預算上限」等紅線進行限制，在邊界內賦予 AI 充足架構自由度。
  3. **強制前置架構發散（Deliberation Gate）**：非瑣碎變更必須先提出 2~3 種取向的方案（極簡 MVP、穩健擴充、實用取向），並分析複雜度、維護成本與 Trade-off，經人類決策後才動手寫代碼。
  4. **破除 XY Problem**：主動識別使用者提出的代碼 Workaround 背後的根本限制，優先解決真痛點。
  5. **主動反駁權（Challenge Assumptions）**：正式授權 AI 主動質疑過度設計、邏輯矛盾與脆弱架構。
* **導入新專案 ADR 架構決策記錄框架** (`templates/docs/adr/`)：
  - 為所有新專案預載標準 ADR 目錄：`docs/adr/README.md`、`template.md` 與種子決策 `0001-record-architecture-decisions.md`。
  - ADR 範本強制規定必須具備「負面約束紅線」、「2~3 種備選方案優缺點評估」與「最終 Trade-off 妥協代價」。
  - 與 `deliberation-gate.md` 聯動，要求 Agent 在確認架構方向後主動將方案優缺點分析沉澱至 `docs/adr/`。
  - `Initialize-Project.ps1` 自動裝配 ADR 結構，並於重複執行時安全保留既有決策檔案。
* **全專案 Archetype 預設裝配**：
  - 更新 `presets.json`，將 `deliberation-gate.md` 與 ADR 體系普及至全部 6 種專案雛型（`web-spa`, `backend-api`, `desktop-app`, `sec-research`, `minimal`, `script-tool`）。

---

### [v5.0.0] - 2026-11-01 ~ 2026-11-13：現代化環境管理與免 PR 主幹模式
> **核心痛點**：跨平台開發常因 Conda/Pip 髒配置與 CUDA 驅動不符導致環境崩潰；個人腳本庫與 Monorepo 每次提交都被強迫開 PR，流程過度冗贅。

* **新增 `conda-env` 擴充模組**：
  - 支援 Python 3.14 最新標準，按 Archetype 自動分發 `environment.ai.yml`、`environment.api.yml` 與 `environment.tool.yml`。
  - 注入 `tools/env_tool.py` 輔助工具：具備硬體/GPU/Mamba 診斷、一鍵跨平台建立環境、自動清洗 PyTorch/CUDA 與 pip prefix 髒設定。
  - 隨附完整測試套件 `tests/test_env_tool.py`。
* **新增 `script-tool` Archetype 與 `direct-push` 模組**：
  - 專為腳本庫、自動化工具與 Monorepo 設計。
  - 注入 `direct-trunk.md` Agent 規則，替換 PR 流程為「嚴格原子化提交（The Revert Test）+ 主幹直接推送（Direct Trunk Push）」。
  - 腳手架自動配置 `git config repo.directPush true`，且 GitHub Actions `policy.yml` 同步放行 push 事件。

---

### [v4.0.0] - 2026-10-05：CI 效能解耦、配額守門與錯峰排程 (Jitter Scheduling)
> **核心痛點**：Merge 後安全掃描卡在 CD 前置；OpenVAS 輪詢超時燒乾 GitHub Actions 配額；多個專案同時在每週一或每月 1 號集體執行定時掃描，引發 Concurrency 塞車與目標主機 Self-DDoS。

* **CD 解耦與 Zero-Waste 守衛** (`f3fcc94`)：
  - `post-merge-security.yml` 改用 `workflow_run` 監聽 CD/Deploy 成功完成事件，彻底與程式碼 push 解耦。
  - 加入秒級 URL 守衛：未設定 `STAGING_URL` 時秒級略過，0 耗費 Runner 額度。
  - OpenVAS 輪詢時間縮緊至 25 分鐘，避免卡死 Runner。
* **導入輕量 Nuclei 定期安全巡檢** (`a984495`)：
  - 新增 `nuclei-scan.yml`，針對 CVE 與危險設定進行高精準弱點掃描（耗時約 40 秒）。
  - 自動輸出 SARIF 格式無縫對接 GitHub Code Scanning 警示。
* **Hash-Based Jitter 錯峰排程機制** (`166e5d2`)：
  - 於 `Initialize-Project.ps1` 實作依專案名稱字串哈希 (`GetHashCode()`) 演算法。
  - 自動為不同專案生成隨機但確定性的排程（每月第 1~28 天、UTC 1~4 點、0~58 分；每週 1~7 天不同時段），杜絕多專案併發衝撞。

---

### [v3.0.0] - 2026-09-15 ~ 2026-10-04：雙層架構 (Archetypes & Features) 與 PR 治理套件
> **核心痛點**：過去 Preset 過於僵硬，無法自由組合；AI 提交代碼時常將文檔、記憶與功能代碼混在一起（搭便車 Free-Riding）；PR 格式混亂。

* **雙層架構全面重構** (`b12836e`, `46a70fa`)：
  - 抽象出基礎專案雛型：`web-spa`, `backend-api`, `desktop-app`, `sec-research`, `minimal`。
  - 抽象出可選擴充模組：`strict-linting`, `chained-prs`, `sec-enterprise`。
  - `Initialize-Project.ps1` 支援互動式選單、參數指定與動態白名單 Scope 注入 (`8efc0e3`)。
* **工程規範與防搭便車稽核器 (`lint_commits.py`)** (`b48f633`, `0dbf263`)：
  - 檢驗 Conventional Commits、字元上限 $\le 72$、禁句點、禁模糊字詞。
  - 採用 `git diff-tree` 實作 **Anti-Free-Riding**：嚴格禁止在單一 Commit 內混雜治理文件（`MEMORY.md`, `.agent/*`）與核心代碼。
* **全方位 PR 治理與輔助工具集 (`tools/pr_*.py`)** (`c06f6ba`, `865bab4`, `621d5c8`)：
  - 建立包含預檢、發布、審查、驗證、防發散等完整生命週期工具，Cognitive Complexity 經重構控制在 15 以下。
* **鏈式 PR 指引 (`chained-prs.md`) 與 嚴格代碼規範 (`strict-linting`)**：
  - 規範滾動 Rebase 技巧與 force-with-lease 邊界。
  - 注入 ESLint 嚴格規則（禁非空斷言、禁巢狀三元、命名長度防禦）。

---

### [v2.0.0] - 2026-09-02 ~ 2026-09-10：企業級全生命週期安全整合
> **核心痛點**：安全工具零散，無法在現代 DevOps 流程中建立統一資產清單與漏洞追蹤平台。

* **三層安全生命週期定義** (`SECURITY-CI.md`)：
  - **PR Gate**：`policy.yml`, `trufflehog.yml`, `codeql.yml`, `sbom.yml`。
  - **Post-Merge Security**：`post-merge-security.yml`, `zap-scan.yml`。
  - **Runtime Monitoring**：`wazuh-health.yml` 24/7 Agent 巡檢。
* **企業級安全平台對接 Workflows**：
  - `sbom.yml`：Syft 生成 CycloneDX SBOM，自動推送 Dependency-Track。
  - `defectdojo-upload.yml`：聚合 ZAP / SARIF 掃描報告。
  - `faraday-upload.yml`：滲透測試協作平台報告串接。
  - `wazuh-health.yml`：JWT 驗證 Wazuh Manager 端點代理健康度。

---

### [v1.0.0] - 2026-09-01：專案腳手架誕生
> **核心痛點**：新專案啟動時需重複配置 Git Hooks、Agent 規範、CI 政策與權限邊界。

* **初始化引擎**：
  - 推出 PowerShell 自動化部署腳本 `Initialize-Project.ps1`。
  - 支援 Windows / Linux CRLF 相容處理。
* **Agent 三階網關與記憶協議**：
  - 建立 `core.md`（只讀、本地編輯、分支變更、PR 合併四階授權隔離）。
  - 建立 `memory-protocol.md` 與持久化 `MEMORY.md` 規範。
  - 建立防暴力除錯協議（Stop Guessing & Brute Force）。
* **Git 與 CI 基底**：
  - 部署標準多語言 `.gitignore`、`.gitmessage.txt` 與 `.editorconfig`。
  - 部署 `.git/hooks/commit-msg` 與 GitHub Actions `policy.yml`。
  - 整合 `pr_agent.yml` 提供 AI 自動代碼 Review。
