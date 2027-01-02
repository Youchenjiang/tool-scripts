# 視窗截圖工具

[English](README.md)

啟動 Windows 桌面程式，依一種或多種邏輯尺寸把視窗存成 PNG。只用 Windows PowerShell 5.1 和 UI Automation。

## 用法

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Save-WindowShot.ps1 -ExePath C:\path\MyApp.exe

powershell -NoProfile -ExecutionPolicy Bypass -File .\Save-WindowShot.ps1 -ExePath C:\path\MyApp.exe `
    -Click Settings -Sizes 760x600,960x660 -Environment MYAPP_DATA=C:\temp\data -OutDir shots
```

## 注意事項

- `-Click` 填程式畫面語言裡的元件名稱；多語言就每種語言跑一次。
- `-WaitFor` 指定截圖前必須出現的元件。
- 只關閉自己啟動的行程。會把工作交給另一個行程的程式（單一執行個體、啟動器）不支援。
- 截圖包含視窗外框。
