# 0004. 工具命名與避免重複

日期：2027-01-02　狀態：採用

## 背景

倉庫裡出現兩套 PDF 轉 Markdown，另有幾個工具同時維護兩版，`ts run` 也會開錯程式。

## 決定

1. 工具資料夾用小寫單字加 `-`；格式轉換一律 `<輸入>-to-<輸出>`，不用 `2`；資料夾、檔名、子指令都一樣（Python 檔名用 `_to_`，JS 函式名用 `xToY`）。
2. 純 Python 工具的主程式與資料夾同名（`-` 換成 `_`）；`main.py`、`app.py`、`run.py` 可作為多模組工具的入口。PowerShell 安裝器維持 `install.ps1`，其他 PowerShell 腳本維持 `Verb-Noun`。
3. 新增工具前先搜尋全倉庫；功能重疊時擴充既有工具，合併時兩邊的優點都要併入。
4. 分類只按用途，問的是「做哪一類事時需要它」：`documents`（文件與格式轉換）、`web`（抓取、同步、通知）、`teaching`（助教工作）、`setup`（安裝與系統維護）、`security`（資安分析）、`dev`（開發輔助）。`automation` 只暫留尚未整理完的工具。
5. 一律寫 `md` 不寫 `markdown`，寫 `installer` 不寫 `bootstrapper`；JS 檔名小寫加 `-`；PowerShell 用 `Verb-Noun`（`install.ps1` 除外）。名稱把動作放後面（`pdf-merger`）。
6. `python tools/catalog_check.py` 檢查第 1、2、5 項，並比對資料夾名、程式檔名和子指令裡的轉換名稱（`pdf2md`、`pdf-to-md`、`pdf-to-markdown` 視為同一種）。名稱看不出功能的重複它抓不到，仍靠第 3 項。

## 取捨

改名讓舊指令和舊的發佈下載連結失效；不保留舊名別名，避免兩套名稱並存。
