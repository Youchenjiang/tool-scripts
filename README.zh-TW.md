# tool-scripts - 實用自動化、資安與工程腳本工具集

[Read English Version](README.md)

[![GitHub](https://img.shields.io/badge/GitHub-tool--scripts-blue)](https://github.com/Youchenjiang/tool-scripts)
[![Release](https://img.shields.io/github/v/release/Youchenjiang/tool-scripts)](https://github.com/Youchenjiang/tool-scripts/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Python](https://img.shields.io/badge/Python-3.8+-blue.svg)](https://www.python.org/downloads/)

> 精選實用的 PowerShell、Python 與 Node.js 工具集與環境引導器，涵蓋資安逆向、自動化工作流與日常工程任務。本專案為 [kb-methods](https://github.com/Youchenjiang/kb-methods) 的姊妹專案。

## 專案簡介

Script List 是一個精選的實用腳本與自動化工具集。作為 Method-List 的姊妹專案:

- **[Method-List](https://github.com/Youchenjiang/Method-List)**: 📚 技術知識庫(文檔)
- **Script-List**: 🛠️ 實用腳本工具(可執行程式)

**Method-List 教你「怎麼做」,Script-List 提供「直接用的工具」。**

## 🧩 模組化架構與單檔熔合打包器 (`ts` CLI)

本倉庫採用「微服務共用庫 (`common/lib/`) ＋ 單檔智慧熔合打包器 (`common/engine/bundle.ps1`) ＋ 總指揮官 CLI (`ts.bat`)」架構：

- **總指揮官 (`ts.bat`)**：
  - `ts` — 開啟互動式總控台選單。
  - `ts doctor` — 一鍵全機環境健檢（JDK 21 / JDK 25 雙版本隔離、Miniforge/Conda、`aria2c`、`git`/`gh`、雙捷徑狀態）。
  - `ts list` — 列出全倉庫 6 大領域（`ai`、`automation`、`data`、`media`、`security`、`text`）工具。
  - `ts run <tool>` — 啟動任何 PS1/Python/Node 工具（自動建置隔離 `.conda` / `npm` 環境）。
  - `ts pack <tool|--all>` — 自動解析 `# @use` / `# @use-py` 標註，熔合產出**單一自包含 `.ps1` / `.py`** 與**單一雙棲 `.bat`**（下載即雙擊執行，免解壓 `.zip`）。
- **雲端一行直裝（免 Git Clone）**：
  ```powershell
  irm https://github.com/Youchenjiang/tool-scripts/releases/latest/download/ts.ps1 | iex
  # 或直接啟動單一資安工具：
  irm https://github.com/Youchenjiang/tool-scripts/releases/latest/download/ida.ps1 | iex
  irm https://github.com/Youchenjiang/tool-scripts/releases/latest/download/ghidra.ps1 | iex
  irm https://github.com/Youchenjiang/tool-scripts/releases/latest/download/burp.ps1 | iex
  ```
- **分層共用庫 (`common/lib/`)**：
  - `ps/`：`Downloader`、`JavaEnv`、`CondaEnv`、`Shortcut`、`PathScanner`、`Tui`。
  - `py/` & `js/`：跨領域共用的檔案蒐集、CLI 檢查與網路重試基礎模組。

## 目錄

- [Script List - 實用 Python 與 Shell 腳本工具集](#script-list---實用-python-與-shell-腳本工具集)
  - [專案簡介](#專案簡介)
  - [目錄](#目錄)
  - [資料夾結構](#資料夾結構)
  - [🚀 快速開始](#-快速開始)
    - [環境需求](#環境需求)
    - [安裝步驟](#安裝步驟)
  - [使用指南](#使用指南)
  - [🤝 參與貢獻](#-參與貢獻)
  - [📜 授權條款](#-授權條款)
  - [🔗 相關專案](#-相關專案)
  - [👤 作者](#-作者)
  - [⭐ 支持專案](#-支持專案)

## 資料夾結構

```
tool-scripts/
├── README.md
├── README.zh-TW.md
├── ts.bat                      # Windows 總指揮官 CLI 入口
├── ts.ps1                      # 總指揮官 CLI 與互動主控台
├── common/                     # 共用微服務庫與單檔熔合打包引擎
│   ├── engine/bundle.ps1       # AST 相依解析與雙棲單檔打包器
│   └── lib/{ps,py,js}/         # PowerShell / Python / Node.js 共用組件
├── LICENSE
├── .gitignore
├── documents/                  # 文件與格式轉換
│   ├── pdf-printer/                # Windows 底層直接送印工具 (防瀏覽器預覽 OOM 卡死)
│   ├── survey-scan-verifier/       # 問卷影像辨識與 CSV 校對修正工具
│   ├── aac-to-mp3/                 # AAC/M4A 轉 MP3 高效音訊轉檔工具
│   ├── image-to-pdf/               # 圖片轉 PDF 工具
│   ├── mhtml-to-pdf/               # MHTML 轉 PDF 工具 (Google 簡報)
│   ├── pdf-merger/                 # PDF 合併工具
│   ├── pdf-to-md/                  # PDF 轉 Markdown（含表格與圖檔）
│   ├── pdf-to-pptx/                # PDF 轉可編輯 PowerPoint 工具 (平面化頁面支援 OCR)
│   ├── ppt-to-pdf/                 # PPT 轉 PDF 工具
│   ├── pdf-contrast-enhancer/      # PDF 掃描筆跡加深與對比度增強工具 (防黑白列印淡化)
│   ├── md-to-ieee-docx/            # Markdown 轉 IEEE 雙欄論文格式 Word (.docx) 工具
│   ├── md-toolkit/                 # Markdown 綜合處理工具箱（TXT/HTML轉檔、代碼提取、目錄生成）
│   ├── zh-text-converter/          # 中文簡繁轉換工具
│   ├── base64-converter/           # Base64 編解碼工具
│   └── hex-to-ascii/               # Hex 轉 ASCII 轉換工具
├── web/                        # 網路抓取、同步與通知
│   ├── discord-news-bot/           # Discord 定時新聞推送機器人
│   ├── github-stars-sync/          # GitHub 收藏清單自動歸類與同步工具
│   ├── url-health-checker/         # 網址連線可用性與 HTTP 狀態碼批次檢驗工具
│   ├── hyread-scraper/             # HyRead 電子書文字抓取與轉檔工具
│   ├── image-downloader/           # 圖片下載與 PDF 轉換工具
│   ├── cybersec-slide-downloader/  # CYBERSEC 2026 簡報下載器
│   ├── hacker-news-scraper/        # Hacker News 新聞爬取器
│   └── cylab-challenge-exporter/   # CyLab Security Academy 題目匯出與刷題進度產生器
├── teaching/                   # 助教與教學工作
│   ├── eeclass-grading-kit/        # eeclass 作業包整理、字型檢查與評分記錄工具組
│   ├── exam-seating-planner/       # 考場座位安排與投影座位表產生工具
│   ├── grade-recorder/             # 學生成績登記、學號衝突消解與美化 Excel 導出工具
│   ├── eeclass-certificate-checker/ # eeclass 證書與實作作業核對工具
│   ├── lesson-plan-builder/        # 由 YAML 內容檔產生教案 Word 檔
│   └── photo-splitter/             # 學生照片自動分割工具
├── setup/                      # 安裝與系統維護
│   ├── tapster/                    # 輕量化輸入自動化工具 (打字、長按、連點)
│   ├── bannerlord-mod-checker/     # 騎馬與砍殺 2 模組漢化語系檢查工具
│   ├── explorer-hang-fixer/        # Windows 檔案總管凍結與死鎖一鍵修復工具
│   ├── burpsuite-pro-installer/    # Burp Suite Pro 一鍵自動化安裝與 JDK 21 隔離啟動器
│   ├── ghidra-installer/           # Ghidra 12.2 + OpenJDK 25 LTS 無黑窗靜音引導器
│   ├── ida-pro-installer/          # IDA Pro 9.1 .conda + idapyswitch + idalib 與補丁工具箱
│   ├── remote-desktop-installer/   # 遠端桌面隱私與虛擬螢幕一鍵安裝工具
│   └── sqlmap-installer/           # 原生 Windows 環境 sqlmap 一鍵安裝與系統 PATH 設定工具
├── security/                   # 安全性與分析工具
│   ├── a2-paper-reproduction/      # A2: Agentic Android Analysis 漏洞分析復現
│   ├── android-intent-dast-suite/  # Android Intent 重定向 DAST 掃描器與漏洞靶場工具組
│   ├── password-security-checker/  # 密碼安全檢查工具 (HIBP API)
│   ├── pdf-password-cracker/       # PDF 密碼破解與加密分析工具 (MD5+RC4 高速多行程)
│   ├── frida-apk-tool/             # Android APK 修補與 Frida Hook 工具組
│   ├── local-https-cert-helper/    # 本地 HTTPS 自簽憑證測試與生成助手
│   ├── domain-cert-auditor/        # 網域資產與 SSL/TLS 憑證自動化資安稽核工具
│   ├── link-tracer/                # 可疑連結逐站拆解工具 (本機網頁操作，產出分析報告)
│   └── windows-endpoint-triage/    # Windows 本機端點快速應急鑑識與威脅獵捕工具
└── dev/                        # 開發輔助
    ├── openai-chat/                # OpenAI 對話工具，支援自訂人設
    ├── code-split/                 # 程式碼分割打包工具
    ├── git-branch-split/           # 依檔案路徑把混裝分支拆成主題分支
    ├── project-scaffold/           # 工程規範與 CI/CD 一鍵腳手架
    ├── slide-deck-auditor/         # 投影片排版與語意自動審查工具 (防死空間/黑邊/倒置用色)
    ├── window-capturer/            # 依指定尺寸擷取程式視窗
    └── app-startup-benchmark/      # 桌面程式啟動時間與記憶體量測
```

## 🛠️ 可用工具

實用腳本工具（依功能分類）：

### 📄 文件與格式轉換
- **Windows 底層直接送印工具** ([documents/pdf-printer/](documents/pdf-printer/)) - 繞過 Chrome/Edge 瀏覽器預覽行程記憶體溢位問題，使用 Windows .NET 底層逐頁直接送入印表機列印。 → [詳細說明](documents/pdf-printer/README.zh-TW.md)
- **問卷影像辨識與校對工具** ([documents/survey-scan-verifier/](documents/survey-scan-verifier/)) - 用於將實體問卷掃描圖自動辨識，並與現有 CSV 資料自動比對、偵測風險與修正的工具。 → [詳細說明](documents/survey-scan-verifier/README.zh-TW.md)
- **AAC 轉 MP3 高效音訊轉檔工具** ([documents/aac-to-mp3/](documents/aac-to-mp3/)) - 高效多執行緒音訊轉檔工具，支援 AAC、M4A、ADTS 批次轉高品質 MP3 並保留完整 ID3 歌曲資訊。 → [詳細說明](documents/aac-to-mp3/README.zh-TW.md)
- **MHTML 轉 PDF 轉檔工具** ([documents/mhtml-to-pdf/](documents/mhtml-to-pdf/)) - 將 Google 簡報匯出的 MHTML 檔案轉換為零留白 16:9 PDF。支援 GUI 選擇器與離線模式。 → [詳細說明](documents/mhtml-to-pdf/README.md)
- **PDF 合併工具** ([documents/pdf-merger/](documents/pdf-merger/)) - 將多個 PDF 檔案按自定義順序合併為單一文件的簡單工具。 → [詳細說明](documents/pdf-merger/README.md)
- **PDF 轉 Markdown 工具** ([documents/pdf-to-md/](documents/pdf-to-md/)) - 將 PDF（特別是學術論文）轉為 Markdown，含表格與剪裁出的圖檔。 → [詳細說明](documents/pdf-to-md/README.zh-TW.md)
- **PDF 轉可編輯 PowerPoint 工具** ([documents/pdf-to-pptx/](documents/pdf-to-pptx/)) - 把 PDF 每頁重建成可編輯投影片：文字框、原生形狀與去背圖片；平面化或掃描的頁面以 OCR 辨識文字，並把背景拆成色塊與圖片圖層。 → [詳細說明](documents/pdf-to-pptx/README.zh-TW.md)
- **圖片轉 PDF 工具** ([documents/image-to-pdf/](documents/image-to-pdf/)) - 將指定目錄中的所有圖片自動合併為一個 PDF 文件。 → [詳細說明](documents/image-to-pdf/README.md)
- **PPT 轉 PDF 工具** ([documents/ppt-to-pdf/](documents/ppt-to-pdf/)) - 批次將 PowerPoint 簡報 (.pptx) 轉換為 PDF 格式。 → [詳細說明](documents/ppt-to-pdf/README.md)
- **PDF 筆跡加深與對比度增強工具** ([documents/pdf-contrast-enhancer/](documents/pdf-contrast-enhancer/)) - 針對手寫簽名、藍色原子筆與淺灰筆跡執行自動白點漂白與伽馬加深，解決黑白雷射印表機半色調淡化問題。 → [詳細說明](documents/pdf-contrast-enhancer/README.zh-TW.md)
- **MD 轉 IEEE 雙欄論文 Word (MD to IEEE DOCX)** ([documents/md-to-ieee-docx/](documents/md-to-ieee-docx/)) - 將 Markdown 轉換為 IEEE 雙欄論文排版 `.docx`（標楷體＋Times New Roman 9.5pt、學術三線表、寬表與寬圖自動跨欄）。 → [詳細說明](documents/md-to-ieee-docx/README.zh-TW.md)
- **Markdown 工具箱 (Markdown Toolkit)** ([documents/md-toolkit/](documents/md-toolkit/)) - 輕量、零依賴的 Markdown 綜合處理工具箱（TXT/HTML 轉檔、智慧斷句排版、代碼區塊提取、目錄生成）。 → [詳細說明](documents/md-toolkit/README.zh-TW.md)
- **文字轉換工具 (簡繁中文)** ([documents/zh-text-converter/](documents/zh-text-converter/)) - 可選擇性的中文簡繁轉換工具組，提供轉換前審核工作流程與 JSON 設定。 → [詳細說明](documents/zh-text-converter/README.md)
- **Base64 轉換工具** ([documents/base64-converter/](documents/base64-converter/)) - 支援字串與檔案的 Base64 編解碼工具。 → [詳細說明](documents/base64-converter/README.md)
- **Hex 轉 ASCII 轉換工具** ([documents/hex-to-ascii/](documents/hex-to-ascii/)) - 將十六進位字串轉換為對應的 ASCII 文本。 → [詳細說明](documents/hex-to-ascii/README.md)

### 🌐 抓取、同步與通知
- **Discord 新聞推送機器人** ([web/discord-news-bot/](web/discord-news-bot/)) - 定時抓取 The Hacker News 並將未推送過的文章送到指定 Discord 頻道，支援持久化去重、排程設定、Embed 與 slash commands。 → [詳細說明](web/discord-news-bot/README.md)
- **GitHub 收藏清單同步工具** ([web/github-stars-sync/](web/github-stars-sync/)) - 根據 Markdown 的分類標題，自動將專案收藏並分類至 GitHub 星標收藏清單（Star Lists）中。 → [詳細說明](web/github-stars-sync/README.zh-TW.md)
- **網址存活與狀態碼檢測工具** ([web/url-health-checker/](web/url-health-checker/)) - 高併發檢測 URL 連線狀態、轉址與 HTTP Code 的 Python 工具。 → [詳細說明](web/url-health-checker/README.zh-TW.md)
- **HyRead 電子書文字抓取工具** ([web/hyread-scraper/](web/hyread-scraper/)) - 透過 Chrome DevTools Protocol 穿透 iframe 抓取 HyRead 圖書館電子書文字，並提供 TXT 轉 Markdown 工具。 → [詳細說明](web/hyread-scraper/README.zh-TW.md)
- **Image Downloader & PDF Converter** ([web/image-downloader/](web/image-downloader/)) - 批次下載網路圖片並自動合併為 PDF 文件。支援自動偵測與智能排序功能。 → [詳細說明](web/image-downloader/README.md)
- **CYBERSEC 2026 簡報下載器** ([web/cybersec-slide-downloader/](web/cybersec-slide-downloader/)) - 用於從 CYBERSEC 2026 大會 API 爬取與批次下載所有議程簡報的 Node.js 實用工具。 → [詳細說明](web/cybersec-slide-downloader/README.zh-TW.md)
- **Hacker News 新聞爬取器** ([web/hacker-news-scraper/](web/hacker-news-scraper/)) - 用於自動爬取 `thehackernews.com` 最近三週新聞內文並儲存為 Markdown 的 Node.js 實用工具。 → [詳細說明](web/hacker-news-scraper/README.zh-TW.md)
- **CyLab 題目匯出與刷題進度產生器** ([web/cylab-challenge-exporter/](web/cylab-challenge-exporter/)) - 導出 CyLab Security Academy (picoCTF) 全站題目並生成進度勾選清單。 → [詳細說明](web/cylab-challenge-exporter/README.zh-TW.md)

### 🎓 助教工作
- **eeclass 助教評分工具組** ([teaching/eeclass-grading-kit/](teaching/eeclass-grading-kit/)) - 整理 eeclass 作業包（集中附件、每人一份提取文字）、檢查 PDF 字型、為每位學生存子代理覆核記錄並匯出成績表；附評分流程與子代理檢驗提示範本。 → [詳細說明](teaching/eeclass-grading-kit/README.zh-TW.md)
- **考場座位安排工具** ([teaching/exam-seating-planner/](teaching/exam-seating-planner/)) - 照實際教室格局（方格教室或從 PowerPoint 平面圖讀取的不規則教室）安排考試座位，精確控制座位間隔、指定教室與學號相鄰隔開，並產生可直接投影的座位表投影片。 → [詳細說明](teaching/exam-seating-planner/README.zh-TW.md)
- **學生成績自動登記與衝突比對工具** ([teaching/grade-recorder/](teaching/grade-recorder/)) - 專為助教設計的自動化成績登記工具，支援多欄表格貼上、後兩碼重複自動消解、一人多次提交防呆警報與美化 Excel 報表自動導出。 → [詳細說明](teaching/grade-recorder/README.md)
- **eeclass 證書作業核對工具** ([teaching/eeclass-certificate-checker/](teaching/eeclass-certificate-checker/)) - 專為 eeclass 作業包設計，能自動解析 PDF 證書、比對姓名並輸出 CSV 統計報表的 Node.js 腳本。 → [詳細說明](teaching/eeclass-certificate-checker/README.zh-TW.md)
- **教案產生器** ([teaching/lesson-plan-builder/](teaching/lesson-plan-builder/)) - 把教案內容寫在一份 YAML 檔，產生十個欄位、排版好的 Word 檔，並列出沒填的欄位和忘記改掉的提示文字。 → [詳細說明](teaching/lesson-plan-builder/README.zh-TW.md)
- **學生照片分割工具** ([teaching/photo-splitter/](teaching/photo-splitter/)) - 使用人臉偵測技術與名單映射，從團體照中自動提取個人肖像。 → [詳細說明](teaching/photo-splitter/README.md)

### 🔧 安裝與系統維護
- **遠端桌面隱私安裝工具** ([setup/remote-desktop-installer/](setup/remote-desktop-installer/)) - 遠端桌面隱私與虛擬螢幕一鍵安裝工具。 → [詳細說明](setup/remote-desktop-installer/README.zh-TW.md)
- **Tapster (輸入自動化工具)** ([setup/tapster/](setup/tapster/)) - 輕量化輸入自動化工具，支援自動打字、按鍵長按、滑鼠連點與錄製重播，提供 GUI 與 CLI。 → [詳細說明](setup/tapster/README.zh-TW.md)
- **騎馬與砍殺 2 模組漢化語系檢查工具** ([setup/bannerlord-mod-checker/](setup/bannerlord-mod-checker/)) - 自動掃描 Bannerlord Modules 目錄，檢測各 Mod 是否具備中文本地化檔案。 → [詳細說明](setup/bannerlord-mod-checker/README.zh-TW.md)
- **Windows 檔案總管凍結修復工具** ([setup/explorer-hang-fixer/](setup/explorer-hang-fixer/)) - 一鍵修復 Windows 10/11 檔案總管 (`explorer.exe`) 開啟即卡死或白屏問題（重設首頁為本機、清除快速存取快取並安全重啟檔案總管）。 → [詳細說明](setup/explorer-hang-fixer/README.zh-TW.md)
- **Burp Suite Pro 自動化安裝工具箱** ([setup/burpsuite-pro-installer/](setup/burpsuite-pro-installer/)) - 整合 `aria2c` 加速下載、JDK 21 隔離鎖定、純 GUI 無黑窗 `javaw.exe` 啟動與雙捷徑註冊。 → [詳細說明](setup/burpsuite-pro-installer/README.zh-TW.md)
- **Ghidra 12.2 + JDK 25 無黑窗引導器** ([setup/ghidra-installer/](setup/ghidra-installer/)) - 自動部署 Ghidra 12.2 與 Adoptium OpenJDK 25 LTS、設定 UTF-8 No BOM `launch.properties` 與靜音 VBS 雙捷徑。 → [詳細說明](setup/ghidra-installer/README.zh-TW.md)
- **IDA Pro 9.1 自動化維護工具箱** ([setup/ida-pro-installer/](setup/ida-pro-installer/)) - 具備登錄檔與全磁碟嗅探、獨立 `.conda` Python 3.11、`idapyswitch`、`idalib` 與授權補丁自動配置。 → [詳細說明](setup/ida-pro-installer/README.zh-TW.md)
- **sqlmap 自動安裝工具 (Windows)** ([setup/sqlmap-installer/](setup/sqlmap-installer/)) - 原生 Windows 環境一鍵安裝 sqlmap，具備自動 UAC 提權、智慧 Python 3 偵測、Git/ZIP 雙模式下載、wrapper 產生與系統 `PATH` 註冊。 → [詳細說明](setup/sqlmap-installer/README.zh-TW.md)

### 🛡️ 資安分析
- **A2: Agentic Android Analysis** ([security/a2-paper-reproduction/](security/a2-paper-reproduction/)) - Android 漏洞自動化發現與驗證系統，基於多代理人架構的復現專案。 → [詳細說明](security/a2-paper-reproduction/README.md)
- **Android Intent 重定向 DAST 掃描與測試套件** ([security/android-intent-dast-suite/](security/android-intent-dast-suite/)) - 提供 Android Intent 重定向動態掃描器（DAST）、自動化漏洞利用與修復驗證腳本，以及配套的 Vulnerable/Attacker 測試 App 靶場。 → [詳細說明](security/android-intent-dast-suite/README.md)
- **密碼安全檢查工具** ([security/password-security-checker/](security/password-security-checker/)) - 使用 HIBP API 檢查密碼是否在資料外洩事件中曝光，並提供破解時間估算。 → [詳細說明](security/password-security-checker/README.md)
- **PDF 密碼破解與加密分析工具** ([security/pdf-password-cracker/](security/pdf-password-cracker/)) - 高效能 Python 工具，支援 Standard Security Handler (R2-R4, 40/128-bit RC4) 加密分析與多行程破解。 → [詳細說明](security/pdf-password-cracker/README.zh-TW.md)
- **Frida APK 修補工具** ([security/frida-apk-tool/](security/frida-apk-tool/)) - 用於為 Android APK 注入 Frida Hook 進行動態分析與測試的工具組。 → [詳細說明](security/frida-apk-tool/README.md)
- **本地 HTTPS 自簽憑證測試與生成助手** ([security/local-https-cert-helper/](security/local-https-cert-helper/)) - 一鍵生成本地開發用 HTTPS 憑證 (Root CA & Server Cert) 且提供測試伺服器的實用工具。 → [詳細說明](security/local-https-cert-helper/README.zh-TW.md)
- **網域資產與 SSL/TLS 憑證自動化資安稽核工具** ([security/domain-cert-auditor/](security/domain-cert-auditor/)) - 外部攻擊面管理 (EASM) 與自動化資安稽核工具，被動列舉子網域、即時檢測過期或即將到期憑證、自簽憑證及明文 HTTP 未轉址風險，並導出 Markdown 審計報表。 → [詳細說明](security/domain-cert-auditor/README.zh-TW.md)
- **可疑連結拆解工具 (Link Tracer)** ([security/link-tracer/](security/link-tracer/)) - 在本機網頁貼上可疑連結，逐站追蹤轉址、解開追蹤參數並列出可封鎖的網域，不執行對方頁面的程式。 → [詳細說明](security/link-tracer/README.zh-TW.md)
- **Windows 本機端點快速應急鑑識工具** ([security/windows-endpoint-triage/](security/windows-endpoint-triage/)) - 專為 DFIR 與威脅獵捕設計之 Windows 原生 PowerShell 應急鑑識工具組，涵蓋即時鑑識、常駐守護自動快照、事後歷史數位跡證倒查與三大類開機自啟項目（註冊表/服務/排程）原生管理，自動產出獨立 HTML 鑑識報告。 → [詳細說明](security/windows-endpoint-triage/README.zh-TW.md)
- **CTF 工作區一鍵安裝包** - 已移到 [sec-range-kit](https://github.com/Youchenjiang/sec-range-kit/tree/main/rangekit/ctf/installer)。

### 💻 開發輔助
- **OpenAI Chat CLI** ([dev/openai-chat/](dev/openai-chat/)) - OpenAI 對話 API 的命令列介面，支援自訂對話風格。功能包括諸葛亮人設、多語言支援與對話歷史管理。 → [詳細說明](dev/openai-chat/README.md)
- **程式碼分割打包工具** ([dev/code-split/](dev/code-split/)) - 將大型專案程式碼自動過濾、分割並打包為多個小文本，方便分批提交給 AI 模型進行對話與分析。 → [詳細說明](dev/code-split/README.zh-TW.md)
- **Git 混裝分支拆分工具** ([dev/git-branch-split/](dev/git-branch-split/)) - 把混了多個主題的分支拆成一個主題一條，驗證內容沒有遺漏，並在公開前掃描歷史中的敏感檔案。 → [詳細說明](dev/git-branch-split/README.zh-TW.md)
- **工程規範一鍵腳手架** ([dev/project-scaffold/](dev/project-scaffold/)) - 一鍵裝配 Agent/Git 規範與三層安全 CI，涵蓋 PR Gate、Merge 後驗證、SBOM、DefectDojo、Dependency-Track、Greenbone、Faraday 與 Wazuh。 → [詳細說明](dev/project-scaffold/README.zh-TW.md) · [安全 CI 架構](dev/project-scaffold/SECURITY-CI.zh-TW.md)
- **投影片排版與語意自動審查工具** ([dev/slide-deck-auditor/](dev/slide-deck-auditor/)) - 專門檢測投影片與 UI 卡片的死空間（電梯井陷阱）、黑邊無效截圖、資安紅色語意倒置與空泛 AI 宣傳詞的靜態審查 CLI。 → [詳細說明](dev/slide-deck-auditor/README.zh-TW.md)
- **視窗截圖工具** ([dev/window-capturer/](dev/window-capturer/)) - 啟動桌面程式，依指定邏輯尺寸擷取視窗畫面，可先點選切到指定頁面。 → [詳細說明](dev/window-capturer/README.zh-TW.md)
- **程式啟動量測工具** ([dev/app-startup-benchmark/](dev/app-startup-benchmark/)) - 重複啟動桌面程式，量測視窗出現時間與閒置記憶體。 → [詳細說明](dev/app-startup-benchmark/README.zh-TW.md)

## 🚀 快速開始

### 環境需求

- Python 3.8 或更高版本
- pip(Python 套件管理器)

### 安裝步驟

1. 複製專案:
```bash
git clone https://github.com/Youchenjiang/tool-scripts.git
cd tool-scripts
```

2. 直接透過 `ts.bat` 健檢或啟動任何工具（自動建置 `.conda` / `npm`）：
```powershell
.\ts.bat doctor
.\ts.bat run ida
.\ts.bat run pdf-contrast-enhancer scan.pdf
```

2. 進入你想使用的腳本目錄:
```bash
cd category/script-name
```

3. 安裝依賴套件(如需要):
```bash
pip install -r requirements.txt
```

4. 執行腳本:
```bash
python script.py
```

##  使用指南

每個腳本都包含:
- **README.md**: 詳細文檔與使用說明
- **requirements.txt**: 所需 Python 套件清單
- **examples/**: 範例輸入與輸出

請閱讀各腳本的 README 了解具體使用方法。

## 🤝 參與貢獻

歡迎貢獻!以下是參與方式:

1. Fork 本專案
2. 建立新分支 (`git checkout -b feature/amazing-script`)
3. 進行修改
4. 提交變更 (`git commit -m 'Add amazing script'`)
5. 推送到分支 (`git push origin feature/amazing-script`)
6. 建立 Pull Request

## 📜 授權條款

本專案採用 MIT 授權 - 詳見 [LICENSE](LICENSE) 檔案。

## 🔗 相關專案

- [Method-List](https://github.com/Youchenjiang/Method-List) - 技術知識庫與解決方案
- [Clickra](https://github.com/Youchenjiang/Clickra) - Windows 11 現代右鍵選單自訂工具 (已從此倉庫獨立升格為專屬專案)

## 👤 作者

**Youchen Jiang**

- GitHub: [@Youchenjiang](https://github.com/Youchenjiang)

## ⭐ 支持專案

如果這個專案對你有幫助,請給一個 ⭐️!

---

**注意**: 所有腳本均按「現況」提供,不含任何保證。在正式環境中使用前請先檢閱程式碼。
