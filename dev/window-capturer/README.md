# Window Capturer

[繁體中文版](README.zh-TW.md)

Launches a Windows desktop program and saves a PNG of its window at one or more logical sizes. Uses only Windows PowerShell 5.1 and UI Automation.

## Usage

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Save-WindowShot.ps1 -ExePath C:\path\MyApp.exe

powershell -NoProfile -ExecutionPolicy Bypass -File .\Save-WindowShot.ps1 -ExePath C:\path\MyApp.exe `
    -Click Settings -Sizes 760x600,960x660 -Environment MYAPP_DATA=C:\temp\data -OutDir shots
```

## Notes

- `-Click` takes UI element names in the program's display language; run once per language.
- `-WaitFor` names an element that must exist before capturing.
- Only the process it starts is closed. Programs that hand over to another process (single-instance or launcher apps) are not supported.
- The window is captured with its frame.
