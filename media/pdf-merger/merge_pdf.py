# -*- coding: utf-8 -*-
"""
# @tool-id: pdf-merger
# @use-py: cli_utils, tui
"""

import sys
import os
import glob
import argparse

# region CommonPyLoader
_COMMON_LIB = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "common", "lib"))
if os.path.isdir(_COMMON_LIB) and _COMMON_LIB not in sys.path:
    sys.path.insert(0, _COMMON_LIB)
from py.cli_utils import ensure_utf8_stdio
from py.tui import tui_confirm, tui_err, tui_info, tui_step, tui_warn
# endregion CommonPyLoader

ensure_utf8_stdio()
from pypdf import PdfWriter

def collect_files(input_paths):
    pdf_files = []
    
    for path in input_paths:
        if os.path.isfile(path):
            if path.lower().endswith('.pdf'):
                pdf_files.append(path)
            else:
                print(f"Warning: '{path}' is not a PDF file. Skipped.")
        elif os.path.isdir(path):
            print(f"Scanning directory: {path}")
            # key=os.path.getmtime could be an option, but name sort is safer default
            found = sorted(glob.glob(os.path.join(path, "*.pdf"))) 
            if found:
                pdf_files.extend(found)
            else:
                print(f"Warning: No PDF files found in '{path}'.")
        else:
            print(f"Warning: '{path}' not found. Skipped.")
            
    return pdf_files

def merge_pdfs(files, output_path):
    merger = PdfWriter()
    
    try:
        for pdf in files:
            print(f"Adding: {pdf}")
            merger.append(pdf)
        
        print(f"Writing to: {output_path}")
        merger.write(output_path)
        merger.close()
        tui_info("Done!")
    except Exception as e:
        tui_err(f"Error merging PDFs: {e}")

def main():
    parser = argparse.ArgumentParser(description="Merge multiple PDF files into one.")
    parser.add_argument("inputs", nargs="+", help="Input files or directories")
    parser.add_argument("-o", "--output", default="merged.pdf", help="Output PDF filename (default: merged.pdf)")
    
    args = parser.parse_args()
    
    files = collect_files(args.inputs)
    
    if not files:
        tui_warn("No PDF files found to merge.")
        sys.exit(0)
        
    tui_step(f"Found {len(files)} files to merge:")
    for f in files:
        print(f" - {f}")
        
    print(f"\nOutput file: {args.output}")
    
    if not tui_confirm("Start merging?", default=True):
        tui_warn("Aborted.")
        sys.exit(0)
        
    merge_pdfs(files, args.output)

if __name__ == "__main__":
    main()
