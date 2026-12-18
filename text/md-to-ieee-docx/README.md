# md-to-ieee-docx

[閱讀繁體中文版](README.zh-TW.md)

Convert Markdown documents into **IEEE two-column academic paper** Word (`.docx`) files with `DFKai-SB` (標楷體) + `Times New Roman` 9.5pt typography and academic three-line tables.

## Features

- **IEEE Two-Column Layout**: Full-width centered title followed by continuous two-column body text (`9.5pt`, justified, first-line indent).
- **Academic Three-Line Tables**: Top/header/bottom borders only, no vertical gridlines or background shading.
- **Automatic Wide Content Switching**:
  - Tables with `>= 4` columns and wide figures (`fig2` or aspect ratio `> 1.35`) automatically switch to single-column full width via continuous section breaks and return to two-column layout afterward without forcing page breaks.
- **Image Support**: Supports both standard Markdown `![caption](path.png)` and `[[IMG:name|caption]]`.

## Usage

```bash
npm install
node cli.js <input.md | source_dir> [-o output.docx] [-m full|reply] [--zh-font DFKai-SB]
```

Or via `tool-scripts` master CLI:

```powershell
ts run md-to-ieee-docx <input.md | source_dir>
```

## Test

```bash
npm test
```
