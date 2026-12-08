"""
# @tool-id: pdf-to-pptx
# @use-py: cli_utils

PDF to PPTX (PDF 轉可編輯 PowerPoint)

每一頁 PDF 變成一張投影片：
  * 文字 → 可編輯文字框（保留字級、顏色、粗體，同一段的多行合併成一個框）

用法：
  python pdf_to_pptx.py 海報.pdf
  python pdf_to_pptx.py 海報.pdf -o 輸出.pptx --pages 1-3
  python pdf_to_pptx.py 海報.pdf --font "Microsoft JhengHei"      # 全部改用指定字型
"""
from __future__ import annotations

import argparse
import math
import os
import re
import sys
import unicodedata
from dataclasses import dataclass, field

# region CommonPyLoader
_COMMON_LIB = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "common", "lib"))
if os.path.isdir(_COMMON_LIB) and _COMMON_LIB not in sys.path:
    sys.path.insert(0, _COMMON_LIB)
from py.cli_utils import ensure_utf8_stdio, require_package
# endregion CommonPyLoader

ensure_utf8_stdio()
fitz = require_package("pymupdf")
require_package("pptx", "python-pptx")

from pptx import Presentation  # noqa: E402
from pptx.dml.color import RGBColor  # noqa: E402
from pptx.enum.text import MSO_ANCHOR, MSO_AUTO_SIZE, PP_ALIGN  # noqa: E402
from pptx.oxml.ns import qn  # noqa: E402
from pptx.util import Emu, Pt  # noqa: E402
EMU_PER_PT = 12700
DESCENT = 0.2  # 字型下伸部約為字級的比例，用來對齊基線
MAX_SLIDE_EMU = 51206400  # PowerPoint 投影片尺寸上限 (56 吋)

# ---------------------------------------------------------------- 文字修正
# Canva 等工具常把常見字對應到「部首」碼位（例如 ⾏ ⻑ ⼈），複製出來看起來一樣但其實是別的字。
# Kangxi 部首 (U+2F00–2FDF) 用 NFKC 即可還原；CJK 部首補充 (U+2E80–2EFF) 沒有標準對應，這裡列常見的。
RADICAL_SUPPLEMENT = {
    "⺁": "厂", "⺄": "乙", "⺅": "亻", "⺆": "冂", "⺇": "几", "⺉": "刂", "⺌": "小", "⺍": "小",
    "⺎": "尢", "⺒": "巳", "⺓": "幺", "⺔": "彑", "⺕": "彐", "⺖": "忄", "⺘": "扌", "⺙": "攵",
    "⺛": "旡", "⺜": "日", "⺝": "月", "⺟": "母", "⺠": "民", "⺡": "氵", "⺢": "氺", "⺣": "灬",
    "⺤": "爫", "⺥": "爫", "⺦": "丬", "⺧": "牛", "⺨": "犭", "⺩": "王", "⺪": "疋", "⺫": "罒",
    "⺬": "示", "⺭": "礻", "⺮": "竹", "⺯": "糸", "⺰": "纟", "⺶": "羊", "⺷": "羊", "⺹": "耂",
    "⺺": "肀", "⺻": "聿", "⺼": "月", "⺽": "臼", "⺾": "艹", "⺿": "艹", "⻀": "艹", "⻁": "虎",
    "⻂": "衤", "⻃": "覀", "⻄": "西", "⻅": "见", "⻆": "角", "⻈": "讠", "⻉": "贝", "⻋": "车",
    "⻌": "辶", "⻍": "辶", "⻎": "辶", "⻏": "阝", "⻐": "钅", "⻑": "長", "⻒": "镸", "⻓": "长",
    "⻔": "门", "⻖": "阝", "⻗": "雨", "⻘": "青", "⻙": "韦", "⻚": "页", "⻛": "风", "⻜": "飞",
    "⻝": "食", "⻟": "飠", "⻠": "饣", "⻢": "马", "⻣": "骨", "⻤": "鬼", "⻥": "鱼", "⻦": "鸟",
    "⻧": "卤", "⻨": "麦", "⻩": "黄", "⻪": "黾", "⻫": "斉", "⻬": "齐", "⻭": "歯", "⻮": "齿",
    "⻯": "竜", "⻰": "龙", "⻱": "龜", "⻲": "亀", "⻳": "龟",
}


def fix_char(c: str) -> str:
    o = ord(c)
    if 0x2F00 <= o <= 0x2FDF or 0xF900 <= o <= 0xFAFF:
        return unicodedata.normalize("NFKC", c)
    return RADICAL_SUPPLEMENT.get(c, c)


SYMBOL_PUA = {0xB7: "•", 0xA7: "▪", 0xA8: "♦", 0xD8: "➢", 0xFC: "✓", 0x6C: "●", 0x6E: "■",
              0x71: "❑", 0x76: "❖", 0x9F: "•", 0xE0: "◊", 0x2D: "−", 0xAE: "→", 0xDE: "⇒"}


def symbol_char(c: str, font: str) -> str | None:
    """Symbol / Wingdings 字型常把項目符號放在私用區 (U+F0xx)"""
    o = ord(c)
    if 0xF020 <= o <= 0xF0FF and re.search(r"symbol|wingding|webding|dingbat", font, re.I):
        return SYMBOL_PUA.get(o - 0xF000, "•")
    return None


def is_bad_char(c: str) -> bool:
    o = ord(c)
    return o == 0xFFFD or 0xE000 <= o <= 0xF8FF or (o < 32 and c not in "\t")

# ---------------------------------------------------------------- 字型
def is_cjk(c: str) -> bool:
    o = ord(c)
    return (0x2E80 <= o <= 0x9FFF or 0xAC00 <= o <= 0xD7AF or 0xF900 <= o <= 0xFAFF
            or 0xFF00 <= o <= 0xFFEF or 0x20000 <= o <= 0x3FFFF)


def family_from_psname(ps: str) -> tuple[str, bool, bool]:
    """'AAAAAA+NotoSansTC-Bold' -> ('Noto Sans TC', bold, italic)"""
    name = ps.split("+", 1)[-1]
    base, _, style = name.partition("-")
    low = (style or base).lower()
    bold = any(k in low for k in ("bold", "black", "heavy", "semibold", "demibold"))
    italic = any(k in low for k in ("italic", "oblique"))
    if not style:  # e.g. 'Arial,Bold' 或 'ArialMT'
        base, _, style2 = base.partition(",")
        bold = bold or "bold" in style2.lower()
        base = re.sub(r"(MT|PS|PSMT)$", "", base)
    m = re.match(r"^(.*?CJK)(sc|tc|jp|kr|hk)$", base, re.I)
    if m:
        base = m.group(1) + m.group(2).upper()
    fam = re.sub(r"(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", " ", base).strip()
    return fam or name, bold, italic


def installed_font_families() -> set[str] | None:
    """Windows：從登錄檔讀已安裝字型名稱。其他系統回傳 None（不檢查）。"""
    if os.name != "nt":
        return None
    try:
        import winreg
    except ImportError:
        return None
    names: set[str] = set()
    key_path = r"SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts"
    for root in (winreg.HKEY_LOCAL_MACHINE, winreg.HKEY_CURRENT_USER):
        try:
            with winreg.OpenKey(root, key_path) as k:
                i = 0
                while True:
                    try:
                        n, _, _ = winreg.EnumValue(k, i)
                    except OSError:
                        break
                    i += 1
                    n = re.sub(r"\s*\((TrueType|OpenType|All res)\)\s*$", "", n)
                    for part in n.split("&"):
                        names.add(part.strip().lower())
        except OSError:
            pass
    return names


class FontResolver:
    def __init__(self, force: str | None, cjk_fallback: str, latin_fallback: str,
                 mapping: dict[str, str]):
        self.force = force
        self.cjk_fallback = cjk_fallback
        self.latin_fallback = latin_fallback
        self.mapping = {k.lower(): v for k, v in mapping.items()}
        self.installed = installed_font_families()
        self.report: dict[str, str] = {}

    def _is_installed(self, fam: str) -> bool:
        if self.installed is None:
            return True
        f = fam.lower()
        return any(n == f or n.startswith(f + " ") for n in self.installed)

    def resolve(self, fam: str, text: str) -> str:
        if self.force:
            out = self.force
        elif fam.lower() in self.mapping:
            out = self.mapping[fam.lower()]
        elif self._is_installed(fam):
            out = fam
        else:
            out = self.cjk_fallback if any(is_cjk(c) for c in text) else self.latin_fallback
        if out != fam:
            self.report.setdefault(fam, out)
        return out


# ---------------------------------------------------------------- 顏色 / XML 小工具
def to_rgb(col, n=None) -> RGBColor | None:
    if col is None:
        return None
    if isinstance(col, (int,)):
        return RGBColor((col >> 16) & 255, (col >> 8) & 255, col & 255)
    c = list(col)
    if len(c) == 1:
        c = c * 3
    elif len(c) == 4:  # CMYK
        k = c[3]
        c = [(1 - c[0]) * (1 - k), (1 - c[1]) * (1 - k), (1 - c[2]) * (1 - k)]
    c = [max(0, min(255, round(v * 255))) for v in c[:3]]
    return RGBColor(*c)


def set_alpha(fill_or_line_elem, opacity: float):
    if opacity is None or opacity >= 0.999:
        return
    srgb = fill_or_line_elem.find(".//" + qn("a:srgbClr"))
    if srgb is not None:
        a = srgb.makeelement(qn("a:alpha"), {"val": str(int(opacity * 100000))})
        srgb.append(a)


def name_shape(shape, name):
    try:
        shape.name = name
    except Exception:
        pass


# ---------------------------------------------------------------- 文字
@dataclass
class Ch:
    c: str
    x0: float
    x1: float
    ox: float
    oy: float
    font: str
    size: float
    color: RGBColor | None
    opacity: float
    bold: bool
    italic: bool
    seq: int
    d: tuple = (1.0, 0.0)  # 文字方向；座標 x0/x1/ox 是沿方向的距離，oy 是垂直方向


@dataclass
class Line:
    chars: list[Ch] = field(default_factory=list)

    @property
    def x0(self):
        return min(c.x0 for c in self.chars)

    @property
    def x1(self):
        return max(c.x1 for c in self.chars)

    @property
    def y(self):
        return self.chars[0].oy

    @property
    def size(self):
        return max(c.size for c in self.chars)

    @property
    def seq(self):
        return self.chars[0].seq

    def text(self):
        return "".join(c.c for c in self.chars)


def extract_lines(page) -> list[Line]:
    # rawdict 的字會套用 ActualText，當 texttrace 拿到 U+FFFD 時用它補
    raw: list[tuple[float, float, str]] = []
    for b in page.get_text("rawdict")["blocks"]:
        for l in b.get("lines", []):
            for s in l["spans"]:
                for ch in s["chars"]:
                    raw.append((ch["origin"][0], ch["origin"][1], ch["c"]))

    def raw_at(x, y):
        best, bd = None, 2.0
        for rx, ry, rc in raw:
            d = abs(rx - x) + abs(ry - y)
            if d < bd:
                best, bd = rc, d
        return best

    chars: list[Ch] = []
    for t in page.get_texttrace():
        if t.get("type") == 3 or t.get("opacity", 1) == 0:  # 隱形文字（OCR 層等）
            continue
        dx, dy = t["dir"]
        dx, dy = round(dx, 3), round(dy, 3)
        fam, bold, italic = family_from_psname(t["font"])
        bold = bold or bool(t.get("flags", 0) & 16)
        italic = italic or bool(t.get("flags", 0) & 2)
        col = to_rgb(t.get("color"))
        size = t["size"]
        for u, gid, origin, bb in t["chars"]:
            c = chr(u) if u > 0 else "\ufffd"
            c = symbol_char(c, t["font"]) or c
            if is_bad_char(c):
                r = raw_at(origin[0], origin[1])
                if r and not is_bad_char(r):
                    c = r
                else:
                    continue
            c = fix_char(c)
            # 轉到文字自己的座標系（沿著文字方向 / 垂直方向），旋轉文字也能正常分行
            a0 = origin[0] * dx + origin[1] * dy
            pv = -origin[0] * dy + origin[1] * dx
            ext = abs((bb[2] - bb[0]) * dx) + abs((bb[3] - bb[1]) * dy)
            if abs(dx) > 0.999:
                a0, a1 = (bb[0], bb[2]) if dx > 0 else (-bb[2], -bb[0])
            else:
                a1 = a0 + ext
            chars.append(Ch(c, a0, a1, a0, pv, fam, size, col,
                            t.get("opacity", 1.0), bold, italic, t["seqno"], (dx, dy)))

    return build_lines(chars)


def build_lines(chars: list[Ch], space_gap: float = 0.18) -> list[Line]:
    lines: list[Line] = []
    cur: Line | None = None
    for ch in chars:
        if cur is not None:
            last = cur.chars[-1]
            gap = ch.x0 - last.x1
            same_base = ch.d == last.d and abs(ch.oy - last.oy) < 0.35 * max(ch.size, last.size)
            if same_base and -0.4 * ch.size < gap < 1.2 * max(ch.size, last.size):
                if gap > space_gap * ch.size and last.c != " " and ch.c != " ":
                    cur.chars.append(Ch(" ", last.x1, ch.x0, last.x1, last.oy, last.font, last.size,
                                        last.color, last.opacity, last.bold, last.italic, last.seq, last.d))
                cur.chars.append(ch)
                continue
        cur = Line([ch])
        lines.append(cur)
    # 去掉頭尾空白
    out = []
    for l in lines:
        while l.chars and l.chars[-1].c == " ":
            l.chars.pop()
        while l.chars and l.chars[0].c == " ":
            l.chars.pop(0)
        if l.chars:
            out.append(l)
    return out


@dataclass
class Block:
    lines: list[Line]
    align: str = "l"


def group_blocks(lines: list[Line]) -> list[Block]:
    blocks: list[Block] = []
    for ln in lines:
        best = None
        for b in blocks:
            last = b.lines[-1]
            if last.chars[0].d != ln.chars[0].d:
                continue
            s = max(last.size, ln.size)
            dy = ln.y - last.y
            if not (0.8 * s < dy < 1.9 * s):
                continue
            if abs(ln.size - last.size) > 0.15 * s:
                continue
            # 中間不可夾別的行
            if any(o is not ln and o.chars[0].d == ln.chars[0].d and last.y < o.y < ln.y and o.x0 < max(ln.x1, last.x1) and o.x1 > min(ln.x0, last.x0)
                   for o in lines):
                continue
            tol = 0.6 * s
            left = abs(ln.x0 - b.lines[0].x0) < tol
            cx = lambda l: (l.x0 + l.x1) / 2
            center = abs(cx(ln) - cx(b.lines[0])) < tol
            right = abs(ln.x1 - b.lines[0].x1) < tol
            want = b.align if len(b.lines) > 1 else None
            align = None
            if left and want in (None, "l"):
                align = "l"
            elif center and want in (None, "c"):
                align = "c"
            elif right and want in (None, "r"):
                align = "r"
            if align and (best is None or dy < best[1]):
                best = (b, dy, align)
        if best:
            best[0].lines.append(ln)
            best[0].align = best[2]
        else:
            blocks.append(Block([ln]))
    return blocks


def add_text_block(slide, blk: Block, resolve_font, S, ox, oy):
    lines = blk.lines
    # PowerPoint 固定行高時，基線位於「行框底部往上一個字型下伸部」(約 0.2 倍字級)。
    # 每一行各自設定行高，讓每條基線都落在 PDF 原本的位置。
    Ls = [1.2 * lines[0].size]
    for i in range(1, len(lines)):
        Ls.append(lines[i].y - lines[i - 1].y + DESCENT * (lines[i].size - lines[i - 1].size))
    top = lines[0].y - Ls[0] + DESCENT * lines[0].size
    width = max(l.x1 - l.x0 for l in lines)
    pad = 0.06 * width + 0.5 * lines[0].size
    if blk.align == "l":
        left = min(l.x0 for l in lines)
    elif blk.align == "c":
        left = sum((l.x0 + l.x1) / 2 for l in lines) / len(lines) - width / 2 - pad / 2
    else:
        left = max(l.x1 for l in lines) - width - pad
    height = sum(Ls) + DESCENT * lines[-1].size
    w_box = width + pad
    dx, dy = lines[0].chars[0].d
    # 文字座標系的中心點 → 頁面座標
    ca, cp = left + w_box / 2, top + height / 2
    cx, cy = ca * dx - cp * dy, ca * dy + cp * dx
    tb = slide.shapes.add_textbox(Emu(int(ox + (cx - w_box / 2) * S)), Emu(int(oy + (cy - height / 2) * S)),
                                  Emu(int(w_box * S)), Emu(int(height * S)))
    if (dx, dy) != (1.0, 0.0):
        tb.rotation = math.degrees(math.atan2(dy, dx)) % 360
    name_shape(tb, "文字 " + lines[0].text()[:20])
    tf = tb.text_frame
    tf.word_wrap = False
    tf.auto_size = MSO_AUTO_SIZE.NONE
    tf.margin_left = tf.margin_right = tf.margin_top = tf.margin_bottom = 0
    tf.vertical_anchor = MSO_ANCHOR.TOP
    for i, ln in enumerate(lines):
        p = tf.paragraphs[0] if i == 0 else tf.add_paragraph()
        p.alignment = {"l": PP_ALIGN.LEFT, "c": PP_ALIGN.CENTER, "r": PP_ALIGN.RIGHT}[blk.align]
        p.line_spacing = Pt(Ls[i] * S / EMU_PER_PT)
        # 合併同樣式的字成一個 run
        runs: list[list[Ch]] = []
        for ch in ln.chars:
            if runs and (runs[-1][0].font, round(runs[-1][0].size, 1), runs[-1][0].color, runs[-1][0].bold,
                         runs[-1][0].italic) == (ch.font, round(ch.size, 1), ch.color, ch.bold, ch.italic):
                runs[-1].append(ch)
            else:
                runs.append([ch])
        for rch in runs:
            text = "".join(c.c for c in rch)
            f0 = rch[0]
            r = p.add_run()
            r.text = text
            fnt = r.font
            fnt.size = Pt(round(f0.size * S / EMU_PER_PT * 2) / 2)
            fnt.bold = f0.bold
            fnt.italic = f0.italic
            if f0.color is not None:
                fnt.color.rgb = f0.color
                set_alpha(r._r.get_or_add_rPr(), f0.opacity)
            face = resolve_font(f0.font, text)
            fnt.name = face
            rPr = r._r.get_or_add_rPr()
            latin = rPr.find(qn("a:latin"))
            for tag in ("a:ea", "a:cs"):
                old = rPr.find(qn(tag))
                if old is not None:
                    rPr.remove(old)
            ea = rPr.makeelement(qn("a:ea"), {"typeface": face})
            cs = rPr.makeelement(qn("a:cs"), {"typeface": face})
            latin.addnext(ea)
            ea.addnext(cs)


# ---------------------------------------------------------------- 主流程
def convert_page(doc, page, slide, fonts: FontResolver, S, ox, oy, opts, warnings):
    items: list[tuple[int, int, object]] = []  # (seqno, 次序, callable)

    # ---- 文字
    lines = extract_lines(page)
    for blk in group_blocks(lines):
        seq = min(l.seq for l in blk.lines)
        items.append((seq, 2,
                      lambda blk=blk: add_text_block(slide, blk, fonts.resolve, S, ox, oy)))

    items.sort(key=lambda t: (t[0], t[1]))
    for _, _, fn in items:
        try:
            fn()
        except Exception as e:  # 單一物件失敗不影響整頁
            warnings.append(f"第 {page.number + 1} 頁有物件無法轉換：{e}")


def parse_pages(spec: str | None, n: int) -> list[int]:
    if not spec:
        return list(range(n))
    out = []
    for part in spec.split(","):
        part = part.strip()
        if "-" in part:
            a, b = part.split("-", 1)
            out.extend(range(int(a) - 1, min(int(b or n), n)))
        elif part:
            out.append(int(part) - 1)
    return [p for p in out if 0 <= p < n]


def main(argv=None):
    ap = argparse.ArgumentParser(description="把 PDF 轉成可編輯的 PowerPoint (.pptx)")
    ap.add_argument("pdf", help="輸入的 PDF 檔")
    ap.add_argument("-o", "--output", help="輸出 .pptx（預設：同資料夾、檔名加 _可編輯）")
    ap.add_argument("--pages", help="要轉的頁數，例如 1-3,5（預設全部）")
    ap.add_argument("--font", help="所有文字強制使用這個字型")
    ap.add_argument("--map", action="append", default=[], metavar="原字型=新字型",
                    help="指定字型替換，可重複，例如 --map \"Noto Sans TC=微軟正黑體\"")
    ap.add_argument("--cjk-fallback", default="Microsoft JhengHei",
                    help="中日韓文字的備用字型（原字型沒安裝時使用，預設 Microsoft JhengHei）")
    ap.add_argument("--latin-fallback", default="Arial", help="英文字的備用字型（預設 Arial）")
    a = ap.parse_args(argv)

    if not os.path.isfile(a.pdf):
        sys.exit(f"找不到檔案：{a.pdf}")
    doc = fitz.open(a.pdf)
    if doc.needs_pass:
        sys.exit("這個 PDF 有密碼保護，請先解密。")
    pages = parse_pages(a.pages, doc.page_count)
    if not pages:
        sys.exit("沒有要轉換的頁面。")
    out = a.output or os.path.splitext(a.pdf)[0] + "_可編輯.pptx"

    mapping = {}
    for m in a.map:
        if "=" in m:
            k, v = m.split("=", 1)
            mapping[k.strip()] = v.strip()
    fonts = FontResolver(a.font, a.cjk_fallback, a.latin_fallback, mapping)

    first = doc[pages[0]].rect
    S = EMU_PER_PT
    if max(first.width, first.height) * S > MAX_SLIDE_EMU:
        S = MAX_SLIDE_EMU / max(first.width, first.height)
    prs = Presentation()
    prs.slide_width = Emu(int(first.width * S))
    prs.slide_height = Emu(int(first.height * S))
    blank = prs.slide_layouts[6]
    warnings: list[str] = []

    for pno in pages:
        page = doc[pno]
        r = page.rect
        s = min(S, prs.slide_width / (r.width), prs.slide_height / (r.height))
        ox = (prs.slide_width - r.width * s) / 2
        oy = (prs.slide_height - r.height * s) / 2
        slide = prs.slides.add_slide(blank)
        convert_page(doc, page, slide, fonts, s, ox, oy, a, warnings)
        print(f"  第 {pno + 1} 頁 完成")

    prs.save(out)
    print(f"已輸出：{out}")
    if fonts.report:
        print("字型替換（原字型電腦上沒有，或你指定了替換）：")
        for k, v in fonts.report.items():
            print(f"  {k} → {v}")
    for w in dict.fromkeys(warnings):
        print("注意：" + w)


if __name__ == "__main__":
    main()
