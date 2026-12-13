# sqlmap Installer (Windows)

[繁體中文版](README.zh-TW.md)

Automated native Windows installer for [sqlmap](https://github.com/sqlmapproject/sqlmap) that configures a global `sqlmap` command in the system `PATH`.

## Features

- **Automatic UAC Elevation**: Self-elevates to Administrator when modifying the machine-wide `PATH`.
- **Smart Python 3 Detection**: Searches `PATH`, `py -3`, Windows Registry (`PythonCore`), and standard install directories while skipping the Windows Store `WindowsApps` stub.
- **Git or ZIP Fallback**: Clones shallowly via `git clone --depth 1` when Git is available, or downloads and extracts the GitHub ZIP archive via PowerShell.
- **Wrapper & System PATH**: Generates `sqlmap.bat` bound to the detected Python 3 interpreter and appends the install directory to `HKLM` system `PATH` idempotently.

## Usage

```bat
:: Interactive (prompts for install directory; defaults to C:\Tools\sqlmap)
install_sqlmap.bat

:: Specify custom install directory
install_sqlmap.bat D:\Tools\sqlmap
```

After installation, open a new terminal and run:

```bat
sqlmap --help
```
