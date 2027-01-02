# 教案產生器

把教案內容寫在一份 YAML 檔，產生排版好的 Word 檔。欄位固定為十項：名稱、目標、設計、內容、學生端、教師端、工具、教師端 AI 流程、學生端 AI 流程、評量。

## 使用

```bash
pip install -r requirements.txt
python lesson_plan_builder.py <內容檔.yaml> <輸出.docx>
```

1. 複製 `example.yaml` 到**私有位置**再填寫。真實內容含姓名與學生案例，不要放進這個公開倉庫。
2. 圖片放在內容檔旁邊，用 `figure` 引用。
3. 輸出檔已存在時會停下來，避免蓋掉手動修改；確定要覆寫再加 `--force`。

內容寫法（粗體、清單、步驟、表格、插圖）見 `example.yaml` 開頭的說明。

## 產生後會提醒

- `[待補]`：沒填的欄位，文件裡也會印出紅字【待補】。
- `[請檢查]`：還沒改掉的「（填寫…）」，以及外人看不懂的作業代號（例如 A3）。要檢查別的字，在內容檔加 `warn_patterns`（正規表示式清單）。

## 排版

A4、標楷體配 Times New Roman、頁尾頁碼。表格列不會跨頁切開，標題列會在下一頁重複，圖片和圖說不會分開。

怎麼寫內容，見 kb-methods 的[教案與觀課紀錄寫法](https://github.com/Youchenjiang/kb-methods/blob/main/topics/teaching/lesson-plan-and-class-records.md)。
