# Git 混裝分支拆分工具

[Read in English](README.md)

一條分支混了好幾個主題時，依每個 commit 改到的檔案，拆成一個主題一條分支。
只在本機操作：不會 push、不會移動既有分支，也不會動到你目前的 checkout。

**需求**：Python 3.8+（只用標準函式庫）、Git 2.38+。

## 使用步驟

**1. 寫規則檔。** 複製 `rules.example.json` 來改。路徑由第一個符合的類別取得。
結尾是 `/` 的規則涵蓋整個資料夾；其他規則是對完整路徑的萬用字元比對（`*` 也會
比對到 `/`）。

**2. 分析**（唯讀）。列出各類別的 commit 數、base 有沒有新 commit、直接合併會不會
衝突，以及哪些 commit 需要你決定。

```bash
python git_branch_split.py --repo path/to/repo analyze mixed-branch --base main --rules rules.json
```

如果直接合併沒有衝突，也不需要分主題審查，整條合併會比拆分簡單。

**3. 處理列出的 commit。** 標示 `UNMATCHED` 的檔案要補路徑規則；跨類別的 commit
用 `overrides` 整個指定給一個類別：

```json
"overrides": { "1a2b3c4d": "course" }
```

**4. 拆分。** 沒加 `--apply` 時只是試跑。

```bash
python git_branch_split.py --repo path/to/repo split mixed-branch --base main --rules rules.json --apply
```

工具會在暫時的 worktree 裡依原順序 cherry-pick。新分支合起來的檔案內容要和原分支
完全相同（tree hash 一致）才會建立；中途有任何失敗，一條都不會建立。

**5. 公開之前先掃描。**

```bash
python git_branch_split.py --repo path/to/repo scan docs/course-materials
```

這會列出分支完整歷史裡的資料庫 dump、金鑰、`.env` 和大型檔案，包括從 base 繼承來
的 commit，以及後來已刪除的檔案。push 一條分支就等於公開這整段歷史。掃描只看檔名
和大小，所以還要另外跑 TruffleHog 之類的機密掃描工具。

## 限制

- 新分支從兩條分支的分岔點開始，不是從 base 的最新 commit 開始。
- commit 會有新的 hash；作者、日期和訊息不變。
- 含有 merge commit 的分支不支援。
- 兩個類別改到同一個檔案時，cherry-pick 可能衝突；`analyze` 會先列出這些檔案。

結束代碼：`0` 成功、`1` `scan` 有發現、`2` 錯誤。

## 測試

```bash
python -m unittest discover -s tests
```
