# tool-scripts - Practical Automation, Security & Utility Scripts

[閱讀繁體中文版](README.zh-TW.md)

[![GitHub](https://img.shields.io/badge/GitHub-tool--scripts-blue)](https://github.com/Youchenjiang/tool-scripts)
[![Release](https://img.shields.io/github/v/release/Youchenjiang/tool-scripts)](https://github.com/Youchenjiang/tool-scripts/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Python](https://img.shields.io/badge/Python-3.8+-blue.svg)](https://www.python.org/downloads/)
[![Node.js](https://img.shields.io/badge/Node.js-16+-green.svg)](https://nodejs.org/)

> A curated collection of practical PowerShell, Python, and Node.js scripts and bootstrappers for everyday engineering and security workflows. Sister project of [kb-methods](https://github.com/Youchenjiang/kb-methods).

## Introduction

Script List is a curated collection of practical scripts and automation tools. It serves as the companion project to Method-List:

- **[Method-List](https://github.com/Youchenjiang/Method-List)**: 📚 Technical knowledge base (documentation)
- **Script-List**: 🛠️ Practical script tools (executable programs)

**Method-List teaches you "how to do it", Script-List gives you "tools to use directly".**

## 🧩 Modular Architecture & Single-File Bundler (`ts` CLI)

This repository uses a shared micro-library architecture (`common/lib/`) paired with an AST-based single-file bundler (`common/engine/bundle.ps1`) and a unified master CLI (`ts.bat`):

- **Master CLI (`ts.bat`)**:
  - `ts` — Open the interactive master console menu.
  - `ts doctor` — Full environment health check (JDK 21 / JDK 25 isolation, Miniforge/Conda, `aria2c`, `git`/`gh`, dual shortcuts).
  - `ts list` — List all tools across the 6 categories (`ai`, `automation`, `data`, `media`, `security`, `text`).
  - `ts run <tool>` — Run any PS1/Python/Node tool with automatic `.conda` / `npm` environment provisioning.
  - `ts pack <tool|--all>` — Resolve `# @use` / `# @use-py` pragmas and emit standalone `<tool>.ps1` / `<tool>.py` and single-file polyglot `<tool>.bat` (double-click ready, no zip needed).
- **One-Liner Cloud Install (Zero Git Clone)**:
  ```powershell
  irm https://github.com/Youchenjiang/tool-scripts/releases/latest/download/ts.ps1 | iex
  # Or directly launch a flagship security tool:
  irm https://github.com/Youchenjiang/tool-scripts/releases/latest/download/ida.ps1 | iex
  irm https://github.com/Youchenjiang/tool-scripts/releases/latest/download/ghidra.ps1 | iex
  irm https://github.com/Youchenjiang/tool-scripts/releases/latest/download/burp.ps1 | iex
  ```
- **Shared Micro-Libraries (`common/lib/`)**:
  - `ps/`: `Downloader`, `JavaEnv`, `CondaEnv`, `Shortcut`, `PathScanner`, `Tui`.
  - `py/` & `js/`: Cross-domain CLI/file/retry helpers.

## Table of Contents

- [Script List - A Collection of Practical Python, Node.js and Shell Scripts](#script-list---a-collection-of-practical-python-nodejs-and-shell-scripts)
  - [Introduction](#introduction)
  - [Table of Contents](#table-of-contents)
  - [Folder Structure](#folder-structure)
  - [🛠️ Available Tools](#️-available-tools)
    - [🤖 AI & LLM](#-ai--llm)
    - [⚙️ Automation](#️-automation)
    - [📊 Data & Verification](#-data--verification)
    - [📁 Media & Documents](#-media--documents)
    - [🛡️ Security](#️-security)
    - [📝 Text & Encoding](#-text--encoding)
  - [🚀 Quick Start](#-quick-start)
  - [Usage Guidelines](#usage-guidelines)
  - [🤝 Contributing](#-contributing)
  - [📜 License](#-license)
  - [🔗 Related Projects](#-related-projects)
  - [👤 Author](#-author)
  - [⭐ Show Your Support](#-show-your-support)

## Folder Structure

```
tool-scripts/
├── README.md
├── README.zh-TW.md
├── ts.bat                      # Master CLI entry (Windows)
├── ts.ps1                      # Master CLI & interactive console
├── common/                     # Shared micro-libraries & single-file bundler
│   ├── engine/bundle.ps1       # AST dependency resolver & polyglot .bat bundler
│   └── lib/{ps,py,js}/         # Shared PowerShell, Python & Node.js helpers
├── LICENSE
├── .gitignore
├── documents/                  # Documents and format conversion
│   ├── pdf-printer/                # Low-level Windows CLI direct print tool (bypasses browser OOM)
│   ├── survey-scan-verifier/       # Questionnaire image to CSV verification tool
│   ├── aac-to-mp3/                 # AAC/M4A to MP3 batch audio converter
│   ├── image-to-pdf/               # Simple image to PDF converter
│   ├── mhtml-to-pdf/               # MHTML to PDF converter (Google Slides)
│   ├── pdf-merger/                 # PDF file merging utility
│   ├── pdf-to-md/                  # PDF to Markdown with tables and figures
│   ├── pdf-to-pptx/                # PDF to editable PowerPoint converter (OCR for flattened pages)
│   ├── ppt-to-pdf/                 # PowerPoint to PDF converter
│   ├── pdf-contrast-enhancer/      # Scanned PDF handwriting contrast & signature darkener
│   ├── md-to-ieee-docx/            # Markdown to IEEE two-column academic Word (.docx) builder
│   ├── md-toolkit/                 # Markdown conversion, formatting, code extraction & TOC toolkit
│   ├── zh-text-converter/          # Chinese Simplified ↔ Traditional converter
│   ├── base64-converter/           # Base64 encoding/decoding utility
│   └── hex-to-ascii/               # Hexadecimal to ASCII converter
├── web/                        # Fetching, syncing and notifications
│   ├── discord-news-bot/           # Scheduled Discord news notification bot
│   ├── github-stars-sync/          # GitHub Star Lists Sync Utility
│   ├── url-health-checker/         # Concurrent URL availability and HTTP status checker
│   ├── hyread-scraper/             # HyRead eBook text scraper & converter
│   ├── image-downloader/           # Web image downloader and PDF merger
│   ├── cybersec-slide-downloader/  # CYBERSEC 2026 slide downloader
│   ├── hacker-news-scraper/        # The Hacker News 3-week article scraper & digest builder
│   └── cylab-challenge-exporter/   # CyLab Security Academy challenge exporter & checklist generator
├── teaching/                   # Teaching assistant work
│   ├── eeclass-grading-kit/        # eeclass package organiser, font check & grading records
│   ├── exam-seating-planner/       # Exam seat arrangement & projection seating chart generator
│   ├── grade-recorder/             # Student grading, suffix conflict resolver & Excel exporter
│   ├── eeclass-certificate-checker/ # eeclass certificate & CTF report checker
│   ├── lesson-plan-builder/        # Lesson plan (.docx) from a YAML content file
│   └── photo-splitter/             # Student photo extraction/splitting tool
├── setup/                      # Installers and system care
│   ├── tapster/                    # Lightweight input automation utility (typer, key hold, clicker)
│   ├── bannerlord-mod-checker/     # Mount & Blade II Bannerlord localization checker
│   ├── explorer-hang-fixer/        # Windows File Explorer freeze/deadlock one-click recovery tool
│   ├── burpsuite-pro-installer/    # Burp Suite Pro automated installer & JDK 21 pinned launcher
│   ├── ghidra-installer/           # Ghidra 12.2 + OpenJDK 25 LTS zero-console bootstrapper
│   ├── ida-pro-installer/          # IDA Pro 9.1 .conda + idapyswitch + idalib & patch bootstrapper
│   ├── remote-desktop-installer/   # Remote desktop privacy and virtual display installer
│   └── sqlmap-installer/           # Automated native Windows sqlmap installer & PATH configurator
├── security/                   # Security and analysis
│   ├── a2-paper-reproduction/      # Agentic Android Analysis reproduction
│   ├── android-intent-dast-suite/  # Android Intent Redirection DAST scanner & testbed suite
│   ├── password-security-checker/  # HIBP breach and strength checker
│   ├── pdf-password-cracker/       # High-performance PDF password recovery & crypto tool
│   ├── frida-apk-tool/             # Android APK patching with Frida hooks
│   ├── local-https-cert-helper/    # Local HTTPS self-signed certificate helper
│   ├── domain-cert-auditor/        # Automated domain asset and SSL/TLS certificate security auditor
│   ├── link-tracer/                # Suspicious link tracer with a local page and readable report
│   └── windows-endpoint-triage/    # Windows native endpoint emergency forensic triage & threat hunting tool
└── dev/                        # Development helpers
    ├── openai-chat/                # OpenAI Chat CLI with custom personas
    ├── code-split/                 # Codebase text splitting utility
    ├── git-branch-split/           # Split a mixed git branch into topic branches by file path
    ├── project-scaffold/           # Project scaffolding and engineering standard initializer
    ├── slide-deck-auditor/         # Presentation layout & semantic linter (dead space, letterbox, color semantics)
    ├── window-capturer/            # Window screenshots at set sizes
    └── app-startup-benchmark/      # Desktop program startup time and memory
```

## 🛠️ Available Tools

Practical script tools categorized by function:

### 📄 Documents & Format Conversion
- **Direct PDF Printer** ([documents/pdf-printer/](documents/pdf-printer/)) - Low-level Windows .NET sequential direct print tool that bypasses Chromium print preview memory crashes and spooler OOM. → [Details](documents/pdf-printer/README.md)
- **Survey Scan Verifier** ([documents/survey-scan-verifier/](documents/survey-scan-verifier/)) - Extract answers from scanned questionnaire images and automatically verify/fix them against an existing CSV dataset with targeted risk management. → [Details](documents/survey-scan-verifier/README.md)
- **AAC to MP3 Converter** ([documents/aac-to-mp3/](documents/aac-to-mp3/)) - High-performance multithreaded audio converter to batch convert AAC, M4A, and ADTS audio files into high-quality MP3s with metadata preservation. → [Details](documents/aac-to-mp3/README.md)
- **MHTML to PDF Converter** ([documents/mhtml-to-pdf/](documents/mhtml-to-pdf/)) - Convert Google Slides MHTML exports into zero-whitespace 16:9 PDFs. Features GUI file picker and offline mode. → [Details](documents/mhtml-to-pdf/README.md)
- **PDF Merger** ([documents/pdf-merger/](documents/pdf-merger/)) - Simple utility to merge multiple PDF files into a single document with customizable order. → [Details](documents/pdf-merger/README.md)
- **PDF to Markdown Converter** ([documents/pdf-to-md/](documents/pdf-to-md/)) - Convert PDFs, especially academic papers, into Markdown with tables and cropped figures. → [Details](documents/pdf-to-md/README.md)
- **PDF to Editable PPTX** ([documents/pdf-to-pptx/](documents/pdf-to-pptx/)) - Rebuild PDF pages as editable PowerPoint slides: text boxes, native shapes and clipped pictures; flattened or scanned pages go through OCR and are split into shape and picture layers. → [Details](documents/pdf-to-pptx/README.md)
- **Image to PDF** ([documents/image-to-pdf/](documents/image-to-pdf/)) - Convert a directory of images into a single PDF document. → [Details](documents/image-to-pdf/README.md)
- **PPT to PDF** ([documents/ppt-to-pdf/](documents/ppt-to-pdf/)) - Batch convert PowerPoint presentations (.pptx) to PDF format. → [Details](documents/ppt-to-pdf/README.md)
- **PDF Contrast Enhancer** ([documents/pdf-contrast-enhancer/](documents/pdf-contrast-enhancer/)) - Enhance handwritten signatures and text contrast in scanned PDFs with automatic background whitening and gamma curve darkening. → [Details](documents/pdf-contrast-enhancer/README.md)
- **MD to IEEE DOCX** ([documents/md-to-ieee-docx/](documents/md-to-ieee-docx/)) - Convert Markdown documents into IEEE two-column academic paper Word (`.docx`) files with `DFKai-SB` + `Times New Roman` typography and three-line tables. → [Details](documents/md-to-ieee-docx/README.md)
- **Markdown Toolkit** ([documents/md-toolkit/](documents/md-toolkit/)) - Lightweight utility toolkit for Markdown conversions (TXT/HTML to MD), quote-safe paragraph formatting, code block extraction, and TOC generation. → [Details](documents/md-toolkit/README.md)
- **Text Converter (Simplified ↔ Traditional Chinese)** ([documents/zh-text-converter/](documents/zh-text-converter/)) - Selective Chinese text conversion toolkit with review-before-convert workflow. → [Details](documents/zh-text-converter/README.md)
- **Base64 Converter** ([documents/base64-converter/](documents/base64-converter/)) - Utility for encoding and decoding strings or files to/from Base64 format. → [Details](documents/base64-converter/README.md)
- **Hex to ASCII** ([documents/hex-to-ascii/](documents/hex-to-ascii/)) - Convert hexadecimal strings to their ASCII text equivalents. → [Details](documents/hex-to-ascii/README.md)

### 🌐 Fetch, Sync & Notify
- **Discord News Bot** ([web/discord-news-bot/](web/discord-news-bot/)) - Periodically fetch The Hacker News and push unseen articles to a Discord channel, with persistent deduplication, configurable scheduling, embeds, and slash commands. → [Details](web/discord-news-bot/README.md)
- **GitHub Star Lists Sync Utility** ([web/github-stars-sync/](web/github-stars-sync/)) - Synchronize starred repositories into custom categorized GitHub Star Lists based on Markdown headings. → [Details](web/github-stars-sync/README.md)
- **URL Health Checker** ([web/url-health-checker/](web/url-health-checker/)) - High-performance concurrent URL availability and HTTP status verification in Python. → [Details](web/url-health-checker/README.md)
- **HyRead eBook Scraper** ([web/hyread-scraper/](web/hyread-scraper/)) - Extract text content from HyRead eBook platform via Chrome DevTools Protocol (CDP) iframe piercing and convert to Markdown. → [Details](web/hyread-scraper/README.md)
- **Image Downloader & PDF Converter** ([web/image-downloader/](web/image-downloader/)) - Batch download web images and automatically merge them into a PDF document. Supports smart sorting. → [Details](web/image-downloader/README.md)
- **CYBERSEC 2026 Slide Downloader** ([web/cybersec-slide-downloader/](web/cybersec-slide-downloader/)) - Node.js utility to fetch and download all presentation slides from the CYBERSEC 2026 conference backend. → [Details](web/cybersec-slide-downloader/README.md)
- **Hacker News Scraper** ([web/hacker-news-scraper/](web/hacker-news-scraper/)) - Node.js scraper utility to batch download the last 3 weeks of articles from The Hacker News as Markdown. → [Details](web/hacker-news-scraper/README.md)
- **CyLab Challenge Exporter** ([web/cylab-challenge-exporter/](web/cylab-challenge-exporter/)) - Export all challenges from CyLab Security Academy (picoCTF) and generate progress checklists. → [Details](web/cylab-challenge-exporter/README.md)

### 🎓 Teaching Assistant
- **eeclass Grading Kit** ([teaching/eeclass-grading-kit/](teaching/eeclass-grading-kit/)) - Organises eeclass assignment packages (collected attachments and per-student extracted text), checks PDF fonts, saves per-student subagent review records and exports the final grade sheet; includes the grading workflow and a subagent review prompt. → [Details](teaching/eeclass-grading-kit/README.md)
- **Exam Seating Planner** ([teaching/exam-seating-planner/](teaching/exam-seating-planner/)) - Arranges exam seats in real room layouts (grid rooms or irregular rooms read from a PowerPoint drawing), with exact seat spacing, required rooms and consecutive-ID separation, then generates projection-ready seating chart slides. → [Details](teaching/exam-seating-planner/README.md)
- **Student Grade Recorder** ([teaching/grade-recorder/](teaching/grade-recorder/)) - Automated student grading assistant supporting multi-column paste, smart last-two-digit conflict resolution, over-quota sanity check, and styled Excel report generation. → [Details](teaching/grade-recorder/README.md)
- **eeclass Certificate Checker** ([teaching/eeclass-certificate-checker/](teaching/eeclass-certificate-checker/)) - A Node.js utility for eeclass assignments that automatically parses PDF certificates, matches names, and generates a CSV report. → [Details](teaching/eeclass-certificate-checker/README.md)
- **Lesson Plan Builder** ([teaching/lesson-plan-builder/](teaching/lesson-plan-builder/)) - Builds a formatted ten-field lesson plan in Word from one YAML content file, and lists empty fields and leftover placeholders. → [Details](teaching/lesson-plan-builder/README.md)
- **Photo Splitter** ([teaching/photo-splitter/](teaching/photo-splitter/)) - Extract individual student portraits from group photos using face detection and roster mapping. → [Details](teaching/photo-splitter/README.md)

### 🔧 Setup & System Care
- **Remote Desktop Privacy Installer** ([setup/remote-desktop-installer/](setup/remote-desktop-installer/)) - Remote desktop privacy and virtual display installer. → [Details](setup/remote-desktop-installer/README.md)
- **Tapster (Input Automation Helper)** ([setup/tapster/](setup/tapster/)) - Lightweight input automation utility supporting auto typing, key holding, mouse auto-clicking, and macro replay with GUI & CLI. → [Details](setup/tapster/README.md)
- **Bannerlord Mod Localization Checker** ([setup/bannerlord-mod-checker/](setup/bannerlord-mod-checker/)) - Inspect localization status across all Mount & Blade II game modules. → [Details](setup/bannerlord-mod-checker/README.md)
- **Fix Explorer Hang** ([setup/explorer-hang-fixer/](setup/explorer-hang-fixer/)) - One-click Windows 10/11 File Explorer (`explorer.exe`) freeze and deadlock recovery tool (resets Home/Quick Access, clears destination caches, and restarts Explorer). → [Details](setup/explorer-hang-fixer/README.md)
- **Burp Suite Pro Installer** ([setup/burpsuite-pro-installer/](setup/burpsuite-pro-installer/)) - Automated Burp Suite Pro setup with aria2c acceleration, JDK 21 isolation, zero-console `javaw.exe` launcher, and dual shortcuts. → [Details](setup/burpsuite-pro-installer/README.md)
- **Ghidra 12.2 Bootstrapper** ([setup/ghidra-installer/](setup/ghidra-installer/)) - Automated Ghidra 12.2 + Adoptium OpenJDK 25 LTS installer with UTF-8 No BOM `launch.properties`, zero-console VBS wrapper, and dual shortcuts. → [Details](setup/ghidra-installer/README.md)
- **IDA Pro 9.1 Bootstrapper** ([setup/ida-pro-installer/](setup/ida-pro-installer/)) - Automated IDA Pro 9.1 setup with registry/multi-drive discovery, isolated `.conda` Python 3.11, `idapyswitch`, `idalib`, and dual shortcuts. → [Details](setup/ida-pro-installer/README.md)
- **sqlmap Installer (Windows)** ([setup/sqlmap-installer/](setup/sqlmap-installer/)) - Automated native Windows installer for sqlmap with UAC elevation, smart Python 3 detection, Git/ZIP fallback, wrapper generation, and system `PATH` registration. → [Details](setup/sqlmap-installer/README.md)

### 🛡️ Security Analysis
- **A2: Agentic Android Analysis** ([security/a2-paper-reproduction/](security/a2-paper-reproduction/)) - Reproduction of the A2 framework for automated mobile app vulnerability discovery and validation using multi-agent systems. → [Details](security/a2-paper-reproduction/README.md)
- **Android Intent DAST Suite** ([security/android-intent-dast-suite/](security/android-intent-dast-suite/)) - Dynamic application security testing scanner, automated verification scripts, and companion vulnerable/attacker testbed apps for Android Intent Redirection vulnerabilities. → [Details](security/android-intent-dast-suite/README.md)
- **Password Security Checker** ([security/password-security-checker/](security/password-security-checker/)) - PowerShell tool to check if passwords have been exposed in data breaches using HIBP API. → [Details](security/password-security-checker/README.md)
- **PDF Password Cracker** ([security/pdf-password-cracker/](security/pdf-password-cracker/)) - High-performance Python tool for cracking Standard Security Handler (R2-R4, 40/128-bit RC4) password-protected PDFs. → [Details](security/pdf-password-cracker/README.md)
- **Frida APK Tool** ([security/frida-apk-tool/](security/frida-apk-tool/)) - Toolkit for patching Android APKs with Frida hooks for dynamic analysis and instrumentation. → [Details](security/frida-apk-tool/README.md)
- **Local HTTPS Certificate Helper** ([security/local-https-cert-helper/](security/local-https-cert-helper/)) - OpenSSL tool to quickly generate local Root CA and server certificates, with a Node.js test server. → [Details](security/local-https-cert-helper/README.md)
- **Domain Certificate & Attack Surface Auditor** ([security/domain-cert-auditor/](security/domain-cert-auditor/)) - Automated security audit and external attack surface management (EASM) tool to enumerate subdomains, detect expired or soon-to-expire SSL/TLS certificates, and flag unencrypted plaintext HTTP transmissions. → [Details](security/domain-cert-auditor/README.md)
- **Link Tracer** ([security/link-tracer/](security/link-tracer/)) - Paste a suspicious link into a local page and get a report of every redirect, decoded tracking values and domains to block, without running any page code. → [Details](security/link-tracer/README.md)
- **Windows Endpoint Forensic Triage** ([security/windows-endpoint-triage/](security/windows-endpoint-triage/)) - Native Windows PowerShell incident response triage suite covering live triage, automated watcher daemon with incident snapshots, retrospective historical forensics, and native 3-pillar autostart item management. → [Details](security/windows-endpoint-triage/README.md)
- **CTF Workspace Installer** - moved to [sec-range-kit](https://github.com/Youchenjiang/sec-range-kit/tree/main/rangekit/ctf/installer).

### 💻 Development Helpers
- **OpenAI Chat CLI** ([dev/openai-chat/](dev/openai-chat/)) - Command-line interface for OpenAI Chat API with customizable conversation styles. Features include Zhuge Liang persona, multi-language support, and history management. → [Details](dev/openai-chat/README.md)
- **Code Split Utility** ([dev/code-split/](dev/code-split/)) - A tool to filter, chunk, and split large codebase files into smaller text files for context window-limited AI models. → [Details](dev/code-split/README.md)
- **Git Branch Split** ([dev/git-branch-split/](dev/git-branch-split/)) - Split a branch that mixes several topics into one branch per topic, verify nothing was lost, and scan the history for risky files before publishing. → [Details](dev/git-branch-split/README.md)
- **Project Scaffolding System** ([dev/project-scaffold/](dev/project-scaffold/)) - Automated engineering standards, git hooks, and three-stage security CI covering PR gates, post-merge validation, SBOM, DefectDojo, Dependency-Track, Greenbone, Faraday, and Wazuh. → [Details](dev/project-scaffold/README.md) · [Security CI](dev/project-scaffold/SECURITY-CI.md)
- **Slide Deck Auditor** ([dev/slide-deck-auditor/](dev/slide-deck-auditor/)) - Automated static analysis tool for presentations and cards, eliminating dead-space voids, letterbox borders, inverted defense colors, and AI fluff. → [Details](dev/slide-deck-auditor/README.md)
- **Window Capturer** ([dev/window-capturer/](dev/window-capturer/)) - Launches a desktop program and saves screenshots of its window at set logical sizes, optionally clicking through to a page first. → [Details](dev/window-capturer/README.md)
- **App Startup Benchmark** ([dev/app-startup-benchmark/](dev/app-startup-benchmark/)) - Measures window appearance time and idle memory of a desktop program over repeated launches. → [Details](dev/app-startup-benchmark/README.md)

## 🚀 Quick Start

### Prerequisites

- Python 3.8 or higher
- Node.js 16.0 or higher
- pip / npm

### Installation

1. Clone the repository:

```bash
git clone https://github.com/Youchenjiang/tool-scripts.git
cd tool-scripts
```

2. Run any tool with automatic environment provisioning via `ts.bat`:

```powershell
.\ts.bat doctor
.\ts.bat run ida
.\ts.bat run pdf-contrast-enhancer scan.pdf
```
cd Script-List
```

2. Navigate to the script you want to use:

```bash
cd category/script-name
```

3. Install dependencies (if required):

```bash
pip install -r requirements.txt
# or for Node.js tools:
npm install
```

4. Run the script according to its dedicated README instructions.

---

## Usage Guidelines

Each script includes:

- **README.md / README.zh-TW.md**: Detailed documentation and usage instructions
- **requirements.txt / package.json**: List of dependencies
- **examples/**: Sample inputs and outputs

Please read the individual script's README for specific usage instructions.

---

## 🤝 Contributing

Contributions are welcome! Here's how to contribute:

1. Fork the repository
2. Create a new branch (`git checkout -b feature/amazing-script`)
3. Make your changes
4. Commit your changes (`git commit -m 'Add amazing script'`)
5. Push to the branch (`git push origin feature/amazing-script`)
6. Open a Pull Request

---

## 📜 License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

---

## 🔗 Related Projects

- [Method-List](https://github.com/Youchenjiang/Method-List) - Technical knowledge base and solutions
- [Clickra](https://github.com/Youchenjiang/Clickra) - Windows modern context menu extension utility (promoted to a standalone repository)

---

## 👤 Author

**Youchen Jiang**

- GitHub: [@Youchenjiang](https://github.com/Youchenjiang)

---

## ⭐ Show Your Support

Give a ⭐️ if this project helped you!
