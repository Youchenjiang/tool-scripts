# App Startup Benchmark

[繁體中文版](README.zh-TW.md)

Measures how long a Windows desktop program takes to show its window, and its working set and private memory once idle, over several launches.

## Usage

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Measure-AppStartup.ps1 -ExePath C:\path\MyApp.exe -Iterations 10
powershell -NoProfile -ExecutionPolicy Bypass -File .\Measure-AppStartup.ps1 -ExePath C:\path\MyApp.exe -Iterations 10 | Export-Csv startup.csv -NoTypeInformation
```

## Notes

- `AppearMs` is the time until the first window exists, not until its content has finished loading.
- Memory covers the started process only, not its child processes.
- `-Environment NAME=value` can point the program at a throwaway data folder.
