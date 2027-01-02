# TA 課程紀錄表自動化補全工具 (TA Course Recorder)

本工具專門用於自動化產生與補全「**AI融入課程教學紀錄表**」，支援一次產生全學期（預設第 5 ~ 16 週）的所有週次紀錄，並存為單一 Excel 活頁簿。

---

## 核心特色與保證

1. **樣板格式 100% 遵守**：
   - 原樣板檔案僅以「唯讀」方式載入，絕對不更動或覆寫原樣板。
   - 複製出的各週分頁完整保留原表的 **29 組合併儲存格**、**欄寬**、**列高** 與 **框線樣式**。
   - 所有文字均強制套用標準字型（**標楷體 DFKai-SB**）、對應字級與自動換行，表格完全不跑版。
2. **自動推算與條件判定**：
   - 依據開學第一週日期，自動推算各週上課年月日。
   - 自動相減開始與結束時間計算課程長度（分鐘）。
   - 支援假日或考試週判定（`is_holiday: true`），自動將出席勾選框切換為「☑否」並補上說明。
3. **靈活設定檔 (`config.yaml`)**：
   - 課程名稱、教師、TA 姓名、上課時間等全域設定集中管理。
   - 未填寫的欄位留空，不自動補內容，避免產生沒發生過的紀錄。
   - 真實設定檔含姓名與課堂情形，請放在私有位置；這裡只附 `config.example.yaml`。

---

## 目錄結構

```text
automation/ta-course-recorder/
├── config.example.yaml  # 設定檔範本（不含真實內容）
├── recorder.py          # openpyxl 格式維護與工作表複製核心引擎
├── run.py               # CLI 執行入口
└── README.md            # 使用指南
```

---

## 快速使用

### 1. 安裝相依套件
本工具僅需要標準的 `openpyxl` 與 `pyyaml`：
```bash
pip install openpyxl pyyaml
```

### 2. 執行產生全學期紀錄表
複製 `config.example.yaml` 到私有位置並填寫，再執行：
```bash
python run.py --config <設定檔路徑>
```
或指定週次範圍：
```bash
python run.py --config <設定檔路徑> --start-week 5 --end-week 16
```

不加 `--config` 時會讀同目錄的 `config.yaml`（已列入 `.gitignore`）。
產出的檔案位置由設定檔的 `paths.output_file` 決定，相對路徑以本工具目錄為準，預設在 `output/`。

---

## 設定檔說明

欄位與三種週次寫法（一般上課、停課、助教未到課）見 [`config.example.yaml`](config.example.yaml)。
