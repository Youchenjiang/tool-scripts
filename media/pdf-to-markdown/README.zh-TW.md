# PDF 轉 Markdown 工具 (PDF to Markdown)

將 PDF 轉為 Markdown，針對雙欄學術論文調校：標題層級、閱讀順序、表格，以及依圖說剪裁出的 PNG 圖檔。

[English Version](README.md)

---

## 安裝需求

```bash
pip install -r requirements.txt
```

PyMuPDF 限定在 2 以下：2.3 版會把部分圖切短，也會漏掉部分表格。1.x 版一樣有漏抓的表格，引用前請對照 PDF。

---

## 使用方式

```bash
# 輸出 document.md，圖檔放在旁邊的 assets/document/
python pdf_to_markdown.py document.pdf

# 指定輸出檔；圖檔跟著輸出位置（assets/<PDF 檔名>/）
python pdf_to_markdown.py document.pdf -o notes/document.md

# 指定圖檔資料夾
python pdf_to_markdown.py document.pdf -o notes/document.md --assets-dir notes/figures

# 不輸出開頭的 YAML 中繼資料
python pdf_to_markdown.py document.pdf --no-metadata
```

若輸出資料夾的上一層已經有 `assets` 資料夾，圖檔會放到那裡。

圖是依圖說（`Figure 1`、`Fig. 1`）定位的，沒有圖說的影像不會抽出，剪裁也可能有偏差，引用前請看過圖檔。

---

## 其他選項

```bash
python pdf_to_markdown.py papers/ -r -o notes/   # 整個資料夾
python pdf_to_markdown.py lecture.pdf --all-images --inline-images --page-markers
python pdf_to_markdown.py locked.pdf --password secret --title "自訂標題" --no-tables
```

有 `TABLE N` 標題但沒偵測到表格時，會依文字位置重建並加註記，請對照原 PDF。

---

## 檔案

| 檔案 | 用途 |
| --- | --- |
| `pdf_to_markdown.py` | 命令列入口 |
| `lightweight_parser.py` | PyMuPDF 版面解析器 |
| `evaluator.py` | 檢查產出的 Markdown 品質 |
| `test_figure_regions.py` | 以合成頁面做圖表剪裁回歸測試：`python test_figure_regions.py` |

---

## 授權條款

MIT License
