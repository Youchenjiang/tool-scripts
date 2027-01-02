# 程式啟動量測工具

[English](README.md)

重複啟動 Windows 桌面程式，量測視窗出現所需時間，以及閒置後的工作集和私有記憶體。

## 用法

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Measure-AppStartup.ps1 -ExePath C:\path\MyApp.exe -Iterations 10
powershell -NoProfile -ExecutionPolicy Bypass -File .\Measure-AppStartup.ps1 -ExePath C:\path\MyApp.exe -Iterations 10 | Export-Csv startup.csv -NoTypeInformation
```

## 注意事項

- `AppearMs` 是第一個視窗出現的時間，不代表內容已載入完成。
- 記憶體只算啟動的那個行程，不含子行程。
- `-Environment NAME=value` 可讓程式改用拋棄式資料夾。
