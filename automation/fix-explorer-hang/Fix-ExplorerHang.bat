@echo off
chcp 65001 >nul
title 修復 Windows 檔案總管凍結
echo 正在執行檔案總管死鎖修復腳本...
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Fix-ExplorerHang.ps1" %*
echo.
pause
