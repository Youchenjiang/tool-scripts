@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
title 連結拆解工具
set "PYTHONUTF8=1"
set "PYTHONDONTWRITEBYTECODE=1"
set "PY_CHECK=import sys, ssl, http.server; sys.exit(sys.version_info < (3, 9))"
set "PY_EXE="
set "PY_ARG="
set "PY_HOME="

rem Python from python.org, then anything on PATH. The Microsoft Store stub fails the check.
py -3 -c "%PY_CHECK%" >nul 2>&1 && set "PY_EXE=py" && set "PY_ARG=-3"
if not defined PY_EXE python -c "%PY_CHECK%" >nul 2>&1 && set "PY_EXE=python"

rem Conda is usually not on PATH outside its own prompt.
if not defined PY_EXE for %%d in ("C:\MyAPP\Dev\Env\Miniforge3" "%USERPROFILE%\miniforge3" "%USERPROFILE%\miniconda3" "%USERPROFILE%\anaconda3" "%LOCALAPPDATA%\miniforge3" "%LOCALAPPDATA%\miniconda3" "%ProgramData%\miniforge3" "%ProgramData%\miniconda3" "%ProgramData%\anaconda3") do if not defined PY_HOME if exist "%%~d\python.exe" set "PY_HOME=%%~d"
if defined PY_HOME set "PATH=%PY_HOME%;%PY_HOME%\Library\bin;%PATH%"
if defined PY_HOME "%PY_HOME%\python.exe" -c "%PY_CHECK%" >nul 2>&1 && set "PY_EXE=%PY_HOME%\python.exe"

if defined PY_EXE "%PY_EXE%" %PY_ARG% app.py
if not defined PY_EXE echo 這台電腦找不到 Python 3.9 以上的版本。請到 python.org 下載安裝，再點兩下這個檔案。
if not defined PY_EXE pause
if errorlevel 1 pause
