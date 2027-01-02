#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Build a lesson plan (.docx) from a YAML content file. See example.yaml for the format."""

import argparse
import os
import re
import sys

import yaml
from docx import Document
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from docx.shared import Cm, Pt, RGBColor

# Key in the content file -> heading printed in the document
FIELDS = (
    ("name", "教學活動名稱"),
    ("objectives", "對應教學目標"),
    ("design", "教學設計"),
    ("content", "教學活動內容"),
    ("student", "活動內容：學生端"),
    ("teacher", "活動內容：教師端"),
    ("tools", "AI 工具與功能"),
    ("ai_teacher", "AI 角色與流程：教師端"),
    ("ai_student", "AI 角色與流程：學生端"),
    ("assessment", "評量策略"),
)
MISSING = "【待補】"
TEXT_WIDTH_CM = 16.6
# Patterns worth a second look before the document goes to outside readers
DEFAULT_WARN_PATTERNS = (r"(?<![A-Za-z0-9])A\d{1,2}(?![A-Za-z0-9])", r"（[^（）]*填寫[^（）]*）")


class ContentError(ValueError):
    """The content file is malformed."""


class LessonPlan:
    def __init__(self, base_dir):
        self.base_dir = base_dir
        self.missing = []
        self.doc = Document()
        self._set_up_page()

    # ---------- styles ----------
    def _set_up_page(self):
        section = self.doc.sections[0]
        section.page_width, section.page_height = Cm(21), Cm(29.7)
        section.left_margin = section.right_margin = Cm(2.2)
        section.top_margin = section.bottom_margin = Cm(2)
        self._font("Normal", 12)
        normal = self.doc.styles["Normal"].paragraph_format
        normal.space_after, normal.line_spacing = Pt(5), 1.2
        self._font("Title", 20, "000000")
        self._font("Heading 1", 16, "1F3864")
        self._font("Heading 2", 13, "1F3864")
        self._font("List Bullet", 12)
        self._page_number(section.footer.paragraphs[0])

    def _font(self, name, size, heading_color=None):
        style = self.doc.styles[name]
        style.font.name, style.font.size = "Times New Roman", Pt(size)
        fonts = style.element.get_or_add_rPr().get_or_add_rFonts()
        fonts.set(qn("w:eastAsia"), "標楷體")
        for attr in ("asciiTheme", "hAnsiTheme", "eastAsiaTheme"):  # theme fonts win over names
            fonts.attrib.pop(qn("w:" + attr), None)
        if heading_color:
            style.font.bold = True
            style.font.color.rgb = RGBColor.from_string(heading_color)

    @staticmethod
    def _page_number(paragraph):
        paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
        run = paragraph.add_run()
        for kind in ("begin", None, "end"):
            element = OxmlElement("w:fldChar" if kind else "w:instrText")
            if kind:
                element.set(qn("w:fldCharType"), kind)
            else:
                element.text = "PAGE"
            run._r.append(element)

    # ---------- blocks ----------
    @staticmethod
    def _runs(paragraph, text):
        """Print text; anything inside 【】 becomes bold."""
        for part in re.split(r"(【[^】]+】)", str(text)):
            if part:
                run = paragraph.add_run(part)
                if part.startswith("【"):
                    run.bold = True
                if part == MISSING:
                    run.font.color.rgb = RGBColor(0xC0, 0, 0)

    def paragraph(self, text):
        self._runs(self.doc.add_paragraph(), text)

    def bullets(self, items):
        for item in items:
            self._runs(self.doc.add_paragraph(style="List Bullet"), item)

    def steps(self, items):
        for number, item in enumerate(items, 1):
            paragraph = self.doc.add_paragraph()
            paragraph.paragraph_format.left_indent = Cm(0.9)
            paragraph.paragraph_format.first_line_indent = Cm(-0.7)
            self._runs(paragraph, f"{number}. {item}")

    def table(self, spec):
        rows = spec["rows"]
        columns = len(rows[0])
        if any(len(row) != columns for row in rows):
            raise ContentError(f"表格每列的欄數不同：{rows[0]}")
        widths = spec.get("widths") or [TEXT_WIDTH_CM / columns] * columns
        if len(widths) != columns:
            raise ContentError(f"widths 要有 {columns} 個數字：{rows[0]}")
        table = self.doc.add_table(rows=0, cols=columns)
        table.style, table.autofit = "Table Grid", False
        for index, values in enumerate(rows):
            header = index == 0
            row = table.add_row()
            properties = row._tr.get_or_add_trPr()
            properties.append(OxmlElement("w:cantSplit"))
            if header:
                properties.append(OxmlElement("w:tblHeader"))
            for cell, value, width in zip(row.cells, values, widths):
                cell.width = Cm(width)
                paragraph = cell.paragraphs[0]
                paragraph.paragraph_format.space_after = Pt(2)
                paragraph.paragraph_format.keep_with_next = header  # no header alone at a page end
                self._runs(paragraph, value)
                for run in paragraph.runs:
                    run.font.size = Pt(11)
                    if header:
                        run.bold = True
                if header:
                    shade = OxmlElement("w:shd")
                    shade.set(qn("w:val"), "clear")
                    shade.set(qn("w:fill"), "DCE6F1")
                    cell._tc.get_or_add_tcPr().append(shade)
        self.doc.add_paragraph().paragraph_format.space_after = Pt(2)

    def figure(self, spec):
        files = spec["files"] if isinstance(spec["files"], list) else [spec["files"]]
        for name in files:
            path = os.path.join(self.base_dir, name)
            if not os.path.isfile(path):
                raise ContentError(f"找不到圖片：{path}")
            paragraph = self.doc.add_paragraph()
            paragraph.alignment = WD_ALIGN_PARAGRAPH.CENTER
            paragraph.paragraph_format.space_after = Pt(3)
            paragraph.paragraph_format.keep_with_next = True  # stay with the caption
            paragraph.add_run().add_picture(path, width=Cm(spec.get("width", 12)))
            paragraph._p.xpath(".//wp:docPr")[0].set("descr", spec["caption"])
        caption = self.doc.add_paragraph()
        caption.alignment = WD_ALIGN_PARAGRAPH.CENTER
        caption.paragraph_format.space_after = Pt(8)
        caption.add_run(spec["caption"]).font.size = Pt(10.5)

    def blocks(self, value, where):
        """A string, or a list of strings and {bullets|steps|table|figure: ...}."""
        if value in (None, "", []):
            self.missing.append(where)
            self.paragraph(MISSING)
            return
        draw = {"bullets": self.bullets, "steps": self.steps, "table": self.table, "figure": self.figure}
        for block in value if isinstance(value, list) else [value]:
            if not isinstance(block, dict):
                self.paragraph(block)
            elif len(block) == 1 and next(iter(block)) in draw:
                kind, spec = next(iter(block.items()))
                try:
                    draw[kind](spec)
                except (KeyError, TypeError) as error:
                    raise ContentError(f"{where} 的 {kind} 格式不對：{error}") from error
            else:
                raise ContentError(f"{where} 有不認得的內容：{list(block)}（含冒號的文字請加引號）")

    # ---------- document ----------
    def build(self, content):
        self.doc.add_heading(content["title"], 0)
        if content.get("subtitle"):
            self.paragraph(content["subtitle"])
        if content.get("overview"):
            self.table({"rows": [["項目", "內容"], *content["overview"]], "widths": [3.2, 13.4]})
        self._sections(content.get("before"))
        known = {key for key, _ in FIELDS}
        for activity in content.get("activities") or []:
            title, fields = activity["title"], activity.get("fields") or {}
            if set(fields) - known:
                raise ContentError(f"{title} 有不認得的欄位：{sorted(set(fields) - known)}")
            self.doc.add_heading(title, 1)
            for number, (key, label) in enumerate(FIELDS, 1):
                self.doc.add_heading(f"{number}. {label}", 2)
                self.blocks(fields.get(key), f"{title}／{label}")
        self._sections(content.get("after"))

    def _sections(self, sections):
        for section in sections or []:
            self.doc.add_heading(section["heading"], 1)
            self.blocks(section.get("blocks"), section["heading"])

    def text(self):
        return [node.text for node in self.doc.element.body.iter(qn("w:t")) if node.text]


def main():
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description="由 YAML 內容檔產生教案 Word 檔")
    parser.add_argument("content", help="內容檔（格式見 example.yaml）；圖片路徑以它所在的資料夾為準")
    parser.add_argument("output", help="輸出的 .docx")
    parser.add_argument("-f", "--force", action="store_true", help="覆寫已存在的檔案（手動修改會消失）")
    args = parser.parse_args()

    if os.path.exists(args.output) and not args.force:
        sys.exit(f"[Error] {args.output} 已存在，可能有手動修改。確定要覆寫請加 --force")
    try:
        with open(args.content, encoding="utf-8-sig") as handle:
            content = yaml.safe_load(handle)
        if not isinstance(content, dict) or not content.get("title"):
            raise ContentError("內容檔要有 title")
        plan = LessonPlan(os.path.dirname(os.path.abspath(args.content)))
        plan.build(content)
        plan.doc.save(args.output)
    except (ContentError, yaml.YAMLError, KeyError, OSError) as error:
        sys.exit(f"[Error] {type(error).__name__}: {error}")

    print(f"[OK] {args.output}")
    for where in plan.missing:
        print(f"[待補] {where}")
    for pattern in content.get("warn_patterns", DEFAULT_WARN_PATTERNS):
        hits = sorted({match.group(0) for text in plan.text() for match in re.finditer(pattern, text)})
        if hits:
            more = f" 等 {len(hits)} 種" if len(hits) > 5 else ""
            print(f"[請檢查] {'、'.join(hits[:5])}{more}")


if __name__ == "__main__":
    main()
