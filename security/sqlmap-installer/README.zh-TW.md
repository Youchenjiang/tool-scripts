# sqlmap 自動安裝工具 (Windows)

[English Version](README.md)

在原生 Windows 環境一鍵安裝 [sqlmap](https://github.com/sqlmapproject/sqlmap) 並自動設定系統 `PATH` 的批次腳本。

## 功能特色

- **自動 UAC 提權**：偵測到非系統管理員權限時自動觸發 UAC 提權，以便寫入系統環境變數。
- **智慧 Python 3 偵測**：依序檢查 `PATH`、`py -3`、Windows 登錄檔 (`PythonCore`) 與常見安裝路徑，並自動略過 Microsoft Store 的 `WindowsApps` 假執行檔。
- **Git / ZIP 雙模式下載**：系統有 Git 時使用 `git clone --depth 1`；無 Git 時自動透過 PowerShell 下載並解壓縮 GitHub ZIP。
- **自動建立 Wrapper 與 PATH**：產生綁定該 Python 3 直譯器的 `sqlmap.bat`，並冪等加入系統 `PATH`。

## 使用方式

```bat
:: 互動式安裝（預設路徑 C:\Tools\sqlmap，可直接按 Enter）
install_sqlmap.bat

:: 指定安裝目錄
install_sqlmap.bat D:\Tools\sqlmap
```

安裝完成後，重開一個終端機即可執行：

```bat
sqlmap --help
```
