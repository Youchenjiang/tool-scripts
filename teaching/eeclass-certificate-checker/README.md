# 🎓 eeclass Certificate Checker

A Node.js tool designed to accelerate the statistics and review of student homework submissions and certificates downloaded from eeclass.

[閱讀繁體中文版](README.zh-TW.md)

## Features
- Automatically parses eeclass homework zip extractions.
- Validates PDF certificates using `pdf-parse`.
- Generates a CSV report summarizing student completion statuses.

## Prerequisites
- Node.js installed on your system.

## Usage
1. Copy `roster.example.csv` to `roster.csv` and fill in every enrolled student (`student ID,name`). `roster.csv` holds real personal data and is git-ignored; never commit it.
2. Place the extracted eeclass folders in the same directory.
3. Run `node run-report.js`, or `node run-report.js <path/to/roster.csv>` to keep the roster elsewhere.
4. A `submission_report.csv` will be generated automatically.
