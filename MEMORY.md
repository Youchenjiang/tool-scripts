# Agent Persistent Memory

> **Every agent session MUST read this file first** (defined in `.agent/rules.md`).
> **Every agent session MUST update this file before ending.**

---

## 🔑 User Preferences
- **Language**: 繁體中文 preferred for casual conversation; code/commits in English.
- **Style**: Direct, no fluff. Get things done with high engineering rigor.

---

## 📋 Current Active Tasks
- Initial project setup completed with archetype 'script-tool'.
- pdf-to-pptx (media): output so far checked only by rendering with LibreOffice; baseline placement and font fallback (Windows registry lookup) still need a check in real PowerPoint on Windows.
- privacy-ctl hardening (remote-desktop-bootstrapper): implemented on branch `fix/privacy-ctl-hardening` (not pushed). Plan: `docs/plans/2026-12-07-privacy-ctl-hardening.md`; decision: `docs/adr/0001-privacy-watchdog-hosting.md`. Independent review fixes (N1-N4, L1, L4) committed. Pending: fast-forward `main` to the branch (repo is direct-push; agents may not merge into main), manual Windows test matrix (plan §6) and `ts pack remote-desktop` parse check.
- link-tracer (security): first version built and tested on Linux only. Still to check on Windows: double-clicking `LinkTracer.bat`, the page in a real browser, and one live trace. ADR-0003 is Proposed until the maintainer accepts it.

---

## 🏗️ Architectural Context
- **Project**: tool-scripts
- **Archetype**: script-tool (Script Repository / Utility Monorepo)
- **Features**: direct-push

---

## ✅ Completed Decisions & Lessons Learned
- Initialized with Youchen two-tier scaffolding system.
- privacy-ctl.ps1 must stay pure ASCII: it is run by Windows PowerShell 5.1 without a BOM.
- Privacy watchdog runs from the `RemoteDesktop-PrivacyWatchdog` scheduled task (outside Sunshine's process tree); state in `privacy-state.json`, log in `privacy-ctl.log`.
- Commits are atomic per purpose; governance files (MEMORY.md) are committed separately from code.
- This repo is direct-push: commit on `main`, no feature branches. Scaffold v6.2.0 made core.md's authorization gate flow-aware (`<!-- flow:... -->` blocks rendered by scaffold_engine), so AGENTS.md now says so; landing a stray branch via `git merge --ff-only` is a Tier 3 action needing explicit authorization.
- Privacy mode identifies physical monitors by MultiMonitorTool `Monitor ID` (DISPLAYn numbers shift; the VDD gets a new one on every enable). `physMode` = all (default) / only / keep with `physIds`; legacy `physList` names are kept as fallback.
- Huorong flagged install.ps1 as TrojanDownloader/PS.NetLoader when it decoded base64 into a script file; avoid decode-and-write patterns in installers (bundler @embed now uses plain text lines). User was told to add the repo and C:\MyAPP\Tools\Remote to Huorong's trust zone.
- PowerShell passes `$null` to .NET string parameters as `''`; use `[System.Management.Automation.Language.NullString]::Value` (e.g. File.Replace backup path).
- pdf-to-pptx: text boxes are positioned from the PDF baselines assuming an exact-spacing line puts its baseline about 0.2 em above the bottom of its line box (`DESCENT`); calibrated with LibreOffice, not yet confirmed in PowerPoint.
- pdf-to-pptx: Canva PDFs map common CJK characters to Kangxi / radical-supplement code points and keep some digits only in ActualText; read glyphs from `get_texttrace`, normalise radicals, and fall back to rawdict characters for U+FFFD.
- pdf-to-pptx: RapidOCR (>= 3) downsizes images to `Global.max_side_len` 2000 before detection; raise it or small text is missed. `cv2.INPAINT_TELEA` brightens large flat holes, so erase text with `INPAINT_NS`.
- pdf-to-pptx stays a single `.py` file so `ts pack` can bundle it.
- Scaffold git hooks (v6.2.1): commit-msg/pre-push are POSIX sh launchers (Git for Windows has no usable bash; `bash` resolves to the WSL relay). Rules live only in tools/lint_commits.py (--message-file). The launcher tries HOOK_PYTHON, `git config hooks.python`, python3, python, py -3 and fails loudly; Windows `python` is the Store stub (exit 49). policy.yml drops the PR-body steps when tools/pr_preflight.py is not shipped (direct-push repos).
- 2026-12-13: Migrated `Fix-ExplorerHang` (`automation/fix-explorer-hang/`, parameterized `-MountPaths` to avoid hardcoded `D:\Google Drive`) and `install_sqlmap.bat` (`security/sqlmap-installer/`) from `Downloads\fo`, with bilingual READMEs and root `README.md` / `README.zh-TW.md` entries (not committed).
- 2026-12-13: Fixed Dependabot PR failures in both `automation/project-scaffold` (`policy.yml` template, `scaffold_engine.py`, `presets.json`, `test_scaffold_e2e.py`) and root `.github/workflows/policy.yml`: guarded `pr_preflight.py` when absent (`includePrTools: false`), exempted Bot PRs from PR body formatting & commit checks while preserving PR title validation, and enabled `bot-pr-exempt` in recommended features for Dependabot archetypes.
- 2026-12-13: Added automatic `core.hooksPath` (`scripts/hooks`) and `repo.directPush` (`true`) wiring to `ts.ps1`, and documented `Allowed Scopes` plus the session-start Git hook verification check in `AGENTS.md`.
- 2026-12-26: The PR template's `## Review Checklist` is the agent's own checks (user decision), not reviewer prompts: do each one, tick it once done, give the reason for any left unticked. Changed in `automation/project-scaffold` v6.2.3 (template + `git-discipline.md`); `pr_preflight.py` still enforces only External provider.
- 2026-12-27: `security/frida-apk-tool/tools/apktool.jar` is no longer tracked. `tools/get-apktool.ps1` downloads the pinned Apktool 2.10.0 release and checks its SHA-256; `patch-apk.ps1` runs it when the jar is missing (not yet run on Windows). Reason: a full clone was 131 MB, with the jar at 24 MB and about 100 MB from two APKs and a .pdb that were deleted long ago but remain in history. Keep large third-party binaries out of the repo; dropping the old ones from history is a Tier 4 rewrite left to the maintainer.
- 2026-12-29: `security/link-tracer/` never executes page code; `js_values.py` evaluates only a small string-expression subset and reports the rest as unresolved. It keeps many `.py` files at the tool root on purpose: `ts pack --all` bundles a folder holding exactly one `.py`, which would break this tool. Its samples use `.example` domains and invented codes; keep real tracking codes and real spam domains out of this public repo.
- 2027-01-01: `media/pdf-to-markdown/` is the only copy of the academic-paper PDF parser; `code-security-research` imports it from a nearby checkout (or `TOOL_SCRIPTS_DIR`). Its helper is inlined by `ts pack` through `# @use-local:`. PyMuPDF stays `<2`: on 2.3 (compared on six papers, 2027-01-01) crops were cut and some tables lost, though a few other tables were gained. `ts` now prefers the script named after the folder. `ts.ps1` has no `param()` block on purpose (it would bind tool options such as `-o`), and `Invoke-ToolRunner` reports its exit code through `$script:ToolExitCode` so tool output is not captured.
- 2027-01-02: Added `teaching/assignment-grading-kit/` (organize / fonts / records / export) from a private grading workspace. Student submissions, rosters, grades, grading policy (caps, bonus rules) and real student cases stay out of this public repo; its `.gitignore` also blocks pdf/docx/xlsx/png/jsonl. The kit was committed with no scope because `tools/lint_commits.py` and `tools/project.json` had missed the documents/web/teaching/dev scopes from the category regroup; fixed in a1751df (they now match the CI policy; scaffold has no sync command, so keep the three lists in step by hand). `teaching/homework-submission-analyzer/README.zh-TW.md` already shows what looks like a real student ID and name in its column examples (left for the maintainer; it is in published history).
- 2027-01-02: Commit scopes cut to 13 (core, common, security, documents, web, teaching, dev, cli, docs, ci, setup, catalog, agent). Dropped data/media/text/ai (regrouped categories), test/chore (repeat the type), deps and automation (maintainer's call). The two unfinished tools still under `automation/` commit with another scope or none. Keep four lists in step by hand: `tools/lint_commits.py`, `tools/project.json`, `.github/workflows/policy.yml`, AGENTS.md.
- 2027-01-02: Renamed four tools so the name states their scope: assignment-grading-kit -> eeclass-grading-kit, image-text-verifier -> survey-scan-verifier, grade-auto-recorder -> grade-recorder, a2-reproduction -> a2-paper-reproduction (old `ts run` names and release links break; no aliases, as in ADR 0004). `setup/tapster` was kept: Tapster is the maintainer's product name (separate repo, GUI history file `.tapster_history.txt`). Draft `docs/adr/0005-tool-scope-in-names-and-public-catalog.md` is untracked and not yet accepted.
- 2027-01-02: Added `dev/window-capturer/` and `dev/app-startup-benchmark/`, generalized from Clickra's untracked acceptance scripts (not committed). PrintWindow on a DPI-unaware window fills only the unscaled area, so the capture bitmap is divided by the monitor scale.
