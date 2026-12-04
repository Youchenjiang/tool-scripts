# CTF Workspace Installer

[閱讀繁體中文版](README.zh-TW.md)

A one-click bootstrapper to rebuild a complete CTF solving environment on a fresh Windows machine: WSL2 + Kali Linux, CTF toolchains, HexStrike AI, Docker Desktop with solving images, VS Code + Claude Code, and the pre-configured workspace (skills, subagents, helper scripts, templates, and MCP settings).

## Requirements

- Windows 10 2004 (Build 19041) or later / Windows 11 (64-bit), with CPU virtualization enabled in BIOS/UEFI.
- At least 60 GB of free space recommended on the system drive.
- Active internet connection throughout setup (~15–20 GB total download).
- `winget` installed (built into Windows 11; install "App Installer" from Microsoft Store on Windows 10).

## Usage

### Option 1: Via `tool-scripts` CLI (`ts`)

Run from an Administrator terminal:

```powershell
.\ts.bat run ctf
# or
.\ts.bat run ctf-workspace-installer
```

### Option 2: Direct Launch

1. Ensure the `security/ctf-workspace-installer` folder is on a local drive.
2. Double-click `install.bat` and accept the UAC Administrator prompt.
3. Review the summary and enter `Y` to start.

Three manual steps may be required during installation; everything else is automated:

| Stage | Action Required |
|---|---|
| WSL is not enabled yet | The installer will prompt for a reboot and auto-resume after login |
| Creating the Kali user | Enter a password (for `sudo` usage) |
| First launch of Docker Desktop | Accept the license agreement in the Docker Desktop window |

The Kali provisioning step takes the longest (approx. 40–60 minutes depending on network speed). When finished, a `CTF 工作區.bat` shortcut will be placed on your Desktop.

## After Installation

1. Double-click `CTF 工作區.bat` on your Desktop to start Docker and HexStrike, run environment checks, and open the workspace in VS Code.
2. Sign in to your Claude account in the VS Code Claude Code panel.
3. Fill in `docs/比賽資訊.md` in the workspace (competition rules, target scope, AI policy).
4. Run `/autopilot` in Claude Code or paste a challenge directly.

## What Gets Installed

**Windows**
- WSL2 and `kali-linux` (set as default distro with `systemd` enabled).
- Docker Desktop, VS Code, plus `ms-vscode-remote.remote-wsl` and `anthropic.claude-code` extensions.
- `%USERPROFILE%\ctf-tools\portfwd.ps1`: Port-forwarding helper for reverse shells, invoked by `tools/portfwd.sh`.

**Kali Linux**
- `apt` packages listed in `kali/apt-packages.txt` (~200 packages across compilation/debugging, reversing, web, networking, crypto, forensics).
- Ruby gems: `one_gadget`, `seccomp-tools`, `zsteg`.
- `pipx` tools (`/opt/pipx`): `oletools`, `git-dumper`, `pyinstxtractor-ng`, `frida-tools`, `uncompyle6`, `xortool`, `regipy`, `python-evtx`.
- Standalone tools in `/opt` and `/usr/local/bin`: `pycdc`, `RsaCtfTool`, `jwt_tool`, `pwninit`, `bkcrack`, `ysoserial`, `SSTImap`, `hayabusa`, `rustscan`, `.NET SDK + ilspycmd`, `Ghidra 11.1.2`.
- Go tools: `nuclei`, `httpx`, `katana`, `subfinder`, `dalfox`.
- HexStrike AI (`~/hexstrike-ai`) with an isolated Python venv (`angr`, `volatility3`, `pwntools`, `mitmproxy`, etc.).
- Claude Code CLI.
- Docker images: `ubuntu:18.04`, `20.04`, `22.04`, `24.04`, `sagemath/sagemath:latest`.

**Workspace (`~/ctf/workspace`)**
- `AGENTS.md`, `CLAUDE.md`
- `.claude/skills/` (`solve`, `autopilot`, `ctf-web`, `ctf-pwn`, `ctf-reverse`, `ctf-crypto`, `ctf-forensics`, `ctf-misc`, `ctf-scenario`, `ctf-writeup`)
- `.claude/agents/ctf-solver.md`
- `.claude/settings.json`, `.mcp.json`, `.vscode/mcp.json`
- `new.sh`, `flag.sh`, `start.sh`, `up.sh`, `start-windows.bat`, `tools/`, `templates/`, `docs/`, `inbox/`

## Parameters

You can run `install.ps1` directly from an Administrator PowerShell with custom flags:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -KaliUser alice -WorkspaceName myctf
```

| Parameter | Description |
|---|---|
| `-KaliUser <name>` | Kali username (default: lowercased Windows username) |
| `-WorkspaceName <name>` | Workspace folder name under `~/ctf/` (default: `workspace`) |
| `-DistroName <name>` | WSL distro name (default: `kali-linux`) |
| `-SkipDocker` | Skip Docker Desktop installation and image pulls |
| `-SkipVSCode` | Skip VS Code and extension installation |
| `-SkipPassword` | Skip setting Kali password (for testing; `sudo` will be unavailable) |
| `-Yes` | Start immediately without confirmation prompt |

## Troubleshooting & Re-running

The installer is idempotent and skips completed steps on re-run:
- Full Kali install log: `/var/log/ctf-install.log`; per-step logs: `/tmp/ctf-step-<step>.log`.
- To force-rerun a Kali step, remove `/var/lib/ctf-install/<step>.done` inside Kali and re-run.
- If `docker` is unavailable inside Kali, enable `kali-linux` under **Docker Desktop → Settings → Resources → WSL integration**.
