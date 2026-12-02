#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
學生成績管理系統 - 檔案匯出模組 (Exporter)
支援 CSV 儲存與專業美化版 Excel (openpyxl) 導出（自動欄寬、凍結首行、斑馬紋）。
"""

import csv
import os
import sys
from datetime import datetime
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import openpyxl

_COMMON_LIB = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "..", "common", "lib"))
if os.path.isdir(_COMMON_LIB) and _COMMON_LIB not in sys.path:
    sys.path.insert(0, _COMMON_LIB)
from py.excel_utils import apply_table_style

from .models import Roster


class GradeExporter:
    """成績檔案匯出器"""

    @staticmethod
    def save_to_csv(
        roster: Roster,
        grades_map: Dict[str, str],
        output_dir: Path,
        custom_name: Optional[str] = None,
        column_name: str = "成績"
    ) -> Path:
        """將成績寫入 CSV 檔案"""
        output_dir = Path(output_dir)
        output_dir.mkdir(parents=True, exist_ok=True)

        today_str = datetime.now().strftime("%Y%m%d")
        file_prefix = custom_name.strip() if custom_name else f"grade_{today_str}"
        csv_path = output_dir / f"{file_prefix}.csv"

        rows = []
        for s in roster.students:
            score = grades_map.get(s.sid, "")
            rows.append({
                "帳號": s.sid,
                "姓名": s.name,
                column_name: score,
                "備註": ""
            })

        fieldnames = ["帳號", "姓名", column_name, "備註"]
        with open(csv_path, mode="w", encoding="utf-8-sig", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=fieldnames)
            writer.writeheader()
            writer.writerows(rows)

        return csv_path

    @staticmethod
    def convert_csv_to_excel(csv_path: Path, xlsx_path: Optional[Path] = None) -> Path:
        """將 CSV 轉為具備深藍表頭、最適欄寬、斑馬紋交替色的 Excel 檔案"""
        csv_path = Path(csv_path)
        xlsx_path = Path(xlsx_path) if xlsx_path else csv_path.with_suffix(".xlsx")

        if not csv_path.exists():
            raise FileNotFoundError(f"找不到 CSV 檔案: {csv_path}")

        rows = []
        with open(csv_path, mode="r", encoding="utf-8-sig") as f:
            reader = csv.reader(f)
            rows = [row for row in reader if any(cell.strip() for cell in row)]

        if not rows:
            raise ValueError("CSV 檔案為空，無法產生 Excel")

        wb = openpyxl.Workbook()
        ws = wb.active
        ws.title = "學生成績表"

        apply_table_style(ws, rows, font_name="微軟正黑體", freeze_header=True, min_width=12)

        wb.save(xlsx_path)
        return xlsx_path

    @classmethod
    def export_full(
        cls,
        roster: Roster,
        grades_map: Dict[str, str],
        output_dir: Path,
        custom_name: Optional[str] = None,
        column_name: str = "成績"
    ) -> Tuple[Path, Path]:
        """同時匯出 CSV 與美化版 Excel"""
        csv_path = cls.save_to_csv(roster, grades_map, output_dir, custom_name, column_name)
        xlsx_path = cls.convert_csv_to_excel(csv_path)
        return csv_path, xlsx_path
