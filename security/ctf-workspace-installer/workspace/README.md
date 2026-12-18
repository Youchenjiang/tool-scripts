# CTF 解題工作區（AIS3 EOF 2027 初賽・隊員版）

Kali（WSL2）＋ Claude Code。先讀 `docs/團隊規則.md` 與 `docs/比賽資訊.md`（賽程、規則、flag 怎麼處理）。

## 最常用的指令（在這個資料夾，或任何地方用 ctf-new / ctf-pack）
| 想做的事 | 指令 |
|---|---|
| 開一題（可選） | `./new.sh <web\|pwn\|reverse\|crypto\|forensics\|misc> <題名>` |
| 記錄 flag（不會提交） | `./flag.sh <題名> '<flag>'` |
| 打包 write-up 材料 / 交接卡住的題 | `./pack.sh [題名]` |
| 環境檢查（核心必過，[SKIP] 是選配） | `./start.sh` |
| 啟動並檢查 | `./up.sh` |

## 目錄
| 目錄 | 用途 |
|---|---|
| web/ pwn/ reverse/ crypto/ forensics/ misc/ | 一題一個子資料夾：`original/`（原始附件，別動）、`notes.md`、解題腳本 |
| writeups/ | 每題的 write-up（`new.sh` 建骨架；解出後補完整腳本與指令） |
| docs/ | 比賽資訊、團隊規則、Discord 簡報 |
| out/ | `pack.sh` 的輸出 |
| loot/flags.md | 個人的 flag 紀錄（自己去平台手動送） |
| .claude/ | skills（solve、ctf-*、autopilot）與子 Agent |

## 底線
- Flag 自己用自己的帳號手動送；不猜、不暴力送、不叫 AI 送。
- 不碰 `eof.ais3.org` 以外的事也一樣：不掃描、不壓測平台與題目主機。
- 12-31 前不公開任何 write-up；不貼 VPN 設定檔、帳密。
- Kali 路徑（Windows 檔案總管）：`\\wsl.localhost\__DISTRO__\home\__KALI_USER__\ctf\__WS_NAME__`