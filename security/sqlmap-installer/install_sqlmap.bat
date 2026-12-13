@echo off
setlocal EnableDelayedExpansion

:: install_sqlmap.bat
:: Automatically installs sqlmap and adds it to the system PATH
:: Usage: install_sqlmap.bat [install_directory]
:: Run as Administrator

set "DEFAULT_DIR=C:\Tools\sqlmap"
set "INSTALL_DIR="
set "IS_ELEVATED_RELAUNCH=0"

:parse_args
if "%~1"=="" goto :args_done
if /i "%~1"=="--elevated" (
    set "IS_ELEVATED_RELAUNCH=1"
) else if not defined INSTALL_DIR (
    set "INSTALL_DIR=%~1"
)
shift
goto :parse_args
:args_done

:: ============================================================
:: 1. Administrator check & UAC auto-elevation
:: ============================================================
fltmc >nul 2>&1
if %errorlevel% neq 0 (
    if "!IS_ELEVATED_RELAUNCH!"=="1" (
        echo [-] Failed to obtain Administrator privileges.
        echo     Please right-click this script and select "Run as administrator".
        echo Press any key to exit...
        pause >nul
        exit /b 1
    )
    echo [*] Requesting Administrator privileges via UAC...
    set "__BAT_PATH=%~f0"
    if defined INSTALL_DIR (
        set "__ARG_DIR=!INSTALL_DIR!"
        powershell -NoProfile -Command "Start-Process -FilePath $env:__BAT_PATH -ArgumentList @('--elevated', ('\"' + $env:__ARG_DIR + '\"')) -Verb RunAs" >nul 2>&1
    ) else (
        powershell -NoProfile -Command "Start-Process -FilePath $env:__BAT_PATH -ArgumentList '--elevated' -Verb RunAs" >nul 2>&1
    )
    if !errorlevel! neq 0 (
        echo [-] UAC elevation was cancelled or failed.
        echo     Please right-click this script and select "Run as administrator".
        echo Press any key to exit...
        pause >nul
        exit /b 1
    )
    exit /b 0
)
cd /d "%~dp0"

:: ============================================================
:: 1b. Select installation directory
:: ============================================================
if not defined INSTALL_DIR (
    echo [*] Default install directory: %DEFAULT_DIR%
    set /p "USER_DIR=Enter install directory (press Enter for default): "
    if defined USER_DIR (
        set "INSTALL_DIR=!USER_DIR!"
    ) else (
        set "INSTALL_DIR=%DEFAULT_DIR%"
    )
)
set "INSTALL_DIR=!INSTALL_DIR:"=!"
if not defined INSTALL_DIR set "INSTALL_DIR=%DEFAULT_DIR%"
:strip_trailing_slash
if not "!INSTALL_DIR:~1!"==":\" if "!INSTALL_DIR:~-1!"=="\" (
    set "INSTALL_DIR=!INSTALL_DIR:~0,-1!"
    goto :strip_trailing_slash
)
set "PATH_ENTRY=!INSTALL_DIR!\"
echo [*] Install directory: !INSTALL_DIR!

:: ============================================================
:: 2. Python 3 environment detection
:: ============================================================
echo [*] Checking for Python 3...
set "PYTHON_EXE="
set "PYTHON_VER="

:: 2a. Check python / python3 in PATH (skipping Windows Store alias stub)
for /f "delims=" %%p in ('where python 2^>nul') do (
    if not defined PYTHON_EXE call :check_python_exe "%%p"
)
if not defined PYTHON_EXE (
    for /f "delims=" %%p in ('where python3 2^>nul') do (
        if not defined PYTHON_EXE call :check_python_exe "%%p"
    )
)

:: 2b. Check Python Launcher (py -3)
if not defined PYTHON_EXE (
    where py >nul 2>&1
    if !errorlevel! equ 0 (
        for /f "delims=" %%p in ('py -3 -c "import sys; print(sys.executable)" 2^>nul') do (
            if not defined PYTHON_EXE call :check_python_exe "%%p"
        )
    )
)

:: 2c. Check Windows Registry (HKCU / HKLM PythonCore)
if not defined PYTHON_EXE (
    for %%r in (
        "HKCU\Software\Python\PythonCore"
        "HKLM\Software\Python\PythonCore"
        "HKLM\Software\WOW6432Node\Python\PythonCore"
    ) do (
        if not defined PYTHON_EXE (
            for /f "delims=" %%k in ('reg query %%r 2^>nul') do (
                if not defined PYTHON_EXE (
                    for /f "tokens=2,*" %%a in ('reg query "%%k\InstallPath" /ve 2^>nul') do (
                        if exist "%%b\python.exe" call :check_python_exe "%%b\python.exe"
                    )
                )
            )
        )
    )
)

:: 2d. Fallback: check common installation directories
if not defined PYTHON_EXE (
    for %%d in (
        "%LOCALAPPDATA%\Programs\Python\Python3*"
        "%ProgramFiles%\Python3*"
        "%ProgramFiles(x86)%\Python3*"
        "C:\Python3*"
    ) do (
        if not defined PYTHON_EXE (
            for /d %%i in (%%d) do (
                if not defined PYTHON_EXE (
                    if exist "%%i\python.exe" call :check_python_exe "%%i\python.exe"
                )
            )
        )
    )
)

if not defined PYTHON_EXE (
    echo [-] Python 3.x not found. Please install Python 3.x first:
    echo     https://www.python.org/downloads/
    echo     ^(Tip: Check "Add python.exe to PATH" during installation.^)
    echo Press any key to exit...
    pause >nul
    exit /b 1
)
echo [+] Found Python !PYTHON_VER!: !PYTHON_EXE!

:: ============================================================
:: 3. Git check
:: ============================================================
echo [*] Checking for Git...
git --version >nul 2>&1
if %errorlevel% equ 0 (
    set "HAS_GIT=1"
    echo [+] Git is available.
) else (
    set "HAS_GIT=0"
    echo [*] Git not found, will download ZIP instead.
)

:: ============================================================
:: 4. Create install directory
:: ============================================================
if not exist "%INSTALL_DIR%\" (
    echo [*] Creating directory: %INSTALL_DIR%
    mkdir "%INSTALL_DIR%"
    if !errorlevel! neq 0 (
        echo [-] Failed to create directory: %INSTALL_DIR%
        echo Press any key to exit...
        pause >nul
        exit /b 1
    )
)

:: ============================================================
:: 5. Download or clone sqlmap (skip if already installed)
:: ============================================================
if exist "%INSTALL_DIR%\sqlmap.py" (
    echo [*] sqlmap already present, skipping download.
    goto :create_wrapper
)

if "!HAS_GIT!"=="1" (
    echo [*] Cloning sqlmap from GitHub...
    git clone --depth 1 https://github.com/sqlmapproject/sqlmap.git "%INSTALL_DIR%"
    if !errorlevel! neq 0 (
        echo [-] git clone failed.
        echo Press any key to exit...
        pause >nul
        exit /b 1
    )
) else (
    echo [*] Downloading sqlmap ZIP via PowerShell...
    powershell -NoProfile -Command "[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; Invoke-WebRequest -Uri 'https://github.com/sqlmapproject/sqlmap/zipball/master' -OutFile '%TEMP%\sqlmap.zip' -UseBasicParsing"
    if !errorlevel! neq 0 (
        echo [-] Download failed.
        echo Press any key to exit...
        pause >nul
        exit /b 1
    )

    echo [*] Extracting ZIP...
    powershell -NoProfile -Command ^
        "Add-Type -AssemblyName System.IO.Compression.FileSystem;" ^
        "if (Test-Path '%TEMP%\sqlmap_extracted') { Remove-Item '%TEMP%\sqlmap_extracted' -Recurse -Force };" ^
        "[System.IO.Compression.ZipFile]::ExtractToDirectory('%TEMP%\sqlmap.zip', '%TEMP%\sqlmap_extracted');" ^
        "$inner = Get-ChildItem '%TEMP%\sqlmap_extracted' | Select-Object -First 1;" ^
        "Copy-Item ($inner.FullName + '\*') -Destination $env:INSTALL_DIR -Recurse -Force;" ^
        "Remove-Item '%TEMP%\sqlmap_extracted' -Recurse -Force;" ^
        "Remove-Item '%TEMP%\sqlmap.zip' -Force"
    if !errorlevel! neq 0 (
        echo [-] Extraction failed.
        echo Press any key to exit...
        pause >nul
        exit /b 1
    )
)
echo [+] sqlmap installed to: %INSTALL_DIR%

:: ============================================================
:: 6. Create sqlmap.bat wrapper
:: ============================================================
:create_wrapper
echo [*] Creating sqlmap wrapper...
(
    echo @echo off
    echo "!PYTHON_EXE!" "%INSTALL_DIR%\sqlmap.py" %%*
) > "%INSTALL_DIR%\sqlmap.bat"
echo [+] Wrapper created: %INSTALL_DIR%\sqlmap.bat

:: ============================================================
:: 7. Add to system PATH (skip if already present)
:: ============================================================
echo [*] Checking system PATH...
powershell -NoProfile -Command ^
    "$target = $env:INSTALL_DIR.TrimEnd('\');" ^
    "$raw = [Environment]::GetEnvironmentVariable('Path', 'Machine');" ^
    "if ($null -eq $raw) { $raw = '' };" ^
    "$entries = $raw -split ';' | ForEach-Object { $_.Trim().TrimEnd('\') } | Where-Object { $_ -ne '' };" ^
    "if ($entries -contains $target) { exit 2 };" ^
    "$newPath = if ($raw.TrimEnd(';') -eq '') { $env:PATH_ENTRY } else { $raw.TrimEnd(';') + ';' + $env:PATH_ENTRY };" ^
    "[Environment]::SetEnvironmentVariable('Path', $newPath, 'Machine');" ^
    "exit 0"
if !errorlevel! equ 2 (
    echo [*] "%PATH_ENTRY%" is already in system PATH, skipping.
    goto :verify
)
if !errorlevel! neq 0 (
    echo [-] Failed to write system PATH to registry.
    echo Press any key to exit...
    pause >nul
    exit /b 1
)
echo [+] Added to system PATH.

:verify
echo(
echo [+] Installation complete!
echo [*] sqlmap installed to: %INSTALL_DIR%
echo [*] Open a new terminal and run: sqlmap --help
echo(
echo Press any key to exit...
pause >nul
exit /b 0

:: ============================================================
:: Subroutine: Verify candidate is a real Python 3 interpreter
:: ============================================================
:check_python_exe
set "_CAND=%~1"
if not exist "!_CAND!" exit /b 1
echo "!_CAND!" | findstr /i /c:"\WindowsApps\" >nul 2>&1
if !errorlevel! equ 0 exit /b 1
"!_CAND!" -c "import sys; sys.exit(0 if sys.version_info[0] >= 3 else 1)" >nul 2>&1
if !errorlevel! neq 0 exit /b 1
for /f "delims=" %%v in ('"!_CAND!" -c "import sys; print(sys.version.split()[0])" 2^>nul') do set "PYTHON_VER=%%v"
for /f "delims=" %%e in ('"!_CAND!" -c "import sys; print(sys.executable)" 2^>nul') do set "PYTHON_EXE=%%e"
if not defined PYTHON_EXE set "PYTHON_EXE=!_CAND!"
exit /b 0
