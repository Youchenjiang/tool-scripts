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
├── ai/                         # Artificial Intelligence & LLM tools
│   ├── openai-chat-cli/        # OpenAI Chat CLI with custom personas
│   └── A2-Reproduction/        # Agentic Android Analysis reproduction
├── automation/                 # Workflow & GUI automation
│   ├── code-split/             # Codebase text splitting utility
│   ├── git-branch-split/       # Split a mixed git branch into topic branches by file path
│   ├── discord-news-bot/       # Scheduled Discord news notification bot
│   ├── tapster/                # Lightweight input automation utility (typer, key hold, clicker)
│   ├── sync-github-stars/      # GitHub Star Lists Sync Utility
│   ├── url-health-checker/     # Concurrent URL availability and HTTP status checker
│   ├── bannerlord-mod-checker/ # Mount & Blade II Bannerlord localization checker
│   ├── project-scaffold/       # Project scaffolding and engineering standard initializer
│   ├── slide-deck-auditor/     # Presentation layout & semantic linter (dead space, letterbox, color semantics)
│   ├── direct-pdf-printer/     # Low-level Windows CLI direct print tool (bypasses browser OOM)
│   └── fix-explorer-hang/      # Windows File Explorer freeze/deadlock one-click recovery tool
├── data/                       # Data verification & extraction
│   ├── exam-seating-planner/   # Exam seat arrangement & projection seating chart generator
│   ├── grade-auto-recorder/    # Student grading, suffix conflict resolver & Excel exporter
│   ├── homework-submission-analyzer/ # Homework submission analysis utility
│   └── image-text-verifier/    # Questionnaire image to CSV verification tool
├── media/                      # Media & Document converters
│   ├── aac-to-mp3/             # AAC/M4A to MP3 batch audio converter
│   ├── hyread-scraper/         # HyRead eBook text scraper & converter
│   ├── image-downloader-pdf/   # Web image downloader and PDF merger
│   ├── image-to-pdf/           # Simple image to PDF converter
│   ├── mhtml-to-pdf/           # MHTML to PDF converter (Google Slides)
│   ├── pdf-merger/             # PDF file merging utility
│   ├── pdf-to-markdown/        # PDF to Markdown with tables and figures
│   ├── pdf-to-pptx/            # PDF to editable PowerPoint converter (OCR for flattened pages)
│   ├── photo-splitter/         # Student photo extraction/splitting tool
│   ├── ppt-to-pdf/             # PowerPoint to PDF converter
│   └── pdf-contrast-enhancer/  # Scanned PDF handwriting contrast & signature darkener
├── security/                   # Security & Analysis tools
│   ├── android-intent-dast-suite/ # Android Intent Redirection DAST scanner & testbed suite
│   ├── password-security-checker/ # HIBP breach and strength checker
│   ├── pdf-password-cracker/   # High-performance PDF password recovery & crypto tool
│   ├── frida-apk-tool/         # Android APK patching with Frida hooks
│   ├── cybersec-slide-downloader/ # CYBERSEC 2026 slide downloader
│   ├── hacker-news-scraper/    # The Hacker News 3-week article scraper & digest builder
│   ├── local-https-cert-helper/ # Local HTTPS self-signed certificate helper
│   ├── domain-cert-auditor/    # Automated domain asset and SSL/TLS certificate security auditor
│   ├── link-tracer/            # Suspicious link tracer with a local page and readable report
│   ├── cylab-challenge-exporter/ # CyLab Security Academy challenge exporter & checklist generator
│   ├── burpsuite-pro-installer/ # Burp Suite Pro automated installer & JDK 21 pinned launcher
│   ├── ghidra-bootstrapper/    # Ghidra 12.2 + OpenJDK 25 LTS zero-console bootstrapper
│   ├── ida-pro-bootstrapper/   # IDA Pro 9.1 .conda + idapyswitch + idalib & patch bootstrapper
│   ├── windows-endpoint-triage/ # Windows native endpoint emergency forensic triage & threat hunting tool
│   └── sqlmap-installer/       # Automated native Windows sqlmap installer & PATH configurator
└── text/                       # Text transformation & encoding
    ├── md-to-ieee-docx/        # Markdown to IEEE two-column academic Word (.docx) builder
    ├── markdown-toolkit/       # Markdown conversion, formatting, code extraction & TOC toolkit
    ├── text-converter-zh/      # Chinese Simplified ↔ Traditional converter
    ├── base64-converter/       # Base64 encoding/decoding utility
    └── hex-to-ascii/           # Hexadecimal to ASCII converter
```

## 🛠️ Available Tools

Practical script tools categorized by function:

### 🤖 AI & LLM
- **OpenAI Chat CLI** ([ai/openai-chat-cli/](ai/openai-chat-cli/)) - Command-line interface for OpenAI Chat API with customizable conversation styles. Features include Zhuge Liang persona, multi-language support, and history management. → [Details](ai/openai-chat-cli/README.md)
- **A2: Agentic Android Analysis** ([ai/A2-Reproduction/](ai/A2-Reproduction/)) - Reproduction of the A2 framework for automated mobile app vulnerability discovery and validation using multi-agent systems. → [Details](ai/A2-Reproduction/README.md)

### ⚙️ Automation
- **Code Split Utility** ([automation/code-split/](automation/code-split/)) - A tool to filter, chunk, and split large codebase files into smaller text files for context window-limited AI models. → [Details](automation/code-split/README.md)
- **Git Branch Split** ([automation/git-branch-split/](automation/git-branch-split/)) - Split a branch that mixes several topics into one branch per topic, verify nothing was lost, and scan the history for risky files before publishing. → [Details](automation/git-branch-split/README.md)
- **Discord News Bot** ([automation/discord-news-bot/](automation/discord-news-bot/)) - Periodically fetch The Hacker News and push unseen articles to a Discord channel, with persistent deduplication, configurable scheduling, embeds, and slash commands. → [Details](automation/discord-news-bot/README.md)
- **Tapster (Input Automation Helper)** ([automation/tapster/](automation/tapster/)) - Lightweight input automation utility supporting auto typing, key holding, mouse auto-clicking, and macro replay with GUI & CLI. → [Details](automation/tapster/README.md)
- **GitHub Star Lists Sync Utility** ([automation/sync-github-stars/](automation/sync-github-stars/)) - Synchronize starred repositories into custom categorized GitHub Star Lists based on Markdown headings. → [Details](automation/sync-github-stars/README.md)
- **URL Health Checker** ([automation/url-health-checker/](automation/url-health-checker/)) - High-performance concurrent URL availability and HTTP status verification in Python & PowerShell. → [Details](automation/url-health-checker/README.md)
- **Bannerlord Mod Localization Checker** ([automation/bannerlord-mod-checker/](automation/bannerlord-mod-checker/)) - Inspect localization status across all Mount & Blade II game modules. → [Details](automation/bannerlord-mod-checker/README.md)
- **Project Scaffolding System** ([automation/project-scaffold/](automation/project-scaffold/)) - Automated engineering standards, git hooks, and three-stage security CI covering PR gates, post-merge validation, SBOM, DefectDojo, Dependency-Track, Greenbone, Faraday, and Wazuh. → [Details](automation/project-scaffold/README.md) · [Security CI](automation/project-scaffold/SECURITY-CI.md)
- **Slide Deck Auditor** ([automation/slide-deck-auditor/](automation/slide-deck-auditor/)) - Automated static analysis tool for presentations and cards, eliminating dead-space voids, letterbox borders, inverted defense colors, and AI fluff. → [Details](automation/slide-deck-auditor/README.md)
- **Direct PDF Printer** ([automation/direct-pdf-printer/](automation/direct-pdf-printer/)) - Low-level Windows .NET sequential direct print tool that bypasses Chromium print preview memory crashes and spooler OOM. → [Details](automation/direct-pdf-printer/README.md)
- **Fix Explorer Hang** ([automation/fix-explorer-hang/](automation/fix-explorer-hang/)) - One-click Windows 10/11 File Explorer (`explorer.exe`) freeze and deadlock recovery tool (resets Home/Quick Access, clears destination caches, and restarts Explorer). → [Details](automation/fix-explorer-hang/README.md)

### 📊 Data & Verification
- **Exam Seating Planner** ([data/exam-seating-planner/](data/exam-seating-planner/)) - Arranges exam seats in real room layouts (grid rooms or irregular rooms read from a PowerPoint drawing), with exact seat spacing, required rooms and consecutive-ID separation, then generates projection-ready seating chart slides. → [Details](data/exam-seating-planner/README.md)
- **Student Grade Auto-Recorder** ([data/grade-auto-recorder/](data/grade-auto-recorder/)) - Automated student grading assistant supporting multi-column paste, smart last-two-digit conflict resolution, over-quota sanity check, and styled Excel report generation. → [Details](data/grade-auto-recorder/README.md)
- **Homework Submission Analyzer** ([data/homework-submission-analyzer/](data/homework-submission-analyzer/)) - A Node.js utility for eeclass assignments that automatically parses PDF certificates, matches names, and generates a CSV report. → [Details](data/homework-submission-analyzer/README.md)
- **Image-Text Verifier** ([data/image-text-verifier/](data/image-text-verifier/)) - Extract answers from scanned questionnaire images and automatically verify/fix them against an existing CSV dataset with targeted risk management. → [Details](data/image-text-verifier/README.md)

### 📁 Media & Documents
- **AAC to MP3 Converter** ([media/aac-to-mp3/](media/aac-to-mp3/)) - High-performance multithreaded audio converter to batch convert AAC, M4A, and ADTS audio files into high-quality MP3s with metadata preservation. → [Details](media/aac-to-mp3/README.md)
- **HyRead eBook Scraper** ([media/hyread-scraper/](media/hyread-scraper/)) - Extract text content from HyRead eBook platform via Chrome DevTools Protocol (CDP) iframe piercing and convert to Markdown. → [Details](media/hyread-scraper/README.md)
- **Image Downloader & PDF Converter** ([media/image-downloader-pdf/](media/image-downloader-pdf/)) - Batch download web images and automatically merge them into a PDF document. Supports smart sorting. → [Details](media/image-downloader-pdf/README.md)
- **MHTML to PDF Converter** ([media/mhtml-to-pdf/](media/mhtml-to-pdf/)) - Convert Google Slides MHTML exports into zero-whitespace 16:9 PDFs. Features GUI file picker and offline mode. → [Details](media/mhtml-to-pdf/README.md)
- **PDF Merger** ([media/pdf-merger/](media/pdf-merger/)) - Simple utility to merge multiple PDF files into a single document with customizable order. → [Details](media/pdf-merger/README.md)
- **PDF to Markdown Converter** ([media/pdf-to-markdown/](media/pdf-to-markdown/)) - Convert PDFs, especially academic papers, into Markdown with tables and cropped figures. → [Details](media/pdf-to-markdown/README.md)
- **PDF to Editable PPTX** ([media/pdf-to-pptx/](media/pdf-to-pptx/)) - Rebuild PDF pages as editable PowerPoint slides: text boxes, native shapes and clipped pictures; flattened or scanned pages go through OCR and are split into shape and picture layers. → [Details](media/pdf-to-pptx/README.md)
- **Image to PDF** ([media/image-to-pdf/](media/image-to-pdf/)) - Convert a directory of images into a single PDF document. → [Details](media/image-to-pdf/README.md)
- **PPT to PDF** ([media/ppt-to-pdf/](media/ppt-to-pdf/)) - Batch convert PowerPoint presentations (.pptx) to PDF format. → [Details](media/ppt-to-pdf/README.md)
- **Photo Splitter** ([media/photo-splitter/](media/photo-splitter/)) - Extract individual student portraits from group photos using face detection and roster mapping. → [Details](media/photo-splitter/README.md)
- **PDF Contrast Enhancer** ([media/pdf-contrast-enhancer/](media/pdf-contrast-enhancer/)) - Enhance handwritten signatures and text contrast in scanned PDFs with automatic background whitening and gamma curve darkening. → [Details](media/pdf-contrast-enhancer/README.md)

### 🛡️ Security
- **Android Intent DAST Suite** ([security/android-intent-dast-suite/](security/android-intent-dast-suite/)) - Dynamic application security testing scanner, automated verification scripts, and companion vulnerable/attacker testbed apps for Android Intent Redirection vulnerabilities. → [Details](security/android-intent-dast-suite/README.md)
- **Password Security Checker** ([security/password-security-checker/](security/password-security-checker/)) - PowerShell tool to check if passwords have been exposed in data breaches using HIBP API. → [Details](security/password-security-checker/README.md)
- **PDF Password Cracker** ([security/pdf-password-cracker/](security/pdf-password-cracker/)) - High-performance Python tool for cracking Standard Security Handler (R2-R4, 40/128-bit RC4) password-protected PDFs. → [Details](security/pdf-password-cracker/README.md)
- **Frida APK Tool** ([security/frida-apk-tool/](security/frida-apk-tool/)) - Toolkit for patching Android APKs with Frida hooks for dynamic analysis and instrumentation. → [Details](security/frida-apk-tool/README.md)
- **CYBERSEC 2026 Slide Downloader** ([security/cybersec-slide-downloader/](security/cybersec-slide-downloader/)) - Node.js utility to fetch and download all presentation slides from the CYBERSEC 2026 conference backend. → [Details](security/cybersec-slide-downloader/README.md)
- **Hacker News Scraper** ([security/hacker-news-scraper/](security/hacker-news-scraper/)) - Node.js scraper utility to batch download the last 3 weeks of articles from The Hacker News as Markdown. → [Details](security/hacker-news-scraper/README.md)
- **Local HTTPS Certificate Helper** ([security/local-https-cert-helper/](security/local-https-cert-helper/)) - OpenSSL tool to quickly generate local Root CA and server certificates, with a Node.js test server. → [Details](security/local-https-cert-helper/README.md)
- **Domain Certificate & Attack Surface Auditor** ([security/domain-cert-auditor/](security/domain-cert-auditor/)) - Automated security audit and external attack surface management (EASM) tool to enumerate subdomains, detect expired or soon-to-expire SSL/TLS certificates, and flag unencrypted plaintext HTTP transmissions. → [Details](security/domain-cert-auditor/README.md)
- **Link Tracer** ([security/link-tracer/](security/link-tracer/)) - Paste a suspicious link into a local page and get a report of every redirect, decoded tracking values and domains to block, without running any page code. → [Details](security/link-tracer/README.md)
- **CyLab Challenge Exporter** ([security/cylab-challenge-exporter/](security/cylab-challenge-exporter/)) - Export all challenges from CyLab Security Academy (picoCTF) and generate progress checklists. → [Details](security/cylab-challenge-exporter/README.md)
- **Burp Suite Pro Installer** ([security/burpsuite-pro-installer/](security/burpsuite-pro-installer/)) - Automated Burp Suite Pro setup with aria2c acceleration, JDK 21 isolation, zero-console `javaw.exe` launcher, and dual shortcuts. → [Details](security/burpsuite-pro-installer/README.md)
- **Ghidra 12.2 Bootstrapper** ([security/ghidra-bootstrapper/](security/ghidra-bootstrapper/)) - Automated Ghidra 12.2 + Adoptium OpenJDK 25 LTS installer with UTF-8 No BOM `launch.properties`, zero-console VBS wrapper, and dual shortcuts. → [Details](security/ghidra-bootstrapper/README.md)
- **IDA Pro 9.1 Bootstrapper** ([security/ida-pro-bootstrapper/](security/ida-pro-bootstrapper/)) - Automated IDA Pro 9.1 setup with registry/multi-drive discovery, isolated `.conda` Python 3.11, `idapyswitch`, `idalib`, and dual shortcuts. → [Details](security/ida-pro-bootstrapper/README.md)
- **Windows Endpoint Forensic Triage** ([security/windows-endpoint-triage/](security/windows-endpoint-triage/)) - Native Windows PowerShell incident response triage suite covering live triage, automated watcher daemon with incident snapshots, retrospective historical forensics, and native 3-pillar autostart item management. → [Details](security/windows-endpoint-triage/README.md)
- **CTF Workspace Installer** - moved to [sec-range-kit](https://github.com/Youchenjiang/sec-range-kit/tree/main/rangekit/ctf/installer).
- **sqlmap Installer (Windows)** ([security/sqlmap-installer/](security/sqlmap-installer/)) - Automated native Windows installer for sqlmap with UAC elevation, smart Python 3 detection, Git/ZIP fallback, wrapper generation, and system `PATH` registration. → [Details](security/sqlmap-installer/README.md)

### 📝 Text & Encoding
- **MD to IEEE DOCX** ([text/md-to-ieee-docx/](text/md-to-ieee-docx/)) - Convert Markdown documents into IEEE two-column academic paper Word (`.docx`) files with `DFKai-SB` + `Times New Roman` typography and three-line tables. → [Details](text/md-to-ieee-docx/README.md)
- **Markdown Toolkit** ([text/markdown-toolkit/](text/markdown-toolkit/)) - Lightweight utility toolkit for Markdown conversions (TXT/HTML to MD), quote-safe paragraph formatting, code block extraction, and TOC generation. → [Details](text/markdown-toolkit/README.md)
- **Text Converter (Simplified ↔ Traditional Chinese)** ([text/text-converter-zh/](text/text-converter-zh/)) - Selective Chinese text conversion toolkit with review-before-convert workflow. → [Details](text/text-converter-zh/README.md)
- **Base64 Converter** ([text/base64-converter/](text/base64-converter/)) - Utility for encoding and decoding strings or files to/from Base64 format. → [Details](text/base64-converter/README.md)
- **Hex to ASCII** ([text/hex-to-ascii/](text/hex-to-ascii/)) - Convert hexadecimal strings to their ASCII text equivalents. → [Details](text/hex-to-ascii/README.md)

---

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
