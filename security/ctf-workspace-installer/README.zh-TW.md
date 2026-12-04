# CTF 工作區 — 一鍵安裝包

[Read English Version](README.md)

在一台新的 Windows 電腦上重建整套 CTF 解題環境：WSL2 + Kali Linux、CTF 工具、HexStrike AI、Docker Desktop 與解題用映像檔、VS Code + Claude Code，以及工作區本身（skill、子 Agent、腳本、範本、MCP 設定）。

## 需求

- Windows 10 2004（組建 19041）以上或 Windows 11，64 位元，已在 BIOS/UEFI 開啟虛擬化。
- 系統碟建議有 60 GB 以上可用空間。
- 全程需要網路，下載量約 15–20 GB。
- 有 winget（Windows 11 內建；Windows 10 從 Microsoft Store 安裝「應用程式安裝程式」）。

## 用法

1. 把整個資料夾放到新電腦的本機磁碟（路徑不要太深，例如 `C:\ctf-installer`）。
2. 雙擊 `install.bat`，在 UAC 視窗按「是」。
3. 看完說明後輸入 `Y` 開始。

安裝過程有三個地方需要你動手，其餘自動進行：

| 時機 | 要做的事 |
|---|---|
| 電腦原本沒有 WSL | 安裝程式會要求重新開機一次；登入後自動接續 |
| 建立 Kali 使用者時 | 自己輸入一組密碼（之後 sudo 用） |
| Docker Desktop 第一次啟動 | 在它的視窗裡同意授權條款（登入與問卷可略過） |

Kali 端的安裝最久，約 40–60 分鐘，視網路而定（在原電腦上實測一次是 38 分鐘，不含 Docker 映像檔）。完成後桌面會多一個「CTF 工作區.bat」。

## 安裝完成後

1. 雙擊桌面的「CTF 工作區.bat」：啟動 Docker 與 HexStrike、跑環境檢查、用 VS Code 開啟工作區。檢查結果應該全部是 `[ OK ]`。
2. 在 VS Code 的 Claude Code 面板登入你的帳號。
3. 填寫工作區的 `docs/比賽資訊.md`（這一場的規則、目標範圍、是否允許 AI）。Agent 開始解題前會先讀它。
4. 在 Claude Code 輸入 `/autopilot`，或直接貼題目。

## 裝了什麼

**Windows 端**
- WSL2，以及名為 `kali-linux` 的 Kali Linux（設為預設發行版，啟用 systemd）。
- Docker Desktop、VS Code，以及 WSL、Claude Code 兩個擴充套件。
- `%USERPROFILE%\ctf-tools\portfwd.ps1`：反彈連線用的埠轉發開關，由工作區的 `tools/portfwd.sh` 呼叫。

**Kali 端**
- apt 套件：清單在 `kali/apt-packages.txt`（編譯與除錯、逆向、Web、網路、密碼、鑑識等，約 200 個）。
- Ruby gem：one_gadget、seccomp-tools、zsteg。
- pipx 工具（在 `/opt/pipx`）：oletools、git-dumper、pyinstxtractor-ng、frida-tools、uncompyle6、xortool、regipy、python-evtx。
- 另外安裝在 `/opt` 與 `/usr/local/bin`：pycdc、RsaCtfTool、jwt_tool、pwninit、bkcrack、ysoserial、SSTImap、hayabusa、rustscan、.NET SDK + ilspycmd、Ghidra 11.1.2。
- Go 工具：nuclei、httpx、katana、subfinder、dalfox。
- HexStrike AI：`~/hexstrike-ai`，含獨立的 Python 虛擬環境（angr、volatility3、pwntools、mitmproxy 等）。
- Claude Code 命令列版。
- Docker 映像檔：`ubuntu:18.04`、`20.04`、`22.04`、`24.04`、`sagemath/sagemath:latest`。

**工作區**（`~/ctf/workspace`）
- `AGENTS.md`、`CLAUDE.md`：給 Agent 的說明與規則。
- `.claude/skills/`：solve、autopilot、ctf-web、ctf-pwn、ctf-reverse、ctf-crypto、ctf-forensics、ctf-misc、ctf-scenario、ctf-writeup。
- `.claude/agents/ctf-solver.md`：自動接管模式派出的解題子 Agent。
- `.claude/settings.json`、`.mcp.json`、`.vscode/mcp.json`：MCP 逾時設定與 HexStrike 的連線設定。
- `new.sh`、`flag.sh`、`start.sh`、`up.sh`、`start-windows.bat`、`tools/`、`templates/`、`docs/`、`inbox/`。

## 沒有包含的

- 任何題目、write-up、flag、看板紀錄，以及金盾獎三題的示範靶機。
- 帳號與憑證：Claude 帳號要自己登入；`ctf.env` 的 `CTF_TOKEN` 是空的。
- 原電腦 `~/.claude/settings.json` 裡累積的個人權限放行清單與模型偏好。
- 比賽當天用來關閉 VPN 的網路鎖定腳本（內容綁定原電腦的網路介面）。

## 參數

在系統管理員的 PowerShell 裡可以直接執行 `install.ps1` 並帶參數：

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -KaliUser alice -WorkspaceName myctf
```

| 參數 | 說明 |
|---|---|
| `-KaliUser <名稱>` | Kali 使用者名稱，預設是 Windows 使用者名稱轉小寫 |
| `-WorkspaceName <名稱>` | 工作區資料夾名稱，預設 `workspace` |
| `-DistroName <名稱>` | WSL 發行版名稱，預設 `kali-linux` |
| `-SkipDocker` | 不安裝 Docker Desktop、不拉映像檔 |
| `-SkipVSCode` | 不安裝 VS Code 與擴充套件 |
| `-Yes` | 不詢問直接開始 |

## 失敗與重跑

安裝程式可以重複執行，已完成的部分會跳過。

- 畫面上每個步驟會顯示 `[ OK ]` 或 `[FAIL]`。有 `[FAIL]` 時，通常是下載中斷，再執行一次 `install.bat` 即可補裝。
- Kali 端的完整紀錄在 `/var/log/ctf-install.log`，各步驟的細節在 `/tmp/ctf-step-<步驟>.log`。
- 要強制重做某一步：在 Kali 裡刪掉 `/var/lib/ctf-install/<步驟>.done` 再重跑。
- Docker 映像檔沒拉完：Docker Desktop 啟動後，在工作區執行 `./up.sh`，或重跑安裝程式。
- Kali 裡不能用 `docker`：到 Docker Desktop → Settings → Resources → WSL integration，開啟 `kali-linux`。

## 這份安裝包驗證過什麼

2026-12-03 在原電腦上另開一個全新的 Kali 發行版，用這份安裝包實際跑過：

- **實測通過**：建立 Kali 使用者與 WSL 設定、全部 apt 套件、gem、pipx 工具、各個另外安裝的工具、.NET 與 ilspycmd、Ghidra（含 SHA-256 比對與無介面分析）、Go 工具、HexStrike 與虛擬環境、工作區建立、Claude Code 命令列版。裝完後工作區的環境檢查除 Docker 外全部通過；透過工作區的 MCP 設定連上 HexStrike，取得 150 個工具；HexStrike 自己回報的可用工具數（69 / 127）與原環境相同。
- **只在原環境驗證過邏輯**：拉 Docker 映像檔的步驟（原電腦已有這些映像檔，沒有重新下載）。
- **沒有實測**：安裝 Docker Desktop 與 VS Code 的步驟、在 WSL 端安裝 Claude Code 擴充套件、以及「電腦原本沒有 WSL、重新開機後接續」的流程。原電腦這些都已經裝好，無法重現全新狀態；這幾段只做過語法檢查。第一次在新電腦上執行時，若卡在這幾步，請看畫面上的訊息，或照「失敗與重跑」處理。

## 版本說明

- HexStrike AI 固定在原環境使用的版本（commit `9b8c780`），Ghidra 固定 11.1.2。
- HexStrike 虛擬環境優先照原環境的版本清單（`kali/venv-requirements.txt`，Python 3.13）安裝；新的 Kali 若沒有 Python 3.13，會改用系統的 Python 並安裝不鎖版本的核心清單。
- 其餘工具（apt 套件、Go 工具、GitHub 發行檔）安裝當下的最新版，所以版本可能比原環境新。Kali 是滾動式更新，少數套件日後可能改名或下架，安裝程式會略過並在結果中列出。

## 移除

- Kali 與裡面的所有東西：`wsl --unregister kali-linux`（會刪除該發行版的全部資料）。
- Docker Desktop、VS Code：從「設定 → 應用程式」解除安裝。
- `%USERPROFILE%\ctf-tools`、桌面的「CTF 工作區.bat」：直接刪除。
