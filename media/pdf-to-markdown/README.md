# PDF to Markdown Converter

Converts a PDF into Markdown, tuned for two-column academic papers: headings, reading order, tables, and figures cropped to PNG files.

[繁體中文版](README.zh-TW.md)

---

## Installation

```bash
pip install -r requirements.txt
```

PyMuPDF is held below 2: version 2.3 cuts some figures short and loses some tables. Some tables are missed on 1.x too, so check them against the PDF.

---

## Usage

```bash
# Outputs document.md, with figures in assets/document/ next to it
python pdf_to_markdown.py document.pdf

# Choose the output file; figures follow it (assets/<pdf name>/)
python pdf_to_markdown.py document.pdf -o notes/document.md

# Choose the figure folder
python pdf_to_markdown.py document.pdf -o notes/document.md --assets-dir notes/figures

# Omit the YAML front matter
python pdf_to_markdown.py document.pdf --no-metadata
```

If an `assets` folder already exists one level above the output folder, figures go there instead.

Figures are located by their captions (`Figure 1`, `Fig. 1`), so uncaptioned images are skipped and a crop can be slightly off. Check the images before relying on them.

---

## More options

```bash
python pdf_to_markdown.py papers/ -r -o notes/   # every PDF in a folder
python pdf_to_markdown.py lecture.pdf --all-images --inline-images --page-markers
python pdf_to_markdown.py locked.pdf --password secret --title "My title" --no-tables
```

When a `TABLE N` caption has no detected table, it is rebuilt from word positions and marked; check those against the PDF.

---

## Files

| File | Purpose |
| --- | --- |
| `pdf_to_markdown.py` | Command-line entry point |
| `lightweight_parser.py` | PyMuPDF layout parser |
| `evaluator.py` | Quality checks for the generated Markdown |
| `test_figure_regions.py` | Figure-cropping regression tests on synthetic pages: `python test_figure_regions.py` |

---

## License

MIT License
