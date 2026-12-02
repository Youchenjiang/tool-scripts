@echo off
chcp 65001 >nul
setlocal
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
if %ERRORLEVEL% NEQ 0 (
    echo.
    echo [!] Execution interrupted or error occurred. Press any key to exit...
    pause >nul
)
exit /b %ERRORLEVEL%
