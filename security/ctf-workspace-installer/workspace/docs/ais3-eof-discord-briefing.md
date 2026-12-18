# AIS3 EOF Discord 匯出簡報（給 2026-12-19 初賽用）

資料來源：`Sec\AIS3 EOF - *.json / .html`，由 DiscordChatExporter 於 2026-12-18 匯出。時間戳記為 UTC+8。
閱讀範圍：全部 JSON（另有 5 個 .html 是同頻道的重複匯出，未逐字比對；唯一例外是 `2022-qual - 一般`，它的 .html 內容其實是 JSON，已解析）。

## 今年已確認的事（AIS3 EOF 2027 初賽，來源：主辦 2026-12-15 通知信與 2027-Qual 頻道匯出，2026-12-18 補）

這一節是今年的第一手資料，和後面往年內容衝突時以這一節為準。通知信裡的帳號、密碼與 VPN 編號不抄錄在此。

- **時間**：2026-12-19（六）09:00 至 2026-12-21（一）17:00，共 56 小時，線上各自參賽。和 2024 初賽長度相同。
- **平台**：`https://eof.ais3.org/`，要先連上初賽 VPN（WireGuard）才進得去。看到「VPN is NOT Properly Configured」表示 VPN 沒設好。
- **VPN 設定檔每人一份，同一時間只能有一台裝置連線**。裝在主要解題的那台電腦上，不要在第二台裝置同時啟用。
- **Write-up**：想進決賽的隊伍，要在 **2026-12-22（二）23:59 前**每隊上傳一份（通知信裡的 Google 表單），未繳視為無意願參加決賽。比賽結束到截止只有約 31 小時，所以解出當下就要寫。
- **2026-12-31 之前不得公開 write-up**；正式排名預計 12-31 公告。
- **禁止事項**（通知信原文摘要）：不得攻擊或干擾主機、scoreboard；不得干擾其他隊伍；「不得於短時間內蓄意送大量flag」；須依原報名隊伍參賽，「若有代打等作弊狀況」得取消資格。
  - 對我們的意思：不對平台和題目機做掃描或壓力測試；flag 只送確定的，不猜、不暴力送；自動化腳本不可自動提交 flag。
  - 通知信沒有提到 AI 工具。使用者表示今年對 AI 沒有限制；Discord 的 welcome 頻道沒有匯出，若那裡另有規定以它為準。
- **Discord**：今年有分類別頻道 `announcement`、`general`、`pwn`、`rev`、`web`、`crypto`（沒有 misc 頻道）。匯出時（12-18 16:26）除 general 有 11 則閒聊外全部是空的，還沒有任何公告或題目資訊。有問題到 Discord 反應。
- **仍不知道的**：隊伍人數上限、計分方式（2024 是動態分數）、flag 格式、題數與類別分布、決賽名額。開賽後看 `announcement` 頻道和平台首頁。

---

## 先講限制（請先看）

- **初賽相關內容只有 2022 年 1 月（2022-01-14 至 01-17）那一屆**，主要是賽後與賽中的題目討論。**沒有 2023、2024、2025 或 2026 年初賽的任何頻道**；2024 的內容全是決賽（2024-02）。
- **官方公告頻道沒有匯出**（規則、計分、團隊人數、writeup 繳交方式都在那裡），所以第 1 節很多「官方規則」只能找到零碎的側面證據。明天務必自己讀一次當屆官網與 Discord 公告頻道。
- 這些資料是 4 年前的，工具、平台與出題人可能已經不同。每一點都標了年份；標「可能過時」者請當作參考。
- 角色標籤顯示 splitline、lys0829、asef18766、nella17（Allen）、t510599、ching367436 等人在 2024、2025 或 2026 年仍擔任 staff，所以出題風格有延續性的可能，但這只是推測。

---

## 明天最該記住的 10 件事

1. **先讀官方規則與公告，不要靠這份簡報**：本匯出沒有任何當屆規則。重點確認結束時間、flag 格式、writeup 要求。（2022 年就發生過 email 寫 18:00、官網寫 17:00 的不一致，主辦說「以官網為準 / 我們這邊 CTFd 是設定 17:00」，見 #一般 2022-01-14 22:03。）
2. **Flag 格式曾是 `FLAG{...}`，內容可以是任何 Unicode**：splitline 在 #web 2022-01-14 21:58 說「只要是 Unicode 字元都有可能 / 用 regex 的表達的話應該是 `/^FLAG{[^}]+}$/`」。不要因為字元不在 `[A-Za-z0-9_]` 就懷疑拿到的 flag 是假的。（可能過時，請與當屆公告核對。）
3. **本機能過、遠端不行是常見狀況**：2022 年 pwn 有人 hello-world 本機過、遠端 EOF。出題者的建議是用 docker 架一個 local server 模擬遠端，還能用 gdb attach（Pumpkin，#一般 2022-01-14 15:45）。另一位出題者說「不要在 local 測就沒問題了」。
4. **共用的題目環境會被別人弄壞**：2022 SSRF 題「可能會每十分鐘死一次」、pickle 會污染整個環境所以要一直重啟、有題 UI 暫時只有 10% 打得開。服務異常時先重試、清 session、再到對應頻道回報，不要立刻懷疑自己的 exploit。
5. **Web 題預期不需要字典爆破或掃路徑**：splitline #web 2022-01-15 15:36「Web 預期上都不需要字典爆破 / 掃路徑這類的方法」。sqlmap 也被刻意設計過（多一個 IP 欄位）防止直接掃出來。
6. **先看有沒有非預期解，也先看題目附的 source/Dockerfile**：2022 SSRF 題用 `/proc/self/mounts` 的是非預期、RCE 才是預期；有題 release 的 Dockerfile 本身還有打錯字（`flag` 寫成 `flagc`）導致無法自架。附檔打不起來時，先懷疑附檔。
7. **Crypto 題偏數論與格（lattice）**：2022 出現 Pollard p-1 / Williams p+1、LLL/CVP、Hidden Subset Sum。準備好 Sage、LLL 與 CVP 的腳本（含 rkm0959 的 Inequality_Solving_with_CVP）。
8. **Pwn 的 libc 與機率型 exploit 要有重試機制**：fmt + rbp chain 那題寫兩次、堆疊位址猜 1/16；hello-world 有人用 1/4096 暴力。pwntools 要設 `timeout` 並用 try 接住 EOF（lys0829 / TwinkleStar03 的建議）。
9. **題目可能中途更正或新增**：2022 年出現過 easyRSA 註解寫 512 bits 實際 256 bits、wannaSleep 出壞重發、後期還臨時丟出一題簡單 Web。更正後 flag 不重判，writeup 新舊版都可（Utaha「flag終究是flag」、「都行都行」）。多看 Discord 頻道的更新。
10. **要問就問，而且早問**：2022 年每個類別有獨立頻道，出題者本人（splitline、Utaha、Kuruwa、Pumpkin、LJP、HexRabbit、oToToT）幾分鐘內回覆。Hint 另外會寫進題目頁的備註（見第 1 節）。同時，賽後 writeup 有被要求或抽查的跡象（見第 1 節），比賽中就留好筆記與腳本。

---

## 1. 官方規則與後勤

**只能確定的（均為 2022 初賽，除非另標）：**

| 項目 | 證據 | 備註 |
|---|---|---|
| 平台 | CTFd（splitline #一般 2022-01-14 22:03「我們這邊 CTFd 是設定 17:00」） | 2022 |
| 時間 | 約 2022-01-14（五）上午開賽，2022-01-16（日）結束。結束時間 email 與官網不一致：email 寫 18:00，CTFd 設 17:00，以官網為準。16 日 18:00 一堆人貼 GG | 開賽確切時間在匯出中沒有，通知信寫 10:00（飛飛，#一般 01-14 09:23），首殺公告從 11:47 開始 |
| Flag 格式 | `FLAG{...}`，內容任意 Unicode（見上） | 2022；另有 splitline 說「我題目的 flag 都沒有所謂ㄉ字元範圍問題 / 知道它符合 flag 格式就好」 |
| 題目類型 | 純 Jeopardy（初賽）；題目依類別分頻道 web / crypto / pwn / misc / reverse | 2022 |
| Hint | 出題者會把「小提示」加到題目頁的 Note：splitline #web 2022-01-16 03:25「剛剛在 PM 的 Note 裡有多加了一條小提示」。此外有人認為「Web 題難度排序」算不算 hint（splitline 自己提供，然後說「出題者的自我難度估計一向都沒很準」）。Hint 在比賽第 3 天凌晨才出現，並不早 | 2022 |
| 首殺公告 | 出題者自己在 #一般 手動發「恭喜 X 取得 Y 首殺」，後來考慮開專用公告區 | 2022 |
| 提問方式 | 在對應類別頻道 @ 出題者；也有 staff（chuang）用私訊處理帳號問題（#一般 2023-01-06，被抽到或帳號 email 給錯需重設） | 2022 / 2023 |
| Writeup | **沒有找到明確要求文字**。側面證據：seadog007「要先等交writeup吧」（#web 2022-01-17 13:59）；r888800009「有人被抽到 writeup 嗎?」（#一般 2022-01-19 11:27）。推測：賽後需繳交 writeup，且有抽查機制。官方 writeup 要等同時期的 EDU-CTF 結束後才放（splitline，#web 2022-01-17 15:36）。 | 2022，推測，不能當規則 |
| 計分（動態或靜態） | **匯出中沒有說明** | — |
| 團隊人數 | 初賽未見；決賽 2024 一隊 8 人（ching367436 部落格 + #writeup） | 2024 決賽 |
| 禁止事項 | 初賽：**未見明文**。決賽 2024：偷取並使用 team_token 被主辦認定違法（as535364，#casino 2024-02-05 18:37「偷 team_token 的確是違法ㄉ」）。決賽 2022：WAF 規則，完全混淆、讀不到內容的 WAF 不合法，需在兩回合內修正（splitline，#2022-Final 2022-02-12 17:28）；「你讀得到 /logs/w 就是合法的」 | 決賽，初賽未必適用 |
| 暴力破解 | 初賽未見限制。2022 pwn 有隊伍對遠端用 100 個 process 跑 1/4096 機率暴力，沒有人表示不行（Mich，#pwn 2022-01-16 23:43）。不代表允許，請讀當屆規則 | 2022 |
| 決賽組隊 | 依初賽名次依序選隊伍（太陽部落格，#writeup 2024-02-11）；組隊會當天不要亂開 ticket，「叫到名再開 ticket」（#TeamMatching 2024-01-21） | 2024 |

## 2. 各類別

### Web（2022 初賽，題目約 5 到 6 題）

- 題目：Happy Metaverse Year（SAO 登入，Express）、SSRF Challenge or Not?、babyphp、GistMD、Imgura Album，另有 RCE（`meow?` 隊 12:58 首殺）。難度（出題者自評）：SSRF Challenge or Not? <= Happy Metaverse Year < babyphp < GistMD <= Imgura Album（splitline，#一般 2022-01-14 11:11）。
- **首殺很快**：Happy Metaverse Year 11:47、SSRF 11:50，開賽約 2 小時內。babyphp 被作者說「很難」（2022-01-15 17:37）。後 3 題到 01-15 19:46 仍沒人解，作者說「晚點 Web 後三題還是沒人解的話考慮再丟個水題」，01-16 03:00 之後確實丟了一題簡單題（「真ㄅ算裸題」）。
- 技巧（討論中出現）：
  - Happy Metaverse Year：`username[]` 讓參數變 array，繞過 `includes("'")`（因為 `["aaa'aaa"].includes("'") === false`）；用 UNION 把 IP 欄位改成 localhost；Express `req.ip` 在前面有 nginx 時要看 trust proxy，release 檔沒附這個設定；可 time-based，也可 hex 加二分搜，比逐字快很多。
  - SSRF：Python urllib 的行為（連結了 cpython `request.py`），只允許同 IP；gopher 打 PHP-FPM，用 Gopherus 要把 `system` 換成 `exec` 或 `passthru`，**且 payload 的 content length 位元組也要改**；預期解是 RCE，`/proc/self/mounts` 或 `/proc/self/cmdline` 找 flag 檔名是非預期；pickle 的 payload 會污染環境。
  - Imgura Album（人稱 gura）：session 可寫入，PHP unserialize，從 `__call` 進入找 gadget；有人用自己的 `payload_gen.php`。
  - GistMD：DOMPurify 與 alt 屬性內 `<` 的處理造成非預期 XSS（maple3142）。
- 2022 Imgura 的 Dockerfile 有 `flagc` 打錯字，本地無法建置。
- 常見錯誤：SSRF 的 proxy 502（作者說可能每 10 分鐘死一次）；有時需清 session；exploit 太不穩會把共用環境弄壞（「不要用會壞掉的 exploit 好ㄇ」）。

### Crypto（2022 初賽）

- 題目：easyRSA、babyRSA、babyPRNG、notRSA（首殺在 01-14 11:51）、notPRNG（最後一題，「crypto 最後一題好難」）。
- 技巧：
  - easyRSA 預期解：level 1 Pollard p-1，level 2 Williams p+1（maple3142 與 Utaha 都有完整說明；Lucas 序列、或在 `Zmod(n)[x]/(x^2 - t)` 上做 `(1+i)^(p+1)` 再取 gcd）。
  - babyRSA（`m = n^2 + 69420`，`h = 3^2022 p^2 + 5^2022 q^2 mod m`）：LLL 與 CVP（Kuruwa 的 sage 腳本；maple3142 用 rkm0959 的 Inequality_Solving_with_CVP）。
  - notPRNG：Hidden Subset Sum Problem（oToToT 說明；參考 eprint 2020/461）；maple3142 用 LLL 找 left kernel 再 LLL。
- 更正：easyRSA 註解 512 bits 與實際 256 bits 不一致（EggRoll，01-14）。babyPRNG 因題目調整而討論是否重判：Utaha「不會 / flag終究是flag」，Kuruwa「題目本質一樣」；writeup 新舊題目寫哪個都行。
- 工具：Sage（含 LLL）是主力，Python 的 gmpy2 也出現。

### Pwn（2022 初賽）

- 題目：myfs（3 個 flag：uid 整數溢位、padding oracle 與 IV 洩漏／覆寫、未初始化資料導致 tcache fd 控制）、hello-world、fullchain-buf（首殺 checksum6277）、pwnboy（HexRabbit 的題，沒什麼人解；解法在 jitboy issue #25）。
- hello-world：`fini()` 已幫你開好 flag 檔，所以**不需要 shell**，ROP 去 `read`/`puts` 就好（aoaaceai、lys0829）。有人用 12 bit 暴力（1/4096）覆蓋 one_gadget。遠端 EOF 的問題與本機環境差異有關。
- fullchain-buf：fmt + rbp chain + stack pivot + ROP + one_gadget；寫兩次時 stack 位址猜 1/16；改 cnt 再讓 io cleanup 跳 one_gadget（checksum6277）。作者說「這題有點出壞」，預期解要整理後再出。
- 偵錯：Pumpkin 建議用 `gcc -fsanitize=address` 驗證 UAF；GEF 的 heap analysis 也能抓。
- pwntools 提醒：連線猜錯會 segfault 並直接 EOF，要用 try 接住並設 `timeout`。

### Reverse（2022 初賽）

- 該頻道只有 5 則訊息，沒有技術討論。唯一資訊：LJP 於 01-16 18:10 公布 reverse 題 source，在 https://github.com/LJP-TW/My-CTF-Challenges 。出現過的題名：wannaSleep（出壞，重發修正版，首殺 13:20）、passwd_checker_2022（首殺 13:18，是否屬 reverse 未確認）。
- 結論：reverse 類別在這份資料中資訊量最少。

### Misc（2022 初賽）

- 題目：LeetCall（程式碼高爾夫式的 OJ 題：要用規定語法寫程式，會被 Pickora 編譯為 pickle bytecode）、babyheap（用 clang 編譯的指令注入題，「單純讓 clang crash 掉」就算 RCE 的預期解；另有 `zip -TT` 參數注入：`-TT=sh\ #`）。
- LeetCall：Fibonacci 那關長度限制很緊；出題者 238 bytes，有隊伍 222、172 bytes；多筆輸入；不會有 hint（splitline「理論上不會」）；用 audit hook 擋，錯誤訊息 `this is not leetcall` 代表 AST 檢查沒過，runtime error 是其他例外或觸發 audit hook。常見坑：被 AST 檢查擋掉卻以為被關鍵字過濾。
- 工具提示：clang 在不同階段（parse、instruction selection）都可以被弄壞。

### 離題 / 聊天室 / 一般

- `2022-qual - 離題`：閒聊與提到 orange、kaibro 的玩笑，沒有技術資訊，只有一句「crypto 最後一題好難」。
- `聊天室`（2026-06-28 起）、`TeamMatching`（2024-01，組隊會流程與 ticket 規定）：與初賽準備無關。

## 3. 基礎設施的怪癖

- **2022 初賽**：
  - 共用環境：pickle 會污染整個環境「但我又懶得開獨立 instance 所以才要一直重啟」（splitline，#web 01-16 18:09）；SSRF proxy 約每十分鐘死一次；某一題（訊息未寫題名）在 01-16 03:49 只有約 10% 能打開（lys0829 / t510599）。
  - 本機與遠端不一致：hello-world。建議 docker 自架。
  - 題目附檔出錯：Imgura 的 Dockerfile `flagc`；easyRSA 註解位元數錯；wannaSleep 重發。
  - phpinfo 在中途不再顯示 disabled_functions（SSRF 題），被環境部分弄壞的可能（splitline「會不會是環境被部分弄爛」）。
- **2022 決賽（A&D）**：機器太滿會跳 round；服務檢查和攻擊流量來源可被分辨；最後一 round 兩個計分板分數不一致，「以 CTFd 為準」。
- **2024 決賽**：題目到比賽第二天早上才寫好、Firewall 調整多次、前端把 team token 放 cookie 送出（as535364、chichichichichi 自承是 unintended）。
- 沒有看到 PoW、速率限制、instancer 計時的說明。**沒有資料支持這幾項**，不要假設。

## 4. 連結（未開啟，僅依訊息內容列出）

2022 初賽：
- https://github.com/splitline/My-CTF-Challenges/tree/master/ais3-eof/2021-quals （splitline 的 Web/Misc 全部 src 與 exploit；官方稱「我的題目ㄉ所有 src & exploit」）
- https://github.com/splitline/My-CTF-Challenges/blob/master/ais3-eof/2021-quals/Web/happy-metaverse-year/exploit/exploit.py
- https://github.com/splitline/My-CTF-Challenges/blob/master/ais3-eof/2021-quals/Misc/babyheap/exploit/exp.txt
- https://github.com/splitline/My-CTF-Challenges/blob/master/ais3-eof/2021-quals/Misc/leetcall/share/main.py
- https://github.com/LJP-TW/My-CTF-Challenges （reverse 題 source）
- https://github.com/splitline/Pickora （LeetCall 用到的 pickle 編譯器）
- https://github.com/sysprog21/jitboy/issues/25 （pwnboy 的解法）
- https://github.com/rkm0959/Inequality_Solving_with_CVP （babyRSA / CVP 腳本庫）
- https://eprint.iacr.org/2020/461.pdf 、 https://hxp.io/blog/86/hxp-CTF-2021-f_cktoring-writeup/ 、 http://users.telenet.be/janneli/jan/factorization/williams_p_plus_one.html 、 https://codeforces.com/blog/entry/72537 （crypto 參考）
- 另有 2022-02 的 TSJ CTF 廣告（ctftime event 1547），與本題無關。

2022 決賽：
- https://github.com/splitline/Imgura-Final-EOF2022 、 https://github.com/splitline/CTFd-Attack-and-Defense-Plugin 、 https://github.com/seadog007/eof2022-attack-defense
- https://github.com/mozilla/nunjucks/issues/1331 （prototype pollution）、https://github.com/tyzesc/eof2021/blob/master/web1/exploit.js （web CLUB 的 race condition）

2024 決賽：
- https://github.com/AIS3-EOF/2024-ad-hahamut-public （含 vulns.md 與 checker）
- https://hackmd.io/@pwn2ooown/HJK40Xpca （pwn2own 的 writeup）
- https://blog.ching367436.me/ais3-eof-2024-final/ 、 https://taiyou.tw/blog/2024/02/10/AIS3-EOF-Final-2024/ （心得與團隊分工）
- https://hitcon.org/2023/CMT/agenda/93acdcc2-d9fd-493b-8b5a-3d8127e847d4/ （LD_PRELOAD 寫 PHP 到 log 的背景）
- https://pylingual.io/ （pyc 反編譯）

一個 2022 年貼出的內網 Kibana 位址（含只讀帳密）在 #2022-Final 中出現，屬於舊比賽的基礎設施，**不要碰**；此處不抄錄。

## 5. 主辦風格與期待

- **出題者就在頻道裡，反應快**，常自己公告首殺、解釋非預期解，語氣輕鬆。
- **難度**：開賽約 2 小時內就有首殺；有些題出題者自己都說出壞（wannaSleep、fullchain-buf）。作者自評難度「不太準」（作者自己的話）。
- **賽中新增與修題是常態**；若多題沒人解，會補水題（2022 例）。
- **賽後公開**：作者通常在賽後直接放 src 與 exploit，官方 writeup 另外等。
- **Hint 偏晚且少**：2022 年唯一明確的是第 3 天凌晨在 Note 加一句；LeetCall 明說不會有 hint。
- **題風**：web 偏 PHP / Node 的語言怪癖與 SSRF、反序列化；crypto 偏格與代數；pwn 常有 fmt、重試機率；misc 常是 jail、編譯器、OJ 題。
- 解題數：**匯出中沒有任何題目的完整解題數**。唯一數字是 2022 決賽 NPY viewer 一度只有 4 人解（flag 直接寫在 source，隊伍以為是假的，見 #2022-Final 2022-02-12 12:39）。
- 決賽（2024）顯示主辦會在比賽中才補規則與修環境；題目「deadline driven」（參賽者語）。

---

## 6. 補充：公告頻道與 2023、2024 初賽問答（來源 `Sec\1.txt`，2026-12-18 補）

來源是使用者手動貼出的文字檔，沒有頻道名稱，只有作者與時間；以下年份依訊息時間判斷。

### 賽程與時間

- **2024 初賽是 56 小時不間斷**：splitline 2024-01-05 17:45「初賽時間：113 年 1 月 5 日上午 9 時至 113 年 1 月 7 日下午 17 時前。沒在休息ㄉ」。
- **2022 初賽結束時間改過兩次**：先公告「本競賽是到 17:00 結束，以官網為準」（2022-01-14 22:10），隔天又公告因 email 寫錯而「延期一個鐘頭到 1/16 18:00」（2022-01-15 01:49）。結束時間以最新公告為準。
- **2025 那屆沒有初賽**：AIS3 助理 2024-12-23「今年沒有初賽，6人1隊報名徵選後直接進行決賽」。所以賽制每年會變，今年的規則要看今年的公告。

### 題目是分批放的

- 2022：第二天 00:01 Crypto 一次放 3 題；最後一天 03:00 才放一題「Final/Easy」的 Web（PM），約一小時後就有首殺。
- 2023：開賽當天「web 題目陸續開出來」（chuang 2023-01-06 09:57）；第二天 00:37 又放 3 題（ShaRcE、Water、Execgen-safe）。
- **結論**：開賽時看到的不是全部題目。要定時回去看題目列表，尤其是半夜和最後一天。晚放的題常是簡單題，分數好拿。

### 提示與修題

- 2022：第二天 19:33 一次放 3 個 Web hint（Imgura Album、babyphp、GistMD）。另一個提示是「在題目敘述最後一行改變了一個字的大小寫和粗細」（splitline 2022-01-16 03:59）：**提示可能藏在題目敘述的細微改動裡**，題目敘述要重讀。
- 2023：第二天 17:02 放 hint（El2dlog）。
- 修題很常見：2022 babyPRNG 原始檔更新要重新下載；2023 開賽半小時內 Monsieur de Paris 下線修復（「改掉兩行用來 debug 結果之後忘記改回來的東東」），Veronese 下線約一個半小時；popcnt 調高 timeout 後請因逾時失敗的人重試。
- **結論**：題目附檔要記下下載時間；看到更新公告就重新下載並比對差異。逾時失敗不一定是解法錯。

### 平台與連線（2024）

- **要先連 VPN（WireGuard）**。chuang 2024-01-05 09:28 給的檢查方式：DNS `10.105.0.1`、`qual.eof.ais3.org` 為 `10.105.0.11`、`chal1.eof.ais3.org` 為 `10.105.0.21`。這些是 2024 的位址，今年可能不同。
- **連得到 IP 但名稱解析失敗**是當年的常見問題；maple3142：「可能是電腦上有其他軟體會干擾到 wireguard 的 dns」。
- 平台是 CTFd。Discord 身分組要用 CTFd 的 token 驗證：`Setting -> Access Tokens -> Generate`，貼在按完 authenticate 的介面，不是貼在 ticket。
- CTFd 語言選中文會變簡體且不顯示解題人數（CTFd 的 bug）；選 English。
- **計分是動態分數**：chuang「判斷解題人數可以看題目目前分數」。
- 沒有練習題（lys0829 2024-01-03）。2024 初賽只有 general 一個頻道，沒有各類別頻道。
- 涉及個人資料或帳號的問題要開 ticket，不要在公開頻道問。

### 其他

- 2022 決賽的 flag 格式是 `EOF{...}`（splitline 2022-02-12），和 2022 初賽的 `FLAG{...}` 不同。**flag 格式每場可能不同，以題目說明為準。**
- 2022 決賽第二天新增規則：「禁止使用資源消耗型的 DoS 進行攻擊，例如發送大量不必要的請求」。初賽雖然沒有明文，對共用題目機也應該照這個標準。
- 首殺由出題者在公告頻道逐一公布，可以用來判斷哪些題已經有人解、相對容易。

### 對本隊環境的影響（待確認，不是 Discord 的內容）

- 解題工具大多在 Kali（WSL）裡跑。VPN 裝在 Windows 上時，WSL 能不能連到題目機、能不能解析內部網域名稱，要在開賽前實測一次；解析失敗時先試直接用 IP。

---

## 附錄：未使用或無內容的檔案

- 空的 JSON（messageCount=0）：`2022-qual - general`、`Meeting Room 1`、`server-hub`。
- 低價值：`2022-qual - 離題`、`聊天室`、`TeamMatching`。
- 內容在匯出中被當成 .html 副檔名但實為 JSON：`2022-qual - 一般`。
- 其餘 .html（crypto、reverse、web、離題）為同頻道 JSON 的重複，未逐字比對。

## 附錄：訊息中的指令式文字

全部檔案中未發現針對 AI 的指令或要求執行的內容。`TeamMatching` 與 `聊天室` 在 2026-06-28 有幾則閒聊與迷因連結，與任務無關，未開啟。
