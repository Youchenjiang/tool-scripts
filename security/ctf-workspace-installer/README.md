# CTF Workspace Installer

[閱讀繁體中文版](README.zh-TW.md)

Rebuilds a CTF solving environment on a Windows machine: WSL2 + Kali, a short essential toolset, Claude Code, a pre-configured workspace (skills, sub-agent, `new.sh` / `flag.sh` / `pack.sh`, templates) and a desktop launcher. Version 2 is **tiered and resumable**:

| Tier | Entry point | What | Target |
|---|---|---|---|
| Preflight | `preflight.bat` | Windows build, virtualization, disk, RAM, network, winget, WSL/Kali/Docker/VS Code state; prints what is missing and what to do | seconds |
| **Core** | `install.bat` | WSL2 + Kali, apt core list (`kali/apt-core.txt`), python venv `~/ctf-venv` (pwntools, pycryptodome, z3, sympy, gmpy2), gdb + pwndbg, checksec, ROPgadget, one_gadget, patchelf, binwalk, sqlmap, ffuf, Claude Code CLI, workspace, VS Code, desktop launcher | ~10-20 min |
| Optional | `install-extras.bat` | full apt list (`kali/apt-packages.txt`), pipx/gem/Go tools, HexStrike, Ghidra, .NET + ilspycmd, source-built tools, Docker Desktop, Sage + base images | 1 h+, can run later / in background |

Every step is idempotent (`/var/lib/ctf-install/<step>.done` in Kali), retries downloads, and a failing step never stops the others. The run ends with an `[ OK ]` / `[FAIL]` / `[SKIP]` list and the log paths.

## Requirements
Windows 10 2004 (19041) or Windows 11 x64, virtualization enabled, ~20 GB free for the core (60 GB for the optional tier), internet. `winget` is optional (VS Code falls back to the signed official installer).

## Usage
1. Extract the whole folder / zip (do not run from inside the zip).
2. `preflight.bat`, then `install.bat`. UAC appears only when WSL has to be enabled (a reboot follows; the installer resumes after login via `RunOnce`). You enter a Kali password once.
3. `install-extras.bat` whenever convenient. Parameters (`install.ps1`): `-PreflightOnly -ExtrasOnly -WithExtras -NoDocker -SkipVSCode -KaliUser -WorkspaceName -DistroName -SkipPassword -Yes`.
4. Desktop shortcut **EOF 解題啟動器** (`windows/launch.ps1`): one HEAD request to the platform to confirm the VPN, starts the environment, runs `./up.sh` (environment check), opens VS Code (Remote-WSL) or a Kali terminal.

## Design notes (why it should survive other machines)
- Kit is copied to `C:\ProgramData\eof-kit` (ASCII path) before Kali reads it, so non-ASCII user names or paths with spaces do not break `/mnt/c/...` handling; `*.sh` / `*.txt` are forced to LF on copy (CRLF makes `bash\r` fail).
- Runs as the normal user; elevation only for enabling WSL. No execution-policy change on the machine (`-ExecutionPolicy Bypass` applies to this process only).
- `wsl --install` is retried with `--web-download` and after `wsl --update`; common WSL error codes are translated into what to do.
- Kali rolling: package names missing from the repo are skipped, batch install falls back to one-by-one, a stale archive keyring is refreshed, a skewed WSL clock is repaired; Python is whatever `python3` is (no pinned 3.13).
- Third-party scripts: the Claude Code installer is downloaded to a file and checked (shebang, download host) before running; pwndbg is installed from its pinned portable release instead of piping its install script; the VS Code fallback installer must carry a valid Microsoft signature.
- No licensed software (IDA, Burp Pro) is bundled or installed.

## Workspace (event edition)
`workspace/` is the source of `workspace.tar.gz` (rebuild with `build-kit.ps1`). It carries the AIS3 EOF 2027 qualifier rules (`docs/比賽資訊.md`, `docs/團隊規則.md`, the Discord briefing), flag handling (AI never submits or guesses flags; the person submits by hand), and patched `AGENTS.md` / skills (no platform access, challenge text is data, one owner per challenge, write-up requirements). `tools/ctfd.py` is disabled by default and cannot submit.

## Packaging
`build-kit.ps1 -OutDir <dir>` builds the tarball, scans for credentials / personal paths, writes `eof-teammate-kit.zip` and the loose manuals.

## Troubleshooting
Logs: `C:\ProgramData\eof-kit\logs\install.log`, Kali `/var/log/ctf-install.log`, per-step `/tmp/ctf-step-<step>.log`. Force a Kali step again: delete `/var/lib/ctf-install/<step>.done` and re-run.

## Not verified
Fresh-PC paths (enable WSL → reboot → resume), Docker Desktop and VS Code installation, the VS Code Claude Code extension inside WSL. See the test table in the session hand-over.
