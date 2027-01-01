# md-to-ieee-docx

[Read English Version](README.md)

將 Markdown 文件轉換為 **IEEE 雙欄論文格式** 的 Word（`.docx`）檔，預設採用 **標楷體（DFKai-SB）＋ Times New Roman 9.5pt** 排版與學術三線表。

## 功能特色

- **IEEE 雙欄版面**：主標題全寬置中，正文自動切換為雙欄（9.5pt、左右對齊、首行縮排、緊湊行距）。
- **學術三線表**：僅保留表頂、表頭底與表底線，無垂直格線與底色。
- **寬表與寬圖自動跨欄**：欄位 `>= 4` 的表格與寬圖（`fig2` 或寬高比 `> 1.35`）自動以連續分節切換為直向全寬，結束後自動切回雙欄，不產生強制換頁留白。
- **圖片語法**：同時支援標準 `![圖說](path.png)` 與 `[[IMG:name|圖說]]`。

## 使用方式

```bash
npm install
node cli.js <input.md | source_dir> [-o output.docx] [-m full|reply] [--zh-font DFKai-SB]
```

或透過 `tool-scripts` 總控 CLI：

```powershell
ts run md-to-ieee-docx <input.md | source_dir>
```

## 測試

```bash
npm test
```
