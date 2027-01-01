#!/usr/bin/env python3
# -*- coding: utf-8 -*-
# @use-local: lightweight_parser
"""
PDF to Markdown Extraction Tool
Converts a PDF (tuned for academic papers) into Markdown with tables and cropped figures.
"""

import argparse
import base64
import os
import re
import sys
from typing import Optional

import pymupdf

from lightweight_parser import convert_pdf_to_clean_markdown


IMAGE_LINK = re.compile(r'(!\[[^\]]*\]\()<([^>]+\.(?:png|jpe?g))>(\))', re.IGNORECASE)
MIN_EMBEDDED_SIZE = 50  # skip icons and rules smaller than this (pixels)


def append_embedded_images(pdf_path: str, markdown: str, output_path: str, assets_dir: str,
                           password: Optional[str]) -> str:
    """Save every embedded raster image (captioned or not) and list them by page."""
    doc = pymupdf.open(pdf_path)
    if doc.needs_pass:
        doc.authenticate(password or "")
    seen, lines = set(), []
    for number, page in enumerate(doc, start=1):
        for image in page.get_images(full=True):
            xref = image[0]
            if xref in seen:
                continue
            seen.add(xref)
            pix = pymupdf.Pixmap(doc, xref)
            if pix.width < MIN_EMBEDDED_SIZE or pix.height < MIN_EMBEDDED_SIZE:
                continue
            if pix.colorspace and pix.colorspace.n > 3:
                pix = pymupdf.Pixmap(pymupdf.csRGB, pix)
            os.makedirs(assets_dir, exist_ok=True)
            target = os.path.join(assets_dir, f"p{number}_img{xref}.png")
            pix.save(target)
            link = os.path.relpath(target, os.path.dirname(output_path)).replace("\\", "/")
            lines.append(f"![Page {number} image](<{link}>)\n")
    if lines:
        markdown += "\n\n## Embedded images\n\n" + "\n".join(lines)
    return markdown


def inline_images(markdown: str, output_path: str) -> str:
    """Replace image links with data URIs so the Markdown file stands alone."""
    def encode(match):
        path = os.path.join(os.path.dirname(output_path), match.group(2))
        if not os.path.isfile(path):
            return match.group(0)
        with open(path, "rb") as f:
            data = base64.b64encode(f.read()).decode("ascii")
        kind = "png" if path.lower().endswith(".png") else "jpeg"
        return f"{match.group(1)}data:image/{kind};base64,{data}{match.group(3)}"
    return IMAGE_LINK.sub(encode, markdown)


def convert_pdf_to_markdown(
    pdf_path: str,
    output_path: Optional[str] = None,
    assets_dir: Optional[str] = None,
    include_metadata: bool = True,
    password: Optional[str] = None,
    title: Optional[str] = None,
    page_markers: bool = False,
    detect_tables: bool = True,
    all_images: bool = False,
    inline: bool = False
) -> str:
    if not os.path.isfile(pdf_path):
        print(f"[Error] File not found: {pdf_path}", file=sys.stderr)
        sys.exit(1)

    if not output_path:
        output_path = f"{os.path.splitext(pdf_path)[0]}.md"

    print(f"[*] Reading PDF: {pdf_path}")
    markdown, stats = convert_pdf_to_clean_markdown(
        pdf_path, output_path, assets_dir, password=password, title=title,
        page_markers=page_markers, detect_tables=detect_tables)
    saved = stats["output_path"]

    if not include_metadata:
        markdown = re.sub(r'\A---\n.*?\n---\n\n?', '', markdown, flags=re.DOTALL)
    if all_images:
        folder = assets_dir or os.path.join(os.path.dirname(saved), "assets",
                                            os.path.splitext(os.path.basename(pdf_path))[0])
        markdown = append_embedded_images(pdf_path, markdown, saved, folder, password)
    if inline:
        markdown = inline_images(markdown, saved)
    with open(saved, "w", encoding="utf-8") as f:
        f.write(markdown)

    print(f"[+] Pages: {stats['pages']} | Tables: {stats['tables']} | Figures: {stats['figures']}")
    print(f"[+] Markdown file saved to: {saved}")
    return saved


def convert_folder(folder: str, output_dir: Optional[str], recursive: bool, **options) -> int:
    """Convert every PDF in a folder; return how many failed."""
    pdfs = []
    for root, _, files in os.walk(folder):
        pdfs += [os.path.join(root, f) for f in sorted(files) if f.lower().endswith(".pdf")]
        if not recursive:
            break
    failed = 0
    for pdf in pdfs:
        stem = os.path.splitext(os.path.relpath(pdf, folder))[0]
        try:
            convert_pdf_to_markdown(pdf, os.path.join(output_dir or folder, f"{stem}.md"), **options)
        except Exception as e:
            print(f"[Error] {pdf}: {e}", file=sys.stderr)
            failed += 1
    print(f"[+] Converted {len(pdfs) - failed} of {len(pdfs)} PDF files")
    return failed


def main():
    parser = argparse.ArgumentParser(description="Convert PDF documents to Markdown with tables and figures")
    parser.add_argument("pdf", help="Path to a PDF file, or a folder of PDF files")
    parser.add_argument("-o", "--output", help="Output Markdown file, or output folder for a folder input")
    parser.add_argument("-r", "--recursive", action="store_true", help="Include subfolders of a folder input")
    parser.add_argument("--assets-dir", help="Folder for figure images (default: assets/<pdf name> next to the output)")
    parser.add_argument("--all-images", action="store_true", help="Also save embedded images that have no caption")
    parser.add_argument("--inline-images", action="store_true", help="Embed images in the Markdown as data URIs")
    parser.add_argument("--title", help="Override the document title")
    parser.add_argument("--password", help="Password for an encrypted PDF")
    parser.add_argument("--page-markers", action="store_true", help="Add a '## Page N' heading per page")
    parser.add_argument("--no-tables", action="store_true", help="Keep tables as plain text")
    parser.add_argument("--no-metadata", action="store_true", help="Omit the YAML front matter")

    args = parser.parse_args()
    options = dict(include_metadata=not args.no_metadata, password=args.password, page_markers=args.page_markers,
                   detect_tables=not args.no_tables, all_images=args.all_images, inline=args.inline_images)
    if os.path.isdir(args.pdf):
        if args.assets_dir or args.title:
            parser.error("--assets-dir and --title apply to a single PDF only")
        sys.exit(1 if convert_folder(args.pdf, args.output, args.recursive, **options) else 0)
    convert_pdf_to_markdown(args.pdf, args.output, args.assets_dir, title=args.title, **options)


if __name__ == "__main__":
    main()
