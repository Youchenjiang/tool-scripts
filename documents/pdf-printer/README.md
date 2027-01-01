# Direct PDF Printer for Windows

A reliable Windows CLI printing tool designed to bypass Chrome / Edge browser print preview crashes and OOM errors when printing huge, multi-page scanned PDF documents.

## How it works

- Bypasses Chromium's memory-heavy print preview pipeline completely.
- Uses `PyMuPDF` for fast page rendering and streams pages sequentially via Windows .NET `System.Drawing.Printing.PrintDocument`.
- Tiny memory footprint, preventing Windows Print Spooler buffer overflows and 0 KB print failures.

## Usage

### Method 1: Drag & Drop
Simply **drag and drop any PDF file onto `print.bat`** to immediately dispatch it to your default printer.

### Method 2: Python CLI
```bash
python pdf_printer.py "path/to/document.pdf"
```

### Options
```bash
python pdf_printer.py a.pdf b.pdf --printer "Printer name" --dpi 300
```
Without `--printer` the system default printer is used; without a file it asks for one.
