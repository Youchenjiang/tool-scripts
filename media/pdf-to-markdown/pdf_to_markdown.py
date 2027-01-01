#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
PDF to Markdown Extraction Tool
Converts a PDF (tuned for academic papers) into Markdown with tables and cropped figures.
"""

import argparse
import os
import re
import sys
from typing import Optional


def convert_pdf_to_markdown(
    pdf_path: str,
    output_path: Optional[str] = None,
    assets_dir: Optional[str] = None,
    include_metadata: bool = True
) -> str:
    try:
        from lightweight_parser import convert_pdf_to_clean_markdown
    except ImportError as e:
        print(f"[Error] {e}. Install dependencies using: pip install -r requirements.txt", file=sys.stderr)
        sys.exit(1)

    if not os.path.isfile(pdf_path):
        print(f"[Error] File not found: {pdf_path}", file=sys.stderr)
        sys.exit(1)

    if not output_path:
        output_path = f"{os.path.splitext(pdf_path)[0]}.md"

    print(f"[*] Reading PDF: {pdf_path}")
    markdown, stats = convert_pdf_to_clean_markdown(pdf_path, output_path, assets_dir)

    if not include_metadata:
        markdown = re.sub(r'\A---\n.*?\n---\n\n?', '', markdown, flags=re.DOTALL)
        with open(stats["output_path"], "w", encoding="utf-8") as f:
            f.write(markdown)

    print(f"[+] Pages: {stats['pages']} | Tables: {stats['tables']} | Figures: {stats['figures']}")
    print(f"[+] Markdown file saved to: {stats['output_path']}")
    return stats["output_path"]


def main():
    parser = argparse.ArgumentParser(description="Convert PDF documents to Markdown with tables and figures")
    parser.add_argument("pdf", help="Path to input PDF file")
    parser.add_argument("-o", "--output", help="Path to output Markdown file (default: input_name.md)")
    parser.add_argument("--assets-dir", help="Folder for figure images (default: assets/<pdf name> next to the output)")
    parser.add_argument("--no-metadata", action="store_true", help="Omit the YAML front matter")
    parser.add_argument("--no-pages", action="store_true", help="Accepted for compatibility; page headings are no longer emitted")

    args = parser.parse_args()
    convert_pdf_to_markdown(
        pdf_path=args.pdf,
        output_path=args.output,
        assets_dir=args.assets_dir,
        include_metadata=not args.no_metadata
    )


if __name__ == "__main__":
    main()
