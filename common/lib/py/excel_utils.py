"""Shared Excel (.xlsx / .csv) reading, styling, and auto-fit helpers."""

import csv
import math
import re
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path
from typing import Any, Iterable, List, Sequence, Union


def _col_letter_to_index(c_ref: str) -> int:
    m = re.match(r"^([A-Za-z]+)", c_ref)
    if not m:
        return 0
    idx = 0
    for ch in m.group(1).upper():
        idx = idx * 26 + (ord(ch) - ord("A") + 1)
    return idx - 1


def read_xlsx_builtin(path: Union[str, Path]) -> List[List[str]]:
    """Lightweight stdlib .xlsx reader (no pandas or openpyxl required)."""
    with zipfile.ZipFile(path) as z:
        ns = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
        shared: List[str] = []
        if "xl/sharedStrings.xml" in z.namelist():
            tree = ET.fromstring(z.read("xl/sharedStrings.xml"))
            for si in tree.findall(f".//{ns}si"):
                parts = [t.text for t in si.findall(f".//{ns}t") if t.text]
                shared.append("".join(parts))

        sheet_names = [n for n in z.namelist() if n.startswith("xl/worksheets/sheet")]
        if not sheet_names:
            return []
        sheet_tree = ET.fromstring(z.read(sheet_names[0]))

        matrix: List[List[str]] = []
        for row in sheet_tree.findall(f".//{ns}row"):
            row_dict = {}
            for c in row.findall(f"{ns}c"):
                c_idx = _col_letter_to_index(c.attrib.get("r", ""))
                v = c.find(f"{ns}v")
                t = c.attrib.get("t")
                val = ""
                if v is not None and v.text:
                    if t == "s" and shared and int(v.text) < len(shared):
                        val = shared[int(v.text)]
                    else:
                        val = v.text
                row_dict[c_idx] = val
            max_c = max(row_dict.keys()) if row_dict else 0
            matrix.append([row_dict.get(i, "") for i in range(max_c + 1)])
        return matrix


def read_table_rows(path: Union[str, Path]) -> List[List[str]]:
    """Read .xlsx/.xls/.csv into a 2D list of strings (pandas preferred, stdlib fallback)."""
    p = Path(path)
    ext = p.suffix.lower()

    try:
        import pandas as pd  # type: ignore

        if ext in (".xlsx", ".xls"):
            df = pd.read_excel(p, header=None)
            return [[str(x) if str(x) != "nan" else "" for x in row] for row in df.values.tolist()]
        if ext == ".csv":
            try:
                df = pd.read_csv(p, header=None, encoding="utf-8")
            except UnicodeDecodeError:
                df = pd.read_csv(p, header=None, encoding="big5")
            return [[str(x) if str(x) != "nan" else "" for x in row] for row in df.values.tolist()]
    except ImportError:
        pass

    if ext == ".xlsx":
        return read_xlsx_builtin(p)
    if ext == ".csv":
        for enc in ("utf-8", "big5"):
            try:
                with open(p, "r", encoding=enc, errors="strict") as f:
                    return list(csv.reader(f))
            except UnicodeDecodeError:
                continue
        with open(p, "r", encoding="utf-8", errors="ignore") as f:
            return list(csv.reader(f))

    raise ValueError(f"Unsupported table format: {ext} (expected .xlsx or .csv)")


def auto_fit_columns(ws: Any, min_width: int = 12, padding: int = 4) -> None:
    """Auto-adjust openpyxl worksheet column widths with CJK full-width support."""
    from openpyxl.utils import get_column_letter

    for col in ws.columns:
        max_len = 0
        col_letter = get_column_letter(col[0].column)
        for cell in col:
            val_str = str(cell.value or "")
            width = sum(2 if ord(c) > 127 else 1 for c in val_str)
            if width > max_len:
                max_len = width
        ws.column_dimensions[col_letter].width = max(max_len + padding, min_width)


def apply_table_style(
    ws: Any,
    rows: Sequence[Sequence[Any]],
    font_name: str = "微軟正黑體",
    freeze_header: bool = True,
    min_width: int = 12,
) -> None:
    """Populate rows into an openpyxl worksheet with header styling, zebra stripes, and borders."""
    from openpyxl.styles import Alignment, Border, Font, PatternFill, Side

    header_font = Font(name=font_name, size=11, bold=True, color="FFFFFF")
    header_fill = PatternFill(start_color="1F4E79", end_color="1F4E79", fill_type="solid")
    data_font = Font(name=font_name, size=10)
    zebra_fill = PatternFill(start_color="F2F5F9", end_color="F2F5F9", fill_type="solid")
    white_fill = PatternFill(start_color="FFFFFF", end_color="FFFFFF", fill_type="solid")
    thin_border = Border(
        left=Side(style="thin", color="D9D9D9"),
        right=Side(style="thin", color="D9D9D9"),
        top=Side(style="thin", color="D9D9D9"),
        bottom=Side(style="thin", color="D9D9D9"),
    )
    center_align = Alignment(horizontal="center", vertical="center")

    for r_idx, row in enumerate(rows, start=1):
        is_header = r_idx == 1
        is_zebra = (r_idx % 2 == 0) and not is_header
        for c_idx, val in enumerate(row, start=1):
            cell = ws.cell(row=r_idx, column=c_idx, value=val)
            cell.border = thin_border
            cell.alignment = center_align
            if is_header:
                cell.font = header_font
                cell.fill = header_fill
            else:
                cell.font = data_font
                cell.fill = zebra_fill if is_zebra else white_fill

    if freeze_header:
        ws.freeze_panes = "A2"
    auto_fit_columns(ws, min_width=min_width)


def calc_wrapped_row_height(
    text: str,
    col_width: float,
    font_size: int = 12,
    line_spacing: int = 18,
    min_height: int = 80,
) -> int:
    """Estimate required row height (in pt) for wrapped CJK/ASCII text."""
    if not text:
        return min_height
    chars_per_line = max(1.0, (col_width * 0.85) * (10.0 / font_size))
    total_lines = 0
    for para in str(text).split("\n"):
        visual_len = sum(1.8 if ord(ch) > 127 else 1.0 for ch in para)
        total_lines += max(1, math.ceil(visual_len / chars_per_line))
    return max(min_height, total_lines * line_spacing + 14)
