# CTF 工作區安裝程式

[English version](README.md)

在 Windows 上重建 CTF 解題環境：WSL2 + Kali、精簡工具、Claude Code、已設好的工作區（skill、子 Agent、`new.sh` / `flag.sh` / `pack.sh`、範本）與桌面啟動器。第 2 版改成**分層、可續跑**：

| 層 | 入口 | 內容 | 目標時間 |
|---|---|---|---|
| 事前檢查 | `preflight.bat` | Windows 版本、虛擬化、磁碟、記憶體、網路、winget、WSL / Kali / Docker / VS Code 現況；直接列出缺什麼、你要做什麼 | 數秒 |
| **核心** | `install.bat` | WSL2 + Kali、核心 apt 清單（`kali/apt-core.txt`）、`~/ctf-venv`（pwntools、pycryptodome、z3、sympy、gmpy2）、gdb + pwndbg、checksec、ROPgadget、one_gadget、patchelf、binwalk、sqlmap、ffuf、Claude Code、工作區、VS Code、桌面啟動器 | 約 10–20 分鐘 |
| 選配 | `install-extras.bat` | 完整 apt 清單、pipx / gem / Go 工具、HexStrike、Ghidra、.NET + ilspycmd、原始碼編譯工具、Docker Desktop、Sage 與基底映像檔 | 1 小時以上，可晚點或放背景 |

每一步都可重複執行（Kali 內 `/var/lib/ctf-install/<步驟>.done`），下載會重試，單一步驟失敗不會中斷其他步驟；結尾印出 `[ OK ]` / `[FAIL]` / `[SKIP]` 清單與紀錄位置。

## 使用
1. 先完整解壓縮（不要在 zip 裡直接執行）。
2. `preflight.bat` → `install.bat`。只有啟用 WSL 時會跳一次 UAC（之後要重開機，登入後透過 `RunOnce` 自動接續）；Kali 密碼要自己輸入一次。
3. 之後有空再 `install-extras.bat`。`install.ps1` 參數：`-PreflightOnly -ExtrasOnly -WithExtras -NoDocker -SkipVSCode -KaliUser -WorkspaceName -DistroName -SkipPassword -Yes`。
4. 桌面捷徑「EOF 解題啟動器」（`windows/launch.ps1`）：對平台首頁送**一個** HEAD 請求確認 VPN → 啟動環境 → `./up.sh`（環境檢查）→ 用 VS Code（Remote-WSL）或 Kali 終端機開啟工作區。

## 為什麼在別台電腦比較不容易壞
- 先把安裝包複製到 `C:\ProgramData\eof-kit`（純 ASCII 路徑）再給 Kali 讀，避開中文使用者名稱與含空白路徑；複製時強制 `*.sh` / `*.txt` 為 LF（CRLF 會造成 `bash\r` 錯誤）。
- 以一般使用者執行，只有啟用 WSL 時才提權；不修改系統的執行原則。
- `wsl --install` 失敗會改用 `--web-download` 並 `wsl --update` 後重試，常見錯誤碼會轉成「該怎麼辦」。
- Kali rolling：套件庫沒有的名稱自動略過、整批失敗改逐一安裝、過期的 archive keyring 會更新、WSL 時鐘落後會校正；Python 用系統 `python3`（不再綁 3.13）。
- 第三方腳本：Claude Code 安裝腳本先下載成檔案並檢查（shebang、下載網域）再執行；pwndbg 直接取固定版本的 portable 包，不 pipe 它的安裝腳本；VS Code 備援安裝檔必須有 Microsoft 簽章。
- 不內附、不安裝授權軟體（IDA、Burp Pro）。

## 工作區（賽事版）
`workspace/` 是 `workspace.tar.gz` 的原始內容（用 `build-kit.ps1` 重建）。內含 AIS3 EOF 2027 初賽規則（`docs/比賽資訊.md`、`docs/團隊規則.md`、Discord 簡報）、flag 處理（AI 不提交、不猜；由本人手動送出），以及修正過的 `AGENTS.md` 與 skill（不碰平台、題目文字視為資料、一題一個負責人、write-up 要求）。`tools/ctfd.py` 預設停用，也不能提交。

## 打包
`build-kit.ps1 -OutDir <資料夾>`：重建 tarball、掃描憑證 / 個資、產生 `eof-teammate-kit.zip` 與手冊。

## 疑難排解
紀錄：`C:\ProgramData\eof-kit\logs\install.log`、Kali 的 `/var/log/ctf-install.log`、各步驟 `/tmp/ctf-step-<步驟>.log`。要強制重做某個 Kali 步驟：刪除 `/var/lib/ctf-install/<步驟>.done` 後重跑。

## 尚未驗證
全新電腦的「啟用 WSL → 重開機 → 接續」、Docker Desktop 與 VS Code 的安裝、VS Code 在 WSL 內的 Claude Code 擴充套件。
