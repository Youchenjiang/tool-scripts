"""
# @tool-id: pdf-to-pptx
# @use-py: cli_utils

PDF to PPTX (PDF 轉可編輯 PowerPoint)

每一頁 PDF 變成一張投影片：
  * 文字 → 可編輯文字框（保留字級、顏色、粗體，同一段的多行合併成一個框）
  * 向量圖形 → PowerPoint 原生形狀（自動辨識矩形 / 圓形 / 圓角矩形，其餘轉成自由形狀）
  * 圖片 → 獨立圖片（PDF 裡的裁切路徑會轉成透明遮罩，例如圓形大頭照）
  * 整頁是圖片（平面化 / 掃描檔）→ OCR 成文字框，背景拆成色塊形狀與照片／圖示圖片

用法：
  python pdf_to_pptx.py 海報.pdf
  python pdf_to_pptx.py 海報.pdf -o 輸出.pptx --pages 1-3
  python pdf_to_pptx.py 海報.pdf --font "Microsoft JhengHei"      # 全部改用指定字型
  python pdf_to_pptx.py 海報.pdf --mode text                       # 背景轉成一張圖，只有文字可編輯
  python pdf_to_pptx.py 掃描檔.pdf --mode ocr                      # 強制 OCR（整頁是圖片時會自動使用）
"""
from __future__ import annotations

import argparse
import io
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
require_package("PIL", "pillow")
require_package("shapely")

from PIL import Image, ImageDraw  # noqa: E402
from pptx import Presentation  # noqa: E402
from pptx.dml.color import RGBColor  # noqa: E402
from pptx.enum.shapes import MSO_CONNECTOR, MSO_SHAPE  # noqa: E402
from pptx.enum.text import MSO_ANCHOR, MSO_AUTO_SIZE, PP_ALIGN  # noqa: E402
from pptx.oxml.ns import qn  # noqa: E402
from pptx.util import Emu, Pt  # noqa: E402
from shapely import affinity  # noqa: E402
from shapely.geometry import MultiPolygon, Polygon, box  # noqa: E402
from shapely.ops import unary_union  # noqa: E402
import numpy as np  # noqa: E402  (shapely 的相依套件，一定會有)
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


# 字重／樣式字尾：PostScript 名稱常把它直接黏在字型名後面（MicrosoftJhengHeiBold）
_STYLE_WORDS = ("extrabold", "ultrabold", "semibold", "demibold", "extralight", "ultralight", "bold", "black",
                "heavy", "light", "medium", "regular", "normal", "thin", "italic", "oblique")
# 常見 Windows 字型的 PostScript 名稱 → 字型家族名稱
_PS_FAMILY = {"microsoftjhenghei": "Microsoft JhengHei", "microsoftjhengheiui": "Microsoft JhengHei UI",
              "microsoftyahei": "Microsoft YaHei", "pmingliu": "PMingLiU", "mingliu": "MingLiU",
              "dfkaisb": "DFKai-SB", "simsun": "SimSun", "simhei": "SimHei", "kaiti": "KaiTi",
              "msgothic": "MS Gothic", "msmincho": "MS Mincho", "malgungothic": "Malgun Gothic",
              "yugothic": "Yu Gothic", "meiryo": "Meiryo"}


def _norm_font(name: str) -> str:
    return re.sub(r"[^0-9a-z]", "", name.lower())


def _strip_style(norm: str) -> str:
    """去掉結尾的字重字樣（可能好幾個，例如 bolditalic；字數太短的不去，避免把整個名稱吃掉），留下字型家族的部分"""
    changed = True
    while changed:
        changed = False
        for w in _STYLE_WORDS:
            if norm.endswith(w) and len(norm) > len(w) + 2:
                norm = norm[: -len(w)]
                changed = True
    return norm


def _is_style(text: str) -> bool:
    """'BoldItalic'、'SemiBold' 這類純粹描述字重／樣式的字串"""
    n = _norm_font(text)
    while n:
        for w in _STYLE_WORDS:
            if n.startswith(w):
                n = n[len(w):]
                break
        else:
            return False
    return True


def family_from_psname(ps: str) -> tuple[str, bool, bool]:
    """'AAAAAA+NotoSansTC-Bold' -> ('Noto Sans TC', bold, italic)"""
    name = ps.split("+", 1)[-1]
    base, _, style = name.partition("-")
    if style and not _is_style(re.sub(r"(PSMT|MT|PS)$", "", style)):
        base, style = name, ""  # 連字號是名稱的一部分，例如 DFKai-SB
    base, _, style2 = base.partition(",")  # 'Arial,Bold'
    style = style or style2
    base = re.sub(r"(PSMT|MT|PS)$", "", base)  # 'ArialMT'、'TimesNewRomanPS'
    if not style:  # 字重直接黏在名稱後面：'MicrosoftJhengHeiBold'
        core = _strip_style(_norm_font(base))
        if core != _norm_font(base):
            style = base[len(base) - (len(_norm_font(base)) - len(core)):]
            base = base[:len(base) - len(style)]
    low = (style or "").lower()
    bold = any(k in low for k in ("bold", "black", "heavy"))
    italic = any(k in low for k in ("italic", "oblique"))
    if _norm_font(base) in _PS_FAMILY:
        return _PS_FAMILY[_norm_font(base)], bold, italic
    m = re.match(r"^(.*?CJK)(sc|tc|jp|kr|hk)$", base, re.I)
    if m:
        base = m.group(1) + " " + m.group(2).upper()
    fam = re.sub(r"(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", " ", base).strip()
    return fam or name, bold, italic


def installed_font_families() -> dict[str, str] | None:
    """Windows：從登錄檔讀已安裝字型，回傳 {正規化的家族名稱: 家族名稱}。其他系統回傳 None（不檢查）。"""
    if os.name != "nt":
        return None
    try:
        import winreg
    except ImportError:
        return None
    names: dict[str, str] = {}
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
                        part = part.strip()
                        # 「Microsoft JhengHei Bold」→ 家族「Microsoft JhengHei」
                        words = part.split()
                        while len(words) > 1 and _norm_font(words[-1]) in _STYLE_WORDS:
                            words.pop()
                        fam = " ".join(words)
                        names.setdefault(_strip_style(_norm_font(fam)), fam)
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

        self.cjk_fams: set[str] = set()  # 在文件裡寫過中日韓文字的字型

    def note_cjk(self, fam: str, text: str):
        if any(is_cjk(c) for c in text):
            self.cjk_fams.add(fam)

    def installed_name(self, fam: str) -> str | None:
        """電腦上有這個字型就回傳它在系統裡的名稱（名稱寫法不同也認得，例如 Microsoft Jheng Hei）"""
        if self.installed is None:
            return fam
        return self.installed.get(_strip_style(_norm_font(fam)))

    def resolve(self, fam: str, text: str) -> str:
        if self.force:
            out = self.force
        elif fam.lower() in self.mapping:
            out = self.mapping[fam.lower()]
        elif self.installed_name(fam):
            out = self.installed_name(fam)
        else:
            # 同一個字型的字全部換成同一個備用字型：中文字型裡的數字、英文也用中文備用字型，不會混進 Arial
            cjk = fam in self.cjk_fams or any(is_cjk(c) for c in text)
            out = self.cjk_fallback if cjk else self.latin_fallback
        if out != fam:
            self.report.setdefault(fam, out)
        return out


# ---------------------------------------------------------------- 幾何
def _bezier(p0, p1, p2, p3, n=12):
    pts = []
    for i in range(1, n + 1):
        t = i / n
        mt = 1 - t
        pts.append((mt**3 * p0.x + 3 * mt * mt * t * p1.x + 3 * mt * t * t * p2.x + t**3 * p3.x,
                    mt**3 * p0.y + 3 * mt * mt * t * p1.y + 3 * mt * t * t * p2.y + t**3 * p3.y))
    return pts


def path_to_contours(items) -> list[list[tuple[float, float]]]:
    contours: list[list[tuple[float, float]]] = []
    cur: list[tuple[float, float]] = []

    def start(p):
        nonlocal cur
        if not cur or math.dist(cur[-1], (p.x, p.y)) > 0.01:
            if len(cur) > 1:
                contours.append(cur)
            cur = [(p.x, p.y)]

    for it in items:
        op = it[0]
        if op == "l":
            start(it[1])
            cur.append((it[2].x, it[2].y))
        elif op == "c":
            start(it[1])
            cur.extend(_bezier(it[1], it[2], it[3], it[4]))
        elif op == "re":
            if len(cur) > 1:
                contours.append(cur)
            r = it[1]
            contours.append([(r.x0, r.y0), (r.x1, r.y0), (r.x1, r.y1), (r.x0, r.y1)])
            cur = []
        elif op == "qu":
            if len(cur) > 1:
                contours.append(cur)
            q = it[1]
            contours.append([(q.ul.x, q.ul.y), (q.ur.x, q.ur.y), (q.lr.x, q.lr.y), (q.ll.x, q.ll.y)])
            cur = []
    if len(cur) > 1:
        contours.append(cur)
    return contours


def _signed_area(pts):
    return 0.5 * sum(pts[i][0] * pts[i - 1][1] - pts[i - 1][0] * pts[i][1] for i in range(len(pts)))


def contours_to_geom(contours, even_odd: bool):
    polys = []
    for c in contours:
        if len(c) < 3:
            continue
        p = Polygon(c)
        if not p.is_valid:
            p = p.buffer(0)
        if p.is_empty or p.area < 1e-6:
            continue
        polys.append((p, _signed_area(c)))
    if not polys:
        return None
    if even_odd:
        g = polys[0][0]
        for p, _ in polys[1:]:
            g = g.symmetric_difference(p)
        return g
    # nonzero：方向與最大輪廓相反的視為挖洞
    polys.sort(key=lambda t: -abs(t[1]))
    sign = 1 if polys[0][1] >= 0 else -1
    g = polys[0][0]
    for p, a in polys[1:]:
        g = g.union(p) if (a >= 0) == (sign > 0) else g.difference(p)
    return g


def recognize(g, loose=False):
    """回傳 ('rect'|'oval'|'round', bbox, radius) 或 None（用自由形狀）。loose：從點陣圖描出來的形狀，容許誤差大一點"""
    if not isinstance(g, Polygon) or g.interiors:
        return None
    x0, y0, x1, y1 = g.bounds
    w, h = x1 - x0, y1 - y0
    if w < 0.5 or h < 0.5:
        return None
    ratio = g.area / (w * h)
    tol = 0.006 * max(w, h) + 0.3
    if loose:
        tol = 0.012 * max(w, h) + 1.0
    if ratio > (0.985 if loose else 0.995):
        return ("rect", (x0, y0, x1, y1), 0)
    if abs(ratio - math.pi / 4) < (0.025 if loose else 0.012):
        ell = affinity.scale(box(-1, -1, 1, 1).centroid.buffer(1, 64), w / 2, h / 2)
        ell = affinity.translate(ell, (x0 + x1) / 2, (y0 + y1) / 2)
        if g.hausdorff_distance(ell) < tol:
            return ("oval", (x0, y0, x1, y1), 0)
    if ratio > math.pi / 4:
        r = math.sqrt(max(w * h - g.area, 0) / (4 - math.pi))
        if 0 < r <= min(w, h) / 2 * (1.1 if loose else 1.0) + 0.5:
            r = min(r, min(w, h) / 2)
            rr = box(x0 + r, y0 + r, x1 - r, y1 - r).buffer(r, 32) if r < min(w, h) / 2 else \
                box(x0 + r, y0 + r, max(x1 - r, x0 + r + 1e-3), max(y1 - r, y0 + r + 1e-3)).buffer(r, 32)
            if g.hausdorff_distance(rr) < tol:
                return ("round", (x0, y0, x1, y1), r)
    return None


def _round_rect(x0, y0, x1, y1, r):
    w, h = x1 - x0, y1 - y0
    r = max(0.0, min(r, min(w, h) / 2 - 1e-3))
    if r < 1e-3:
        return box(x0, y0, x1, y1)
    return box(x0 + r, y0 + r, x1 - r, y1 - r).buffer(r, 32)


def _ellipse(x0, y0, x1, y1):
    e = affinity.scale(box(-1, -1, 1, 1).centroid.buffer(1, 64), (x1 - x0) / 2, (y1 - y0) / 2)
    return affinity.translate(e, (x0 + x1) / 2, (y0 + y1) / 2)


def _is_rect(g):
    if g is None or not isinstance(g, Polygon) or g.interiors:
        return False
    x0, y0, x1, y1 = g.bounds
    return (x1 - x0) * (y1 - y0) > 0 and g.area / ((x1 - x0) * (y1 - y0)) > 0.999


def recognize_clipped(g, g_ext, page_rect):
    """形狀被頁面邊緣切掉時（例如 Canva 把超出邊緣的膠囊裁掉），
    用延伸到頁外的外框重新猜原本的形狀，只比對頁面內看得到的部分。"""
    pb = box(*page_rect)
    vis = g.intersection(pb)
    if vis.is_empty or not isinstance(vis, Polygon):
        return None
    vx0, vy0, vx1, vy1 = vis.bounds
    px0, py0, px1, py1 = page_rect
    if min(abs(vx0 - px0), abs(vy0 - py0), abs(vx1 - px1), abs(vy1 - py1)) > 1.0:
        return None  # 沒碰到頁面邊緣
    x0, y0, x1, y1 = g_ext.bounds
    w, h = x1 - x0, y1 - y0
    tol = 0.006 * max(vis.bounds[2] - vis.bounds[0], vis.bounds[3] - vis.bounds[1]) + 0.3
    d = lambda cand: cand.intersection(pb).hausdorff_distance(vis)
    if d(box(x0, y0, x1, y1)) < tol:
        return ("rect", (x0, y0, x1, y1), 0)
    if d(_ellipse(x0, y0, x1, y1)) < tol:
        return ("oval", (x0, y0, x1, y1), 0)
    lo, hi = 0.0, min(w, h) / 2
    for _ in range(30):  # 三分搜尋圓角半徑
        a, b = lo + (hi - lo) / 3, hi - (hi - lo) / 3
        if d(_round_rect(x0, y0, x1, y1, a)) < d(_round_rect(x0, y0, x1, y1, b)):
            hi = b
        else:
            lo = a
    r = (lo + hi) / 2
    if r > 0.5 and d(_round_rect(x0, y0, x1, y1, r)) < tol:
        return ("round", (x0, y0, x1, y1), r)
    return None


def page_neutral(clip_geom, page_rect):
    """讓「只在頁面邊緣」的裁切失效，形狀可以超出投影片（保持原生圓形等）。"""
    big = box(-1e5, -1e5, 1e5, 1e5)
    outside = big.difference(box(*page_rect))
    return clip_geom.union(outside)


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


def strip_style(shape):
    """移除佈景主題樣式（避免 PowerPoint 自動加陰影、外框）"""
    el = shape._element
    st = el.find(qn("p:style"))
    if st is not None:
        el.remove(st)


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


# ---------------------------------------------------------------- 形狀
def add_geom_shape(slide, g, fill, fill_op, line, line_w, line_op, S, ox, oy, name, page_rect=None, g_ext=None,
                   loose=False):
    kind = None
    if g is not None:
        kind = recognize(g, loose)
        if not kind and page_rect and g_ext is not None:
            kind = recognize_clipped(g, g_ext, page_rect)
    X = lambda v: Emu(int(ox + v * S))
    Y = lambda v: Emu(int(oy + v * S))
    D = lambda v: Emu(max(int(v * S), 1))
    if kind:
        k, (x0, y0, x1, y1), r = kind
        mso = {"rect": MSO_SHAPE.RECTANGLE, "oval": MSO_SHAPE.OVAL, "round": MSO_SHAPE.ROUNDED_RECTANGLE}[k]
        shp = slide.shapes.add_shape(mso, X(x0), Y(y0), D(x1 - x0), D(y1 - y0))
        if k == "round":
            shp.adjustments[0] = min(0.5, r / min(x1 - x0, y1 - y0))
        name_shape(shp, {"rect": "矩形", "oval": "橢圓", "round": "圓角矩形"}[k] + " " + name)
    else:
        polys = [g] if isinstance(g, Polygon) else [p for p in getattr(g, "geoms", []) if isinstance(p, Polygon)]
        rings = []
        for p in polys:
            p = p.simplify(0.3 if loose else 0.05)
            rings.append(list(p.exterior.coords)[:-1])
            rings.extend(list(i.coords)[:-1] for i in p.interiors)
        rings = [r for r in rings if len(r) >= 3]
        if not rings:
            return None
        Q = 100.0  # 自由形狀座標精度 0.01pt
        rings = [[(x * Q, y * Q) for x, y in rg] for rg in rings]
        fb = slide.shapes.build_freeform(rings[0][0][0], rings[0][0][1], scale=S / Q)
        fb.add_line_segments(rings[0][1:], close=True)
        for rg in rings[1:]:
            fb.move_to(rg[0][0], rg[0][1])
            fb.add_line_segments(rg[1:], close=True)
        shp = fb.convert_to_shape(Emu(int(ox)), Emu(int(oy)))
        name_shape(shp, "形狀 " + name)
    strip_style(shp)
    if fill is not None:
        shp.fill.solid()
        shp.fill.fore_color.rgb = fill
        set_alpha(shp.fill._xPr.find(qn("a:solidFill")), fill_op)
    else:
        shp.fill.background()
    if line is not None and line_w:
        shp.line.color.rgb = line
        shp.line.width = Emu(int(line_w * S))
        ln = shp.line._get_or_add_ln()
        set_alpha(ln, line_op)
    else:
        shp.line.fill.background()
    return shp


def add_stroke_path(slide, contours, closed, color, width, op, S, ox, oy, name):
    X = lambda v: Emu(int(ox + v * S))
    Y = lambda v: Emu(int(oy + v * S))
    shapes = []
    for c in contours:
        if len(c) == 2 or (len(c) > 2 and not closed and _is_straight(c)):
            (xa, ya), (xb, yb) = c[0], c[-1]
            shp = slide.shapes.add_connector(MSO_CONNECTOR.STRAIGHT, X(xa), Y(ya), X(xb), Y(yb))
            name_shape(shp, "線條 " + name)
        else:
            Q = 100.0
            cc = [(x * Q, y * Q) for x, y in c]
            fb = slide.shapes.build_freeform(cc[0][0], cc[0][1], scale=S / Q)
            fb.add_line_segments(cc[1:], close=closed)
            shp = fb.convert_to_shape(Emu(int(ox)), Emu(int(oy)))
            shp.fill.background()
            name_shape(shp, "路徑 " + name)
        strip_style(shp)
        shp.line.color.rgb = color
        shp.line.width = Emu(max(int(width * S), 3175))
        set_alpha(shp.line._get_or_add_ln(), op)
        shapes.append(shp)
    return shapes


def _is_straight(c):
    (xa, ya), (xb, yb) = c[0], c[-1]
    L = math.dist((xa, ya), (xb, yb))
    if L < 1e-6:
        return False
    return all(abs((xb - xa) * (ya - y) - (xa - x) * (yb - ya)) / L < 0.3 for x, y in c)


# ---------------------------------------------------------------- 圖片
def image_bytes_with_clip(doc, xref, bbox, clip_geom):
    """取出圖片像素，套 SMask 與裁切路徑，回傳 (bytes, 是否 png)"""
    pix = fitz.Pixmap(doc, xref)
    try:
        info = doc.extract_image(xref)
        smask = info.get("smask", 0)
    except Exception:
        info, smask = {}, 0
    if smask:
        try:
            mask = fitz.Pixmap(doc, smask)
            if pix.alpha:
                pix = fitz.Pixmap(pix, 0)
            pix = fitz.Pixmap(pix, mask)
        except Exception:
            pass
    if pix.colorspace and pix.colorspace.n not in (1, 3):
        pix = fitz.Pixmap(fitz.csRGB, pix)
    if clip_geom is None and not pix.alpha and info.get("ext") in ("jpeg", "jpg", "png"):
        return info["image"], info["ext"] == "png"
    im = Image.open(io.BytesIO(pix.tobytes("png"))).convert("RGBA")
    if clip_geom is not None:
        W, H = im.size
        sx = W / (bbox[2] - bbox[0])
        sy = H / (bbox[3] - bbox[1])
        ss = 4 if max(W, H) < 1500 else 2
        m = Image.new("L", (W * ss, H * ss), 0)
        dr = ImageDraw.Draw(m)
        polys = [clip_geom] if isinstance(clip_geom, Polygon) else list(getattr(clip_geom, "geoms", []))
        for p in polys:
            if not isinstance(p, Polygon):
                continue
            tr = lambda pts: [((x - bbox[0]) * sx * ss, (y - bbox[1]) * sy * ss) for x, y in pts]
            dr.polygon(tr(p.exterior.coords), fill=255)
            for hole in p.interiors:
                dr.polygon(tr(hole.coords), fill=0)
        m = m.resize((W, H), Image.LANCZOS)
        a = im.getchannel("A")
        from PIL import ImageChops
        im.putalpha(ImageChops.multiply(a, m))
    buf = io.BytesIO()
    im.save(buf, "PNG", optimize=True)
    return buf.getvalue(), True


# ---------------------------------------------------------------- OCR（整頁是圖片的 PDF）
_OCR_ENGINE = None


def get_ocr_engine():
    global _OCR_ENGINE
    if _OCR_ENGINE is None:
        try:
            from rapidocr import RapidOCR
        except ImportError:
            return None
        _OCR_ENGINE = RapidOCR(params={
            "Global.max_side_len": 10000,   # 不要先把大圖縮小，小字才認得到
            "Global.log_level": "error",
            "Det.limit_side_len": 2400,
            "Det.limit_type": "max",
            "Det.use_dilation": False,      # 避免上下相鄰的兩行被併成一行
            "Det.unclip_ratio": 1.5,
        })
    return _OCR_ENGINE


def page_is_scanned(page) -> bool:
    """沒有任何文字，而且圖片蓋住大部分頁面 → 視為掃描檔／平面化的 PDF"""
    if page.get_text("text").strip():
        return False
    area = page.rect.width * page.rect.height
    covered = 0.0
    for info in page.get_image_info():
        r = fitz.Rect(info["bbox"]) & page.rect
        covered += r.width * r.height
    return covered > 0.8 * area


_ASC = set("bdfhklt0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ([{|/\\!?$%&#@")
_DESC = set("gjpqy")


def _token_metrics(tok: str, ink_top, ink_bot):
    """由字的墨跡高度推回字級與基線（單位：像素）"""
    h = max(ink_bot - ink_top, 1)
    if any(is_cjk(c) for c in tok):
        size = h / 0.90
        return size, ink_bot - 0.08 * size
    letters = [c for c in tok if c.isalnum()]
    if not letters:
        return None, None
    k = 0.72 if any(c in _ASC for c in letters) else 0.53
    d = 0.21 if any(c in _DESC for c in letters) else 0.0
    size = h / (k + d)
    return size, ink_bot - d * size


def _em_width(txt: str) -> float:
    """粗估文字寬度（以字級為單位）：中日韓全形 1、英數約 0.55"""
    w = 0.0
    for c in txt:
        if is_cjk(c) or unicodedata.east_asian_width(c) in "FW":
            w += 1.0
        elif c == " ":
            w += 0.28
        elif c in "il.,:;'|!":
            w += 0.28
        elif c.isupper() or c in "mwMW@%":
            w += 0.72
        else:
            w += 0.56
    return w


def _find_punct(img, bg, T, x0, x1, base, size):
    """在兩段 OCR 文字中間（或行尾）找漏掉的小標點，回傳 (字, x0, x1, 遮罩區) 或 None"""
    import numpy as np
    H, W = img.shape[:2]
    x0, x1 = int(max(x0, 0)), int(min(x1, W))
    y0, y1 = int(max(base - size, 0)), int(min(base + 0.15 * size, H))
    if x1 - x0 < 2 or y1 - y0 < 2:
        return None
    reg = img[y0:y1, x0:x1].astype(np.int32)
    import cv2
    ink = (np.sqrt(((reg - bg) ** 2).sum(axis=2)) > T).astype(np.uint8)
    # 找不碰到左右邊界的墨跡塊（碰到邊界的是旁邊字的筆畫）
    n, lab, stats, _ = cv2.connectedComponentsWithStats(ink, connectivity=8)
    best = None
    for i in range(1, n):
        x, y, w, h, area = stats[i]
        if x == 0 or x + w >= ink.shape[1] or area < 4:
            continue
        if best is None or area > stats[best][4]:
            best = i
    if best is None:
        return None
    ink = lab == best
    rows = np.where(ink.any(axis=1))[0]
    cols = np.where(ink.any(axis=0))[0]
    bh, bw = rows[-1] - rows[0] + 1, cols[-1] - cols[0] + 1
    cy = y0 + (rows[0] + rows[-1]) / 2
    if bh > 0.45 * size or bw > 0.6 * size or cy < base - 0.5 * size:
        return None  # 不是小標點（可能是圖案或別的字）
    blob = ink[rows[0]:rows[-1] + 1, cols[0]:cols[-1] + 1]
    ch_, cw_ = max(1, bh // 3), max(1, bw // 3)
    center = blob[ch_:bh - ch_, cw_:bw - cw_]
    # 「。」是中間空心的圓；「、」是一撇，中間有墨
    ch = "。" if (center.size and center.mean() < 0.1 and 0.7 < bw / max(bh, 1) < 1.4) else "、"
    return ch, x0 + cols[0], x0 + cols[-1] + 1, (x0 + cols[0], y0 + rows[0], x0 + cols[-1] + 1, y0 + rows[-1] + 1)


# ---------------------------------------------------------------- 幾何擬合（拆圖層的色塊外框）
# 描出來的外框會跟著像素鋸齒、被花紋咬出缺口；這裡把外框切成直線與圓弧分別擬合，
# 再用交點把它們接回去，得到平滑、轉角乾淨的外框。

def _geo_fit_line(P):
    """最小平方直線（主成分方向），回傳 ((中心點, 方向), 每點距離)"""
    c = P.mean(0)
    u, s, vt = np.linalg.svd(P - c, full_matrices=False)
    d = vt[0]
    n = np.array([-d[1], d[0]])
    dev = np.abs((P - c) @ n)
    return (c, d), dev

def _geo_fit_circle(P):
    x, y = P[:, 0], P[:, 1]
    A = np.c_[2 * x, 2 * y, np.ones(len(P))]
    b = x * x + y * y
    try:
        sol, *_ = np.linalg.lstsq(A, b, rcond=None)
    except np.linalg.LinAlgError:
        return None, np.full(len(P), np.inf)
    cx, cy = sol[0], sol[1]
    r2 = sol[2] + cx * cx + cy * cy
    if r2 <= 0:
        return None, np.full(len(P), np.inf)
    r = math.sqrt(r2)
    dev = np.abs(np.hypot(x - cx, y - cy) - r)
    return (np.array([cx, cy]), r), dev

def _geo_ok(dev, tol):
    """九成的點在誤差內、而且沒有離太遠的點：容許描邊上少量的缺口"""
    return np.percentile(dev, 90) <= tol and dev.max() <= 4 * tol

def _geo_segments(C, tol=1.5, size_hint=None):
    """把封閉輪廓切成一段段直線／圓弧。整圈是圓時回傳 [("circle", (圓心, 半徑))]，
    否則回傳 (圖元清單, 重新取樣後的點)；圖元是 [種類, 參數, 起點索引, 終點索引]。"""
    C = np.asarray(C, float)
    # 以約 1 像素的間距重新取樣
    seg = np.diff(np.vstack([C, C[:1]]), axis=0)
    L = np.hypot(seg[:, 0], seg[:, 1])
    total = L.sum()
    if total < 20:
        return None
    n = int(total)
    t = np.linspace(0, total, n, endpoint=False)
    cum = np.concatenate([[0], np.cumsum(L)])
    idx = np.searchsorted(cum, t, side='right') - 1
    f = (t - cum[idx]) / np.maximum(L[idx], 1e-9)
    P = C[idx] + seg[idx] * f[:, None]
    N = len(P)
    # 整圈就是一個圓？
    circ, dev = _geo_fit_circle(P)
    if circ is not None and _geo_ok(dev, tol) and circ[1] < total:
        return [("circle", circ)]
    # 從最尖的轉角開始切，避免第一段跨過轉角
    k = max(3, N // 100)
    a = P[(np.arange(N) - k) % N]; b = P[(np.arange(N) + k) % N]
    v1 = P - a; v2 = b - P
    ang = np.abs(np.arctan2(v1[:, 0] * v2[:, 1] - v1[:, 1] * v2[:, 0], (v1 * v2).sum(1)))
    s0 = int(np.argmax(ang))
    P = np.roll(P, -s0, axis=0)
    prims = []
    i = 0
    while i < N - 1:
        j = min(i + 4, N)
        best = None
        step = 4
        while j <= N:
            Q = P[i:j]
            ln, dl = _geo_fit_line(Q)
            if _geo_ok(dl, tol):
                best = ("line", ln, i, j)
            else:
                ci, dc = _geo_fit_circle(Q)
                if ci is not None and _geo_ok(dc, tol) and ci[1] < 20 * total:
                    best = ("arc", ci, i, j)
                else:
                    break
            if j == N:
                break
            j = min(j + step, N)
        if best is None:
            best = ("line", _geo_fit_line(P[i:min(i + 4, N)])[0], i, min(i + 4, N))
        # 終點往回退到最後一個貼合的點（跨過轉角後的點會偏離）
        kind, prm, s, e = best
        Q = P[s:e]
        dev = _geo_fit_line(Q)[1] if kind == "line" else np.abs(np.hypot(*(Q - prm[0]).T) - prm[1])
        good = np.where(dev <= tol)[0]
        if len(good) and good[-1] + s + 1 > s + 2:
            e = s + good[-1] + 1
        prims.append([kind, prm, s, e])
        i = e - 1 if e - 1 > i else e
    return prims, P

def _geo_line_line(l1, l2):
    (c1, d1), (c2, d2) = l1, l2
    A = np.array([d1, -d2]).T
    if abs(np.linalg.det(A)) < 1e-9:
        return None
    t = np.linalg.solve(A, c2 - c1)
    return c1 + d1 * t[0]

def _geo_line_circle(l, c, near):
    (p, d), (o, r) = l, c
    f = p - o
    b = 2 * (f @ d); cc = f @ f - r * r
    disc = b * b - 4 * cc
    if disc < 0:
        t = -b / 2  # foot point
        return p + d * t
    s = math.sqrt(disc)
    pts = [p + d * ((-b - s) / 2), p + d * ((-b + s) / 2)]
    return min(pts, key=lambda q: np.hypot(*(q - near)))

def _geo_circle_circle(c1, c2, near):
    (o1, r1), (o2, r2) = c1, c2
    dvec = o2 - o1; dd = np.hypot(*dvec)
    if dd < 1e-9 or dd > r1 + r2 or dd < abs(r1 - r2):
        return None
    a = (r1 * r1 - r2 * r2 + dd * dd) / (2 * dd)
    h = math.sqrt(max(r1 * r1 - a * a, 0))
    m = o1 + a * dvec / dd
    perp = np.array([-dvec[1], dvec[0]]) / dd
    pts = [m + h * perp, m - h * perp]
    return min(pts, key=lambda q: np.hypot(*(q - near)))

def _geo_refit(kind, Q):
    return _geo_fit_line(Q)[0] if kind == "line" else _geo_fit_circle(Q)[0]


def _geo_prims(C, tol=1.5, snap_deg=2.0):
    """第一階段：把描出來的輪廓辨識成一串直線與圓弧（只決定每段是哪種圖形、參數是多少）。
    回傳 ("circle", (圓心, 半徑))、("prims", 圖元清單, 取樣點) 或 None。"""
    res = _geo_segments(C, tol)
    if res is None:
        return None
    if isinstance(res, list):  # 整圈是圓
        return ("circle", res[0][1])
    prims, P = res
    N = len(P)
    # 合併相鄰、參數相近的同類圖元
    merged = []
    for pr in prims:
        if merged and merged[-1][0] == pr[0]:
            kind = pr[0]
            Q = P[merged[-1][2]:pr[3]]
            prm = _geo_refit(kind, Q)
            dev = _geo_fit_line(Q)[1] if kind == "line" else (np.abs(np.hypot(*(Q - prm[0]).T) - prm[1]) if prm else None)
            if prm is not None and dev is not None and _geo_ok(dev, tol):
                merged[-1] = [kind, prm, merged[-1][2], pr[3]]
                continue
        merged.append(list(pr))
    # 頭尾接起來（起點切在同一段圓弧／直線中間時）
    if len(merged) > 2 and merged[-1][0] == merged[0][0]:
        kind = merged[0][0]
        Q = np.vstack([P[merged[-1][2]:], P[:merged[0][3]]])
        prm = _geo_refit(kind, Q)
        if prm is not None:
            dev = _geo_fit_line(Q)[1] if kind == "line" else np.abs(np.hypot(*(Q - prm[0]).T) - prm[1])
            if _geo_ok(dev, tol):
                merged[0] = [kind, prm, merged[-1][2] - N, merged[0][3]]
                merged.pop()
    # 很小的圓弧夾在兩段之間：多半是轉角被描圓了，去掉讓前後兩段直接相交成尖角
    size = float(np.ptp(P, axis=0).max())
    merged = [pr for pr in merged
              if not (pr[0] == "arc" and pr[1][1] < max(10.0, 0.03 * size) and pr[3] - pr[2] < 40)]
    if len(merged) < 2:
        return None
    # 接近水平／垂直的直線吸附成正水平／正垂直
    for pr in merged:
        if pr[0] == "line":
            c, d = pr[1]
            ang = math.degrees(math.atan2(d[1], d[0])) % 180
            Q = P[pr[2]:pr[3]] if pr[2] >= 0 else np.vstack([P[pr[2]:], P[:pr[3]]])
            if min(ang, 180 - ang) < snap_deg:
                pr[1] = (np.array([c[0], Q[:, 1].mean()]), np.array([1.0, 0.0]))
            elif abs(ang - 90) < snap_deg:
                pr[1] = (np.array([Q[:, 0].mean(), c[1]]), np.array([0.0, 1.0]))
    return ("prims", merged, P)


def _bezier_fit(Q, p0, p3, t0, t1):
    """最小平方法擬合一段三次貝茲曲線（Schneider 法）：端點固定、兩端切線方向固定，只解兩個控制點的長度"""
    d = np.r_[0, np.cumsum(np.hypot(*np.diff(Q, axis=0).T))]
    u = d / max(d[-1], 1e-9)
    b0, b1, b2, b3 = (1 - u) ** 3, 3 * u * (1 - u) ** 2, 3 * u * u * (1 - u), u ** 3
    A1 = np.outer(b1, t0)
    A2 = np.outer(b2, t1)
    R = Q - (np.outer(b0 + b1, p0) + np.outer(b2 + b3, p3))
    M = np.array([[(A1 * A1).sum(), (A1 * A2).sum()], [(A1 * A2).sum(), (A2 * A2).sum()]])
    v = np.array([(A1 * R).sum(), (A2 * R).sum()])
    chord = np.hypot(*(p3 - p0))
    try:
        a1, a2 = np.linalg.solve(M, v)
    except np.linalg.LinAlgError:
        a1 = a2 = chord / 3
    if a1 <= 1e-3 * chord or a2 <= 1e-3 * chord:
        a1 = a2 = chord / 3
    c1, c2 = p0 + a1 * t0, p3 + a2 * t1
    B = np.outer(b0, p0) + np.outer(b1, c1) + np.outer(b2, c2) + np.outer(b3, p3)
    err = np.hypot(*(B - Q).T)
    return c1, c2, err


def _bezier_chain(Q, p0, p3, t0, t1, tol, depth=0):
    """一段曲線擬合成一條或幾條相切的貝茲曲線"""
    c1, c2, err = _bezier_fit(Q, p0, p3, t0, t1)
    if err.max() <= 2 * tol or len(Q) < 20 or depth >= 3:
        return [("C", c1, c2, p3)]
    i = int(np.clip(np.argmax(err), 5, len(Q) - 6))
    pm = Q[i]
    tm = Q[i + 3] - Q[i - 3]
    tm = tm / max(np.hypot(*tm), 1e-9)
    return (_bezier_chain(Q[:i + 1], p0, pm, t0, -tm, tol, depth + 1)
            + _bezier_chain(Q[i:], pm, p3, tm, t1, tol, depth + 1))


def _geo_assemble(prims, P, tol=1.5):
    """第二階段：相鄰圖元求交點接起來，回傳 (起點, 片段清單)。
    片段：("L", 終點)、("A", 圓心, 半徑, 起始角, 掃過角, 終點)、("C", 控制點1, 控制點2, 終點)。
    連續好幾段圓弧代表那裡是一條不是正圓的曲線（例如設計師畫的 S 形轉角），整段改用相切的貝茲曲線擬合。"""
    N = len(P)
    items = []
    for pr in prims:
        if pr[0] == "arc" and items and items[-1][0] in ("arc", "curve") and \
                not (items[-1][0] == "arc" and np.allclose(items[-1][1][0], pr[1][0]) and items[-1][1][1] == pr[1][1]):
            items[-1] = ["curve", None, items[-1][2], pr[3]]
        else:
            items.append(list(pr))
    if len(items) > 2 and items[0][0] in ("arc", "curve") and items[-1][0] == "curve":
        items[0] = ["curve", None, items[-1][2] - N, items[0][3]]
        items.pop()
    K = len(items)
    if K < 2:
        return None
    sample = lambda s, e: np.vstack([P[s:], P[:e]]) if s < 0 else P[s:e]

    def foot(line, q):
        c, d = line
        return c + d * float((q - c) @ d)

    joints = []
    for a in range(K):
        A, B = items[a], items[(a + 1) % K]
        near = P[A[3] % N]
        if "curve" in (A[0], B[0]):
            other = B if A[0] == "curve" else A
            q = foot(other[1], near) if other[0] == "line" else near
        elif A[0] == "line" and B[0] == "line":
            q = _geo_line_line(A[1], B[1])
        elif A[0] == "line" and B[0] == "arc":
            q = _geo_line_circle(A[1], B[1], near)
        elif A[0] == "arc" and B[0] == "line":
            q = _geo_line_circle(B[1], A[1], near)
        else:
            q = _geo_circle_circle(A[1], B[1], near)
        if q is None or np.hypot(*(q - near)) > 8 * tol:
            q = near
        joints.append(np.asarray(q, float))

    def unit(v):
        return v / max(np.hypot(*v), 1e-9)

    segs = []
    for a in range(K):
        start, end = joints[a - 1], joints[a]
        pr = items[a]
        if pr[0] == "line":
            segs.append(("L", end))
            continue
        if pr[0] == "curve":
            Q = np.vstack([start, sample(pr[2], pr[3]), end])
            prev, nxt = items[a - 1], items[(a + 1) % K]
            k = max(2, len(Q) // 20)
            t0 = unit(start - joints[a - 2]) if prev[0] == "line" else unit(Q[k] - start)
            t1 = unit(end - joints[(a + 1) % K]) if nxt[0] == "line" else unit(Q[-1 - k] - end)
            segs.extend(_bezier_chain(Q, start, end, t0, t1, tol))
            continue
        o, r = pr[1]
        mid = P[((pr[2] + pr[3]) // 2) % N]
        ta = math.atan2(start[1] - o[1], start[0] - o[0])
        tb = math.atan2(end[1] - o[1], end[0] - o[0])
        tm = math.atan2(mid[1] - o[1], mid[0] - o[0])
        full = 2 * math.pi
        ccw = (tb - ta) % full
        cm = (tm - ta) % full
        sweep = ccw if cm <= ccw else ccw - full  # 讓取樣中點落在走過的弧上
        segs.append(("A", np.asarray(o, float), float(r), ta, sweep, end))
    return joints[-1], segs


def _circle_path(o, r):
    """整圓：兩段半圓弧"""
    o = np.asarray(o, float)
    start = o + [r, 0]
    return start, [("A", o, r, 0.0, math.pi, o + [-r, 0]), ("A", o, r, math.pi, math.pi, start)]


def _shape_path(kind, bbox, rr):
    """矩形／橢圓／圓角矩形的外框路徑"""
    x0, y0, x1, y1 = bbox
    if kind == "rect":
        return np.array([x0, y0]), [("L", np.array(p)) for p in ((x1, y0), (x1, y1), (x0, y1), (x0, y0))]
    if kind == "oval":
        o = np.array([(x0 + x1) / 2, (y0 + y1) / 2])
        rx, ry = (x1 - x0) / 2, (y1 - y0) / 2
        start = o + [rx, 0]
        return start, [("E", o, rx, ry, 0.0, math.pi, o + [-rx, 0]), ("E", o, rx, ry, math.pi, math.pi, start)]
    r = min(rr, (x1 - x0) / 2, (y1 - y0) / 2)
    segs = []
    pi = math.pi
    for (cx, cy, a0), line_end in (((x1 - r, y0 + r, -pi / 2), (x1, y1 - r)), ((x1 - r, y1 - r, 0.0), (x0 + r, y1)),
                                   ((x0 + r, y1 - r, pi / 2), (x0, y0 + r)), ((x0 + r, y0 + r, pi), (x1 - r, y0))):
        o = np.array([cx, cy])
        segs.append(("A", o, r, a0, pi / 2, o + r * np.array([math.cos(a0 + pi / 2), math.sin(a0 + pi / 2)])))
        segs.append(("L", np.array(line_end)))
    return np.array([x1 - r, y0]), segs


def _arc_beziers(cur, seg):
    """曲線片段 → 三次貝茲曲線。圓弧／橢圓弧換算成貝茲曲線（每段不超過 90 度）。起點用目前的點、終點用片段的終點，
    就算交點跟圓有一點點誤差，曲線也一定首尾相接（PowerPoint 的 arcTo 會從目前的點平移整條弧，會錯位）"""
    if seg[0] == "C":
        return [(np.asarray(seg[1], float), np.asarray(seg[2], float), np.asarray(seg[3], float))]
    if seg[0] == "A":
        _, o, rx, t0, sw, end = seg
        ry = rx
    else:
        _, o, rx, ry, t0, sw, end = seg
    n = max(1, int(math.ceil(abs(sw) / (math.pi / 2) - 1e-6)))
    d = sw / n
    kk = 4 / 3 * math.tan(abs(d) / 4)
    sgn = 1.0 if sw >= 0 else -1.0
    on = lambda t: o + np.array([rx * math.cos(t), ry * math.sin(t)])
    tan = lambda t: sgn * np.array([-rx * math.sin(t), ry * math.cos(t)])
    out = []
    p0 = np.asarray(cur, float)
    for i in range(n):
        ta, tb = t0 + i * d, t0 + (i + 1) * d
        p3 = np.asarray(end, float) if i == n - 1 else on(tb)
        out.append((p0 + kk * tan(ta), p3 - kk * tan(tb), p3))
        p0 = p3
    return out


def _path_points(path, step=2.0):
    """路徑 → 密集多邊形（內部用來算遮罩、比對誤差），曲線跟寫進 PowerPoint 的完全一樣"""
    start, segs = path
    cur = np.asarray(start, float)
    out = [cur]
    for s in segs:
        if s[0] == "L":
            cur = np.asarray(s[1], float)
            out.append(cur)
            continue
        for c1, c2, p3 in _arc_beziers(cur, s):
            n = max(4, int((np.hypot(*(c1 - cur)) + np.hypot(*(c2 - c1)) + np.hypot(*(p3 - c2))) / step))
            for t in np.linspace(0, 1, n + 1)[1:]:
                u = 1 - t
                out.append(u ** 3 * cur + 3 * u * u * t * c1 + 3 * u * t * t * c2 + t ** 3 * p3)
            cur = p3
    pts = np.array(out)
    return pts[:-1] if np.allclose(pts[0], pts[-1]) else pts


def _line_path(poly):
    poly = np.asarray(poly, float)
    return poly[0], [("L", p) for p in poly[1:]] + [("L", poly[0])]


def _outline_record(contour):
    """第一階段（每條外框）：辨識成圖形；之後還要做全域對齊，才組回路徑"""
    import cv2

    raw = contour[:, 0, :].astype(np.float64)
    rec = {"raw": raw, "fallback": cv2.approxPolyDP(contour, 0.8, True)[:, 0, :].astype(np.float64)}
    if len(raw) >= 3:
        g_raw = Polygon(raw)
        kind = recognize(g_raw if g_raw.is_valid else g_raw.buffer(0), loose=True)
        if kind:  # 本來就是矩形／圓／膠囊：直接用完美的形狀（之後會轉成 PowerPoint 內建形狀）
            rec["path"] = _shape_path(*kind)
            return rec
    try:
        res = _geo_prims(raw)
    except Exception:
        res = None
    if res is None:
        rec["path"] = _line_path(rec["fallback"])
    elif res[0] == "circle":
        rec["path"] = _circle_path(*res[1])
    else:
        rec["prims"], rec["P"] = res[1], res[2]
    return rec


def _snap_global(records, tol=1.5):
    """全域對齊：不同外框上幾乎同一條水平／垂直線、幾乎同一個圓，改成完全一樣，
    讓本來對齊的邊緣真的對齊（例如並排的色塊、同一個圓被切成的幾段弧）"""
    def cluster(vals, key_tol):
        vals = sorted(vals, key=lambda v: v[0])
        groups, cur = [], []
        for v in vals:
            if cur and v[0] - cur[-1][0] > key_tol:
                groups.append(cur)
                cur = []
            cur.append(v)
        if cur:
            groups.append(cur)
        return groups

    hs, vs, cs = [], [], []
    for rec in records:
        for pr in rec.get("prims", []):
            if pr[0] == "line":
                c, d = pr[1]
                if d[1] == 0.0:
                    hs.append((c[1], pr))
                elif d[0] == 0.0:
                    vs.append((c[0], pr))
            else:
                cs.append((pr[1][1], pr))
    for vals, axis in ((hs, 1), (vs, 0)):
        for g in cluster(vals, tol):
            m = float(np.mean([v for v, _ in g]))
            for _, pr in g:
                c, d = pr[1]
                c = c.copy()
                c[axis] = m
                pr[1] = (c, d)
    # 圓：半徑接近的先分群，群內再看圓心
    for g in cluster(cs, tol):
        done = set()
        for i, (_, a) in enumerate(g):
            if i in done:
                continue
            same = [j for j, (_, b) in enumerate(g) if j not in done and np.hypot(*(a[1][0] - b[1][0])) <= 2 * tol]
            o = np.mean([g[j][1][1][0] for j in same], axis=0)
            r = float(np.mean([g[j][1][1][1] for j in same]))
            for j in same:
                g[j][1][1] = (o, r)
                done.add(j)


def _valid_parts(g, path):
    """組回的外框仍自我交叉時（拆開後還有殘留的細縫），修補成合法多邊形，改用折線路徑"""
    if g.is_valid:
        return [(g, path)]
    fixed = g.buffer(0)
    polys = [fixed] if isinstance(fixed, Polygon) else [q for q in getattr(fixed, "geoms", []) if isinstance(q, Polygon)]
    return [(q, _line_path(np.asarray(q.exterior.coords[:-1]))) for q in polys
            if not q.is_empty and not q.interiors and q.area >= 0.01 * fixed.area]


def _finish_outline(rec):
    """第三階段：組回路徑並檢查，回傳 [(密集多邊形, 路徑)]；兩塊只靠一個角相接時會拆成兩個"""
    raw = rec["raw"]
    size = float(np.ptp(raw, axis=0).max())
    limit = max(3.0, 0.01 * size)
    fallback = [(rec["fallback"].astype(np.float32), _line_path(rec["fallback"]))]
    if "path" in rec:
        return [(_path_points(rec["path"]).astype(np.float32), rec["path"])]
    try:
        path = _geo_assemble(rec["prims"], rec["P"])
        if path is None:
            return fallback
        pts = _path_points(path)
    except Exception:
        return fallback
    parts = _valid_parts(Polygon(pts), path)
    if not parts or not all(p.is_valid for p, _ in parts):
        return fallback
    if unary_union([p for p, _ in parts]).hausdorff_distance(Polygon(raw).buffer(0)) > limit:
        return fallback
    return [(np.asarray(p.exterior.coords[:-1], np.float32), sub) for p, sub in parts]


# ---------------------------------------------------------------- 拆圖層（OCR 頁面的背景）
def _group_objects(rest, total, side):
    """把背景上的殘差像素分成物件：
    1. 先用小間距接起同一個物件的碎片（例如 logo 的筆畫）
    2. 框在別的物件範圍內的碎片併進那個物件（例如日曆裡的小方格）
    3. 很小的物件若成群出現（點陣、星星），才用大間距併成一張"""
    import numpy as np
    import cv2

    ks = max(3, int(0.006 * side) | 1)
    joined = cv2.morphologyEx(rest, cv2.MORPH_CLOSE, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (ks, ks)))
    n, lab, st, _ = cv2.connectedComponentsWithStats(joined, connectivity=8)
    boxes = [tuple(st[i, :4]) + (int(st[i, 4]),) for i in range(n)]
    order = sorted(range(1, n), key=lambda i: -boxes[i][4])
    parent = {}
    for i in order:  # 大的先，小的若完全在大的框內就併進去
        x, y, w, h, _ = boxes[i]
        for j in order:
            if j == i or boxes[j][4] <= boxes[i][4] or j in parent:
                continue
            X, Y, W, H, _ = boxes[j]
            if X <= x and Y <= y and x + w <= X + W and y + h <= Y + H:
                parent[i] = j
                break
    root = lambda i: root(parent[i]) if i in parent else i
    groups: dict[int, list[int]] = {}
    for i in range(1, n):
        groups.setdefault(root(i), []).append(i)
    small_thr = 0.0004 * total
    small = np.zeros_like(rest)
    out = []
    for r_, members in groups.items():
        m = np.isin(lab, members) & (rest > 0)
        if boxes[r_][4] < small_thr:
            small |= m.astype(np.uint8)
            continue
        out.append(m)
    # 小物件：彼此靠得近、成群的才合併
    gk = max(9, int(0.025 * side) | 1)
    grp = cv2.dilate(small, cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (gk, gk)))
    gn, glab = cv2.connectedComponents(grp, connectivity=8)
    for i in range(1, gn):
        out.append((glab == i) & (small > 0))
    regions = []
    for m in out:
        if m.sum() < 30:
            continue
        ys, xs = np.where(m)
        x, y, x1, y1 = xs.min(), ys.min(), xs.max() + 1, ys.max() + 1
        regions.append((x, y, x1 - x, y1 - y, m[y:y1, x:x1]))
    return regions


def _split_pinches(comp, total):
    """同色但只靠細縫或一個角相連的兩塊（像素描邊會把它們當成同一塊），先拆開再各自描邊，
    擬合時才不會出現交叉或細縫"""
    import cv2

    k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (7, 7))
    opened = cv2.morphologyEx(comp, cv2.MORPH_OPEN, k)
    n, lab = cv2.connectedComponents(opened, connectivity=4)
    seeds = [i for i in range(1, n) if (lab == i).sum() >= 0.0012 * total]
    if len(seeds) < 2:
        return [comp]
    lab = np.where(np.isin(lab, seeds), lab, 0).astype(np.uint16)
    # 把被打開運算削掉的邊緣像素分給最近的那一塊
    for _ in range(12):
        grown = cv2.dilate(lab, np.ones((3, 3), np.uint8))
        fill = (lab == 0) & (comp > 0) & (grown > 0)
        if not fill.any():
            break
        lab[fill] = grown[fill]
    return [((lab == i) & (comp > 0)).astype(np.uint8) for i in seeds]


def segment_layers(img, max_side=2000):
    """把一張扁平的海報圖拆成：背景色、單色色塊（形狀）、其餘部分（照片／圖示／花紋，裁成圖片）。
    回傳 dict(scale, bg, shapes=[(面積, 外框, 洞, 顏色)], regions=[(x, y, w, h, 遮罩)])，座標是縮小後的像素。"""
    import numpy as np
    import cv2
    H, W = img.shape[:2]
    sc = min(1.0, max_side / max(H, W))
    sm = cv2.resize(img, (int(W * sc), int(H * sc)), interpolation=cv2.INTER_AREA)
    h, w = sm.shape[:2]
    f = sm.astype(np.float32)
    total = h * w
    k3 = np.ones((3, 3), np.uint8)
    mean = cv2.blur(f, (5, 5)); sq = cv2.blur(f * f, (5, 5))
    std = np.sqrt(np.maximum(sq - mean * mean, 0)).mean(axis=2)
    flat = std < 6
    # 主要顏色
    samp = f[flat][:: max(1, flat.sum() // 60000)]
    crit = (cv2.TERM_CRITERIA_EPS + cv2.TERM_CRITERIA_MAX_ITER, 30, 0.5)
    K = 12
    _, lab, cent = cv2.kmeans(samp, K, None, crit, 3, cv2.KMEANS_PP_CENTERS)
    counts = np.bincount(lab.ravel(), minlength=K)
    colors = []
    for i in np.argsort(-counts):
        if counts[i] < 0.002 * len(samp):
            continue
        if any(np.linalg.norm(cent[i] - d) < 25 for d in colors):
            continue
        colors.append(cent[i])
    C = np.array(colors, np.float32)
    d = np.linalg.norm(f[:, :, None, :] - C[None, None], axis=3)
    nearest = np.where(d.min(2) < 30, d.argmin(2), -1)
    border = np.concatenate([nearest[0], nearest[-1], nearest[:, 0], nearest[:, -1]])
    border = border[border >= 0]
    bgi = int(np.bincount(border, minlength=len(C)).argmax()) if len(border) else 0

    # 「裝飾色」：大部分被另一個顏色包圍（例如深藍色塊上的淺藍花紋）→ 做形狀時併進那個顏色
    parent = list(range(len(C)))
    ring_k = np.ones((7, 7), np.uint8)
    for ci in range(len(C)):
        if ci == bgi:
            continue
        mb = (nearest == ci).astype(np.uint8)
        if mb.sum() == 0:
            continue
        ring = (cv2.dilate(mb, ring_k) > 0) & (mb == 0)
        nb = nearest[ring]
        nb = nb[nb >= 0]
        if len(nb) == 0:
            continue
        cnt = np.bincount(nb, minlength=len(C))
        a = int(cnt.argmax())
        if a != bgi and a != ci and cnt[a] > 0.55 * cnt.sum():
            parent[ci] = a
    # 互相包圍時（例如深藍底＋淺藍花紋），像素多的當主色
    sizes = np.bincount(nearest[nearest >= 0], minlength=len(C))
    for ci in range(len(C)):
        a = parent[ci]
        if a != ci and parent[a] == ci:
            if sizes[ci] >= sizes[a]:
                parent[ci] = ci
            else:
                parent[a] = a
    def root(c):
        seen = set()
        while parent[c] != c and c not in seen:
            seen.add(c)
            c = parent[c]
        return c
    group = np.array([root(c) for c in range(len(C))])
    nearest = np.where(nearest >= 0, group[np.maximum(nearest, 0)], -1)

    def comps(m):
        n, lab, st, _ = cv2.connectedComponentsWithStats(m, connectivity=8)
        return n, lab, st

    def jagged(comp):
        cs, _ = cv2.findContours(comp, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
        per = sum(cv2.arcLength(c, True) for c in cs)
        nv = sum(len(cv2.approxPolyDP(c, 1.5, True)) for c in cs)
        return nv / max(per, 1) * 100

    # 照片之類的區域：邊緣鋸齒很多的色塊、或一大片不屬於任何主要顏色的像素，附近一帶都算
    seed = (cv2.blur((nearest < 0).astype(np.float32), (15, 15)) > 0.35).astype(np.uint8)
    for ci in range(len(C)):
        if ci == bgi or group[ci] != ci:
            continue
        m = cv2.morphologyEx((nearest == ci).astype(np.uint8), cv2.MORPH_OPEN, k3)
        n, lab, st = comps(m)
        for i in range(1, n):
            if st[i, 4] < 0.0003 * total:
                continue
            comp = (lab == i).astype(np.uint8)
            if jagged(comp) > 4.5:
                seed |= comp
    bk = max(9, int(0.012 * max(h, w)) | 1)
    busy = cv2.morphologyEx(cv2.dilate(seed, np.ones((bk, bk), np.uint8)), cv2.MORPH_CLOSE,
                            np.ones((bk, bk), np.uint8)) > 0

    def good(comp, area):
        cs, _ = cv2.findContours(comp, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
        per = sum(cv2.arcLength(c, True) for c in cs)
        if area / max(per, 1) < 3:          # 太細（線條、文字般的筆畫）
            return False
        if busy[comp > 0].mean() > 0.3:      # 大部分落在照片區
            return False
        if jagged(comp) > 4.5:
            return False
        # 周圍一圈大多是照片像素（膚色、雜色）→ 是照片的一部分，例如西裝
        ring = (cv2.dilate(comp, np.ones((15, 15), np.uint8)) > 0) & (cv2.dilate(comp, np.ones((7, 7), np.uint8)) == 0)
        if ((seed > 0) | (nearest < 0))[ring].mean() > 0.25:
            return False
        return flat[comp > 0].mean() > 0.6

    # 第一輪：找出各顏色的大色塊（當作其他顏色擴張時的邊界）
    major = np.zeros((h, w), np.int16) - 1
    major[nearest == bgi] = bgi
    for ci in range(len(C)):
        if ci == bgi:
            continue
        m = cv2.morphologyEx((nearest == ci).astype(np.uint8), cv2.MORPH_OPEN, k3)
        n, lab, st = comps(m)
        for i in range(1, n):
            if st[i, 4] >= 0.0012 * total:
                comp = (lab == i).astype(np.uint8)
                if good(comp, st[i, 4]):
                    major[comp > 0] = ci
    # 第二輪：每個顏色做「閉運算」把內部的花紋、小圖案填起來，但不吃進背景或別的大色塊
    ks = max(5, int(0.012 * max(h, w)) | 1)
    bigk = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (ks, ks))
    shapes = []
    pending = []  # (外框紀錄, 洞的紀錄, 顏色)：全部辨識完再一起對齊
    for ci in range(len(C)):
        if ci == bgi:
            continue
        m = (major == ci).astype(np.uint8)
        if not m.any():
            continue
        blocked = (major >= 0) & (major != ci)
        m = cv2.morphologyEx(m, cv2.MORPH_CLOSE, bigk)
        m[blocked] = 0
        m = cv2.morphologyEx(m, cv2.MORPH_OPEN, k3)
        n, lab, st = comps(m)
        for i in range(1, n):
            area = st[i, 4]
            if area < 0.0012 * total:
                continue
            comp_all = (lab == i).astype(np.uint8)
            for comp in _split_pinches(comp_all, total):
                cs, hier = cv2.findContours(comp, cv2.RETR_CCOMP, cv2.CHAIN_APPROX_NONE)
                for j in range(len(cs)):
                    if hier[0][j][3] >= 0:
                        continue
                    ext_area = cv2.contourArea(cs[j])
                    if ext_area < 0.0012 * total:
                        continue
                    hole_recs = []
                    ch = hier[0][j][2]
                    while ch >= 0:
                        ha = cv2.contourArea(cs[ch])
                        if ha > 0.02 * ext_area and ha > 150:
                            hole_recs.append(_outline_record(cs[ch]))
                        ch = hier[0][ch][0]
                    pending.append((_outline_record(cs[j]), hole_recs, C[ci]))
    # 全部外框都辨識完，先全域對齊，再組回路徑
    _snap_global([rec for ext_rec, hole_recs, _ in pending for rec in [ext_rec] + hole_recs])
    for ext_rec, hole_recs, col in pending:
        holes = [h for rec in hole_recs for h in _finish_outline(rec)]
        for ext, path in _finish_outline(ext_rec):
            pg = Polygon(ext)
            mine = [h for h in holes if pg.contains(Polygon(h[0]).representative_point())]
            shapes.append((float(pg.area), ext, [h[0] for h in mine], col, [path] + [h[1] for h in mine]))
    shapes.sort(key=lambda s: -s[0])
    # 用背景色＋色塊重畫一次，跟原圖差很多的地方就是照片、圖示、花紋 → 各自裁成圖片
    rend = np.empty_like(f)
    rend[:] = C[bgi]
    owner = np.full((h, w), -1, np.int32)  # 每個像素最上層是哪個色塊
    for si, (_, ext, holes, col, _) in enumerate(shapes):
        mk = np.zeros((h, w), np.uint8)
        cv2.fillPoly(mk, [ext.astype(np.int32)], 1)
        for hl in holes:
            cv2.fillPoly(mk, [hl.astype(np.int32)], 0)
        rend[mk > 0] = col
        owner[mk > 0] = si
    res = (np.abs(f - rend).max(2) > 25).astype(np.uint8)
    # 色塊邊緣兩三個像素內的差異是外框擬合的誤差與反鋸齒，不是另外的物件，不裁成圖片
    edge = cv2.morphologyEx((owner + 1).astype(np.uint16), cv2.MORPH_GRADIENT, k3) > 0
    res[cv2.dilate(edge.astype(np.uint8), np.ones((5, 5), np.uint8)) > 0] = 0
    res = cv2.morphologyEx(res, cv2.MORPH_OPEN, k3)
    regions = []

    # 落在色塊上的花紋：每個色塊一張圖（例如深藍色塊上的指紋圖案）
    on_shape = (owner >= 0) & (res > 0)
    inner = cv2.erode((owner >= 0).astype(np.uint8), k3)  # 色塊邊緣的鋸齒不算
    region_owner = []  # 每張圖片屬於哪個色塊（花紋圖）；背景上的物件是 None
    for si in range(len(shapes)):
        m = (on_shape & (owner == si) & (inner > 0)).astype(np.uint8)
        if m.sum() < 30:
            continue
        ys, xs = np.where(m > 0)
        x, y, x1, y1 = xs.min(), ys.min(), xs.max() + 1, ys.max() + 1
        regions.append((x, y, x1 - x, y1 - y, m[y:y1, x:x1] > 0))
        region_owner.append(si)
    # 其餘（背景上的照片、圖示、線條）：每個物件各自一張；只有成群的小點（星星、點陣）才併成一張
    rest = ((res > 0) & ~on_shape).astype(np.uint8)
    others = _group_objects(rest, total, max(h, w))
    regions.extend(others)
    region_owner.extend([None] * len(others))
    return dict(scale=sc, bg=C[bgi], shapes=shapes, regions=regions, region_owner=region_owner, rend=rend, sm=sm)


def add_path_shape(slide, paths, fill, scale, ox, oy, name):
    """把 [(起點, 片段…)] 路徑寫成 PowerPoint 自由形狀：直線用 lnTo、圓弧用貝茲曲線（cubicBezTo），
    在 PowerPoint 裡編輯端點時只會看到轉角和少數控制點，不是一整排描出來的點"""
    pts = np.vstack([_path_points(p) for p in paths]) * scale
    x0, y0 = pts.min(axis=0)
    x1, y1 = pts.max(axis=0)
    shp = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, Emu(int(ox + x0)), Emu(int(oy + y0)),
                                 Emu(max(int(x1 - x0), 1)), Emu(max(int(y1 - y0), 1)))
    name_shape(shp, "形狀 " + name)
    strip_style(shp)
    shp.fill.solid()
    shp.fill.fore_color.rgb = fill
    shp.line.fill.background()
    spPr = shp._element.spPr
    prst = spPr.find(qn("a:prstGeom"))
    E = lambda tag, **kw: spPr.makeelement(qn(tag), {k: str(v) for k, v in kw.items()})
    cust = E("a:custGeom")
    for tag in ("a:avLst", "a:gdLst", "a:ahLst", "a:cxnLst"):
        cust.append(E(tag))
    cust.append(E("a:rect", l="l", t="t", r="r", b="b"))
    plst = E("a:pathLst")
    path = E("a:path", w=max(int(x1 - x0), 1), h=max(int(y1 - y0), 1))
    P = lambda q: (int(round(q[0] * scale - x0)), int(round(q[1] * scale - y0)))
    for start, segs in paths:
        mv = E("a:moveTo")
        x, y = P(start)
        mv.append(E("a:pt", x=x, y=y))
        path.append(mv)
        cur = np.asarray(start, float)
        for sg in segs:
            if sg[0] == "L":
                ln = E("a:lnTo")
                x, y = P(sg[1])
                ln.append(E("a:pt", x=x, y=y))
                path.append(ln)
                cur = np.asarray(sg[1], float)
                continue
            for c1, c2, p3 in _arc_beziers(cur, sg):
                bz = E("a:cubicBezTo")
                for q in (c1, c2, p3):
                    x, y = P(q)
                    bz.append(E("a:pt", x=x, y=y))
                path.append(bz)
                cur = p3
        path.append(E("a:close"))
    plst.append(path)
    cust.append(plst)
    prst.addprevious(cust)
    spPr.remove(prst)
    return shp


def add_split_layers(slide, img, k, S, ox, oy, page, warnings):
    """背景拆圖層：背景色 → 色塊形狀（大的在下）→ 照片／圖示／花紋圖片"""
    import numpy as np
    import cv2

    r = segment_layers(img)
    sc = r["scale"]
    H, W = img.shape[:2]
    to_pt = k / sc  # 縮小圖的像素 → pt
    rgb = lambda c: RGBColor(*[int(round(v)) for v in c])
    bgsh = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, Emu(int(ox)), Emu(int(oy)),
                                  Emu(int(page.rect.width * S)), Emu(int(page.rect.height * S)))
    strip_style(bgsh)
    bgsh.fill.solid()
    bgsh.fill.fore_color.rgb = rgb(r["bg"])
    bgsh.line.fill.background()
    name_shape(bgsh, "背景色")
    for n, (_, ext, holes, col, paths) in enumerate(r["shapes"]):
        try:
            g = Polygon([(x * to_pt, y * to_pt) for x, y in ext],
                        [[(x * to_pt, y * to_pt) for x, y in hl] for hl in holes])
            if not g.is_valid:
                g = g.buffer(0)
            if g.is_empty:
                continue
            if not holes and recognize(g, True):  # 矩形／圓／膠囊 → PowerPoint 內建形狀
                add_geom_shape(slide, g, rgb(col), None, None, None, None, S, ox, oy, f"色塊 {n + 1}", loose=True)
            else:  # 其他 → 由直線與真正的圓弧組成的自由形狀
                add_path_shape(slide, paths, rgb(col), to_pt * S, ox, oy, f"色塊 {n + 1}")
        except Exception as e:
            warnings.append(f"有色塊無法轉換：{e}")
    for n, (x, y, w, h, m) in enumerate(r["regions"]):
        X0, Y0 = int(x / sc), int(y / sc)
        X1, Y1 = min(int((x + w) / sc) + 1, W), min(int((y + h) / sc) + 1, H)
        pad = int(round(2 / sc)) + 2
        X0, Y0, X1, Y1 = max(X0 - pad, 0), max(Y0 - pad, 0), min(X1 + pad, W), min(Y1 + pad, H)
        # 物件輪廓（回到原解析度）
        sil = np.zeros((Y1 - Y0, X1 - X0), np.uint8)
        mm = cv2.resize(m.astype(np.uint8) * 255, (max(int(round(w / sc)), 1), max(int(round(h / sc)), 1)),
                        interpolation=cv2.INTER_LINEAR)
        oxp, oyp = int(x / sc) - X0, int(y / sc) - Y0
        hh, ww = min(mm.shape[0], sil.shape[0] - oyp), min(mm.shape[1], sil.shape[1] - oxp)
        sil[oyp:oyp + hh, oxp:oxp + ww] = mm[:hh, :ww] > 127
        # 底下那一層（背景色＋色塊）長什麼樣子
        base = cv2.resize(r["rend"][int(Y0 * sc):int(np.ceil(Y1 * sc)) + 1, int(X0 * sc):int(np.ceil(X1 * sc)) + 1],
                          None, fx=1 / sc, fy=1 / sc, interpolation=cv2.INTER_NEAREST)
        base = cv2.resize(base, (X1 - X0, Y1 - Y0), interpolation=cv2.INTER_NEAREST).astype(np.float32)
        crop = img[Y0:Y1, X0:X1].astype(np.float32)
        diff = np.abs(crop - base).max(axis=2)
        # 邊緣帶：輪廓內外幾個像素。帶內依「跟底色差多少」決定透明度，並把混進來的底色去掉，避免留下一圈灰邊
        r_ = pad
        kk = np.ones((2 * r_ + 1, 2 * r_ + 1), np.uint8)
        outer = cv2.dilate(sil, kk) > 0
        core = cv2.erode(sil, kk) > 0
        band = outer & ~core
        D = float(np.percentile(diff[core], 90)) if core.any() else float(diff[outer].max() if outer.any() else 1)
        D = max(D, 30.0)
        alpha = np.zeros(diff.shape, np.float32)
        alpha[core] = 1.0
        alpha[band] = np.clip((diff[band] - 8) / (D - 8), 0, 1)
        si = r["region_owner"][n]
        if si is not None:
            # 色塊上的花紋圖：裁到色塊的外框裡，邊緣跟色塊一樣平滑，不會冒出鋸齒或原圖的亮邊
            _, ext, holes, _, _ = r["shapes"][si]
            ss = 4  # 超取樣做反鋸齒
            clip = np.zeros(((Y1 - Y0) * ss, (X1 - X0) * ss), np.uint8)
            tr = lambda pts: np.round((pts / sc - [X0, Y0]) * ss).astype(np.int32)
            cv2.fillPoly(clip, [tr(ext)], 255)
            for hl in holes:
                cv2.fillPoly(clip, [tr(hl)], 0)
            clip = cv2.resize(clip, (X1 - X0, Y1 - Y0), interpolation=cv2.INTER_AREA).astype(np.float32) / 255
            # 往內縮一點：原圖色塊邊緣常有一圈反鋸齒亮邊，不要讓花紋圖把它帶進來
            e = max(3, int(round(1.5 / sc)) | 1)
            alpha = np.minimum(alpha, cv2.erode(clip, np.ones((e, e), np.uint8)))
        a3 = alpha[:, :, None]
        fg = np.where(a3 > 0.05, (crop - (1 - a3) * base) / np.maximum(a3, 0.05), crop)
        rgba = np.dstack([np.clip(fg, 0, 255), alpha * 255]).astype(np.uint8)
        buf = io.BytesIO()
        Image.fromarray(rgba, "RGBA").save(buf, "PNG", optimize=True)
        pic = slide.shapes.add_picture(io.BytesIO(buf.getvalue()), Emu(int(ox + X0 * k * S)), Emu(int(oy + Y0 * k * S)),
                                       Emu(int((X1 - X0) * k * S)), Emu(int((Y1 - Y0) * k * S)))
        name_shape(pic, f"圖片 {n + 1}")
    return len(r["shapes"]), len(r["regions"])


def _stroke_width(word, ink):
    """英數字的筆畫寬度（像素）：沿筆畫中心線量寬度，取偏粗的那一端（第 75 百分位），
    不會被斜線、冒號這類本來就細的筆畫拉低。
    中文字筆畫多寡差很多、量不準；太短的詞也不量。回傳 None 表示交給整行判斷。"""
    import numpy as np
    import cv2

    if not word.isascii() or sum(c.isalnum() for c in word) < 3:
        return None
    m = ink.astype(np.uint8)
    dt = cv2.distanceTransform(m, cv2.DIST_L2, 5)
    ridge = (dt >= cv2.dilate(dt, np.ones((3, 3), np.uint8))) & (dt > 0.5)
    if not ridge.any():
        return None
    return 2 * float(np.percentile(dt[ridge], 75))


def _char_colors(word, ink, dist, roi, T, x_off):
    """英文詞裡每個字的顏色。墨跡塊（左右重疊的併成一個字，例如 i 的點）數量跟字數對得上，
    而且顏色不只一種時，回傳 [(字, x0, x1, 顏色)]；否則回傳 None（整個詞同一個顏色）。"""
    import numpy as np
    import cv2

    letters = [c for c in word if not c.isspace()]
    if len(letters) < 2 or not word.isascii():
        return None
    n, lab, st, _ = cv2.connectedComponentsWithStats(ink.astype(np.uint8), connectivity=8)
    comps = sorted((st[i, 0], st[i, 0] + st[i, 2], i) for i in range(1, n) if st[i, 4] >= 3)
    groups: list[list] = []
    for x0, x1, i in comps:
        if groups and x0 < groups[-1][1] - 1:  # 跟前一塊左右重疊：同一個字
            groups[-1][1] = max(groups[-1][1], x1)
            groups[-1][2].append(i)
            groups[-1][3] += int(st[i, 4])
        else:
            groups.append([x0, x1, [i], int(st[i, 4])])
    # 多出來的極小墨跡塊（反鋸齒邊緣、雜點）丟掉
    if len(groups) > len(letters):
        med = float(np.median([g[3] for g in groups]))
        small = sorted((g for g in groups if g[3] < 0.15 * med), key=lambda g: g[3])
        for g in small[:len(groups) - len(letters)]:
            groups.remove(g)
    if len(groups) != len(letters):
        return None
    out = []
    for c, (x0, x1, ids, _) in zip(letters, groups):
        m = np.isin(lab, ids)
        dd = dist[m]
        px = roi[m][dd >= np.percentile(dd, 50)] if len(dd) else None
        if px is None or not len(px):
            return None
        out.append([c, x_off + x0, x_off + x1, np.median(px, axis=0)])
    cols = np.array([o[3] for o in out])
    if np.abs(cols - np.median(cols, axis=0)).max() < 60:
        return None  # 顏色都差不多
    return [tuple(o) for o in out]


def convert_page_ocr(page, slide, fonts: FontResolver, S, ox, oy, opts, warnings):
    import numpy as np
    import cv2

    dpi, min_score = opts.dpi, opts.ocr_min_score

    eng = get_ocr_engine()
    pix = page.get_pixmap(dpi=dpi)
    img = np.frombuffer(pix.samples, np.uint8).reshape(pix.h, pix.w, pix.n)[:, :, :3].copy()
    H, W = img.shape[:2]
    k = 72.0 / dpi  # 像素 → pt
    kern = max(3, int(round(dpi / 60)))
    res = eng(img, return_word_box=True)
    mask = np.zeros((H, W), np.uint8)
    segs = []
    res_iter = [] if res.boxes is None or res.txts is None else zip(res.boxes, res.txts, res.scores,
                                                                    res.word_results)
    for lbox, txt, score, words in res_iter:
        if score < min_score or not txt.strip():
            continue
        xs = [p[0] for p in lbox]
        ys = [p[1] for p in lbox]
        lx0, ly0, lx1, ly1 = int(max(min(xs), 0)), int(max(min(ys), 0)), int(min(max(xs), W)), int(min(max(ys), H))
        if lx1 - lx0 < 3 or ly1 - ly0 < 3:
            continue
        # 背景色：行框外圍一圈的中位數
        pad = max(3, (ly1 - ly0) // 8)
        rx0, ry0, rx1, ry1 = max(lx0 - pad, 0), max(ly0 - pad, 0), min(lx1 + pad, W), min(ly1 + pad, H)
        ring = np.concatenate([img[ry0:ly0, rx0:rx1].reshape(-1, 3), img[ly1:ry1, rx0:rx1].reshape(-1, 3),
                               img[ry0:ry1, rx0:lx0].reshape(-1, 3), img[ry0:ry1, lx1:rx1].reshape(-1, 3)])
        if len(ring) == 0:
            ring = img[ly0:ly1, lx0:lx1].reshape(-1, 3)
        bg = np.median(ring, axis=0)
        roi = img[ly0:ly1, lx0:lx1].astype(np.int32)
        dist = np.sqrt(((roi - bg) ** 2).sum(axis=2))
        T = max(45.0, 0.4 * float(dist.max()))
        ink = dist > T
        if ink.sum() < 5:
            continue
        # 擦字用的遮罩：字的筆畫加上周圍的反鋸齒邊緣（只取筆畫附近，避免把背景雜點也擦掉）
        # 直接把筆畫往外擴一圈，連字旁邊淡淡的光暈／陰影一起擦掉，才不會留下字的殘影
        r = max(kern, int(0.06 * (ly1 - ly0)))
        near = cv2.dilate(((dist > max(18.0, 0.2 * T))).astype(np.uint8), np.ones((2 * r + 1, 2 * r + 1), np.uint8))
        mask[ly0:ly1, lx0:lx1] |= near
        bold = float(ink.mean()) > 0.27

        # OCR 對中英混排常把英數字拆成單一字元：用整行辨識結果裡的空白決定哪些要合併成一個詞、哪裡要空格
        merged = []
        pos = 0
        for w in words:
            wt, wb = w[0], w[2]
            wxs = [p[0] for p in wb]
            a, b = min(wxs), max(wxs)
            idx = txt.find(wt, pos)
            space = idx > pos and txt[pos:idx].strip() == ""
            if idx >= 0:
                pos = idx + len(wt)
            if merged and not space and wt.isascii() and merged[-1][0].isascii() and wt.strip():
                merged[-1] = [merged[-1][0] + wt, merged[-1][1], b, merged[-1][3]]
            else:
                merged.append([wt, a, b, space and bool(merged)])
        toks = []
        for wt, a, b, gap_before in merged:
            tx0, tx1 = int(max(a, lx0)), int(min(b, lx1))
            if tx1 <= tx0:
                continue
            sub = ink[:, tx0 - lx0:tx1 - lx0]
            rows = np.where(sub.any(axis=1))[0]
            cols = np.where(sub.any(axis=0))[0]
            if len(rows) == 0:
                toks.append([wt, tx0, tx1, None, None, None, gap_before, None, None])
                continue
            it, ib = ly0 + rows[0], ly0 + rows[-1] + 1
            ix0, ix1 = tx0 + cols[0], tx0 + cols[-1] + 1
            size, base = _token_metrics(wt, it, ib)
            # 字色：離背景最遠的那一半墨跡像素
            d = dist[:, tx0 - lx0:tx1 - lx0]
            px = roi[:, tx0 - lx0:tx1 - lx0][d >= np.percentile(d[d > T], 50)] if (d > T).any() else None
            col = np.median(px, axis=0) if px is not None and len(px) else None
            parts = _char_colors(wt, ink[:, tx0 - lx0:tx1 - lx0], d, roi[:, tx0 - lx0:tx1 - lx0], T, tx0)
            sw = _stroke_width(wt, ink[:, tx0 - lx0:tx1 - lx0])
            toks.append([wt, ix0, ix1, size, base, col, gap_before, parts, sw])
        valid = [t for t in toks if t[3] and not all(unicodedata.category(c).startswith("P") for c in t[0])]
        if not valid:
            continue
        med_size = float(np.median([t[3] for t in valid]))
        med_base = float(np.median([t[4] for t in valid]))
        cols_all = [t[5] for t in toks if t[5] is not None]
        med_col = np.median(cols_all, axis=0) if cols_all else np.array([0, 0, 0])
        # 同一行裡大小差不多的字統一字級與基線；差很多的（例如 logo 字）保留自己的
        for t in toks:
            is_punct = all(unicodedata.category(c).startswith("P") for c in t[0])
            if t[3] is None or is_punct or abs(t[3] - med_size) < 0.25 * med_size:
                t[3], t[4] = med_size, med_base
            if t[5] is None:
                t[5] = med_col
        # 英數字逐詞判斷粗細：筆畫寬度超過字級的 11.5% 算粗體（用統一後的字級，斜線不會把字級估大）
        for t in toks:
            if t[8] is not None:
                t[8] = t[8] / t[3] > 0.115 if t[3] else None
        # 同一行量得到的英數字全是粗體（或全是細體）時，中文字也跟著，例如「2024/11/29 (五)」的「五」
        measured = {t[8] for t in toks if t[8] is not None}
        if len(measured) == 1:
            bold = measured.pop()
        # 短的英數字與符號（of、on、-、(）量不準：跟著同一行最近的英數字詞
        for i, t in enumerate(toks):
            if t[8] is None and t[0].isascii():
                near = [u[8] for u in sorted(toks, key=lambda u: abs(toks.index(u) - i)) if u[8] is not None]
                t[8] = near[0] if near else None
        # 一個中文字不會寬過 1 個字級；OCR 的字框常把後面漏掉的「、」包進來，這裡切掉
        for t in toks:
            if len(t[0]) == 1 and is_cjk(t[0]) and t[3]:
                t[2] = min(t[2], t[1] + 1.02 * t[3])
        # 估計換成備用字型後的寬度；比原圖寬就整行縮小，避免文字超出原本的位置
        est = sum(_em_width(t[0]) * t[3] for t in toks) + sum(0.28 * t[3] for t in toks[1:] if t[6])
        real = toks[-1][2] - toks[0][1]
        if est > 1.02 * real > 0:
            f = real / est
            for t in toks:
                t[3] *= f
            med_size *= f
        segs.append(dict(toks=toks, size=med_size, base=med_base, bg=bg, T=T, col=med_col, bold=bold,
                         x0=toks[0][1], x1=toks[-1][2], roi=(rx0, ry0, rx1, ry1)))

    # ---- OCR 常漏掉「、」「。」：在同一行的兩段之間、或行尾找小標點補回來
    rows: list[list[dict]] = []
    for sg in sorted(segs, key=lambda s: s["x0"]):
        for row in rows:
            r0 = row[-1]
            if abs(r0["base"] - sg["base"]) < 0.3 * r0["size"] and abs(r0["size"] - sg["size"]) < 0.2 * r0["size"]:
                row.append(sg)
                break
        else:
            rows.append([sg])
    for row in rows:
        row.sort(key=lambda s: s["x0"])
        for i, sg in enumerate(row):
            nxt_x = row[i + 1]["x0"] if i + 1 < len(row) else sg["x1"] + 1.1 * sg["size"]
            if nxt_x - sg["x1"] < 0.25 * sg["size"] or nxt_x - sg["x1"] > 1.8 * sg["size"]:
                continue
            p = _find_punct(img, sg["bg"], sg["T"], sg["x1"] + 1, nxt_x - 1, sg["base"], sg["size"])
            if p:
                ch, px0, px1, (mx0, my0, mx1, my1) = p
                sg["toks"].append([ch, px0, px1, sg["size"], sg["base"], sg["col"], False, None, None])
                mask[my0:my1, mx0:mx1] = 1

    chars: list[Ch] = []
    kept_logo, bg_of = [], {}
    for seq, sg in enumerate(segs):
        # 這一行的英數字、中文各挑一個最像的字型（用最長的那個詞來比對）
        picked = {}
        for cjk in (False, True):
            # 連續的中文字合成一段（中文的 OCR 是一個字一個詞），英數字取最長的詞
            runs, cur = [], []
            for t in sg["toks"]:
                ok = (any(is_cjk(c) for c in t[0]) and not unicodedata.category(t[0].strip()[:1] or "x").startswith("P")) if cjk else (t[0].isascii() and sum(c.isalnum() for c in t[0]) >= 2)
                if ok and (cjk or not cur):
                    cur.append(t)
                else:
                    if cur:
                        runs.append(cur)
                    cur = [t] if ok else []
            if cur:
                runs.append(cur)
            if not runs:
                continue
            run = max(runs, key=lambda r: sum(len(t[0]) for t in r))[:8]
            text = "".join(t[0] for t in run).strip()
            t = run[0]
            tb = sg["bold"] if t[8] is None else t[8]
            target = _ink_target(img, sg["bg"], sg["T"], run[0][1], run[-1][2], t[4], t[3])
            if target is None:
                samples = []
            elif cjk:
                # 中文一個字一個字比：字距不同不會拉低分數，自創字形（例如標誌上的字）才比得出來
                samples = [(g, c) for g, c in zip(_split_glyphs(target, len(text)), text) if g is not None]
            else:
                samples = [(target, text)]
            got = _match_font(samples, tb, cjk) if samples else None
            if got:
                picked[cjk] = got
        # 沒有任何字型像它的短字：多半是標誌上的字（例如 Deloitte、校徽下的「中央資管」），
        # 換成字型只會走樣，保留原圖。兩種情況：
        #   這一行唯一的英文字（同一行的中文照常轉）；整行只有幾個中文字、沒有英文
        logo_toks = []
        words = [t for t in sg["toks"] if t[0].isascii() and sum(c.isalnum() for c in t[0]) >= 2]
        han = "".join(t[0] for t in sg["toks"] if any(is_cjk(c) for c in t[0]))
        if getattr(opts, "ocr_logo_text", False):
            pass
        elif len(words) == 1 and sum(c.isalpha() for c in words[0][0]) >= 3 \
                and picked.get(False, (0, 0, 0))[2] < _LOGO_LATIN:
            logo_toks = words
        elif not words and 2 <= len(han) <= 6 and picked.get(True, (0, 0, 0))[2] < _LOGO_CJK:
            logo_toks = [t for t in sg["toks"] if t[0].strip()]
        if logo_toks:
            f, l = logo_toks[0], logo_toks[-1]
            logo = ("".join(t[0] for t in logo_toks), f[1], l[2], max(t[3] for t in logo_toks), f[4])
            # 記下標誌本身的筆畫（含邊緣反鋸齒），等擦完字再貼回去；旁邊的字照常擦掉
            last = sg["toks"][-1] is logo_toks[-1]  # 標誌後面沒有別的字：OCR 框右緣常偏短，往右多看一點
            lx0, lx1 = max(int(logo[1] - 0.3 * logo[3]), 0), int(min(logo[2] + (1.0 if last else 0.5) * logo[3], W))
            ly0, ly1 = max(int(logo[4] - 1.2 * logo[3]), 0), min(int(logo[4] + 0.35 * logo[3]), H)
            sub = img[ly0:ly1, lx0:lx1]
            ink = (np.sqrt(((sub.astype(np.int32) - sg["bg"]) ** 2).sum(axis=2)) > sg["T"]).astype(np.uint8)
            n, lab, st, _ = cv2.connectedComponentsWithStats(ink, connectivity=8)
            b0, b1 = logo[4] - 0.6 * logo[3] - ly0, logo[4] - 0.15 * logo[3] - ly0
            # 跨出 OCR 字框右緣的是後面那個字（例如「勤」），不算標誌
            right = (lx1 if last else logo[2] + 0.1 * logo[3]) - lx0
            hh = ly1 - ly0
            keep = np.isin(lab, [i for i in range(1, n) if st[i, 0] + st[i, 2] <= right
                                 and st[i, 0] + st[i, 2] >= logo[1] - lx0
                                 # 碰到字身中段的筆畫，或整個落在這一行裡的小件（例如 i 的點）
                                 and ((st[i, 1] <= b1 and st[i, 1] + st[i, 3] >= b0)
                                      or (st[i, 1] > 0 and st[i, 1] + st[i, 3] < hh))])
            keep = cv2.dilate(keep.astype(np.uint8), np.ones((5, 5), np.uint8)) > 0
            kept_logo.append((logo[0].strip(), ly0, lx0, keep, sub.copy()))
            bg_of[logo[0].strip()] = np.asarray(sg["bg"], np.float32)
        prev = None
        for tok in sg["toks"]:
            if any(tok is t for t in logo_toks):
                prev = None
                continue
            wt, ix0, ix1, size, base, col, gap_before, parts, wbold = tok
            rgb = RGBColor(*[int(v) for v in col])
            bold = sg["bold"] if wbold is None else wbold
            cjk_tok = any(is_cjk(c) for c in wt) or not wt.isascii()
            fam = fonts.cjk_fallback if cjk_tok else fonts.latin_fallback
            if not fonts.force and cjk_tok in picked:
                fam = picked[cjk_tok][0]
                if any(w in fam.lower() for w in _HEAVY_WORDS):
                    bold = False  # Arial Black 這類字型本身就是粗的，不再加粗
            if prev is not None and gap_before:
                chars.append(Ch(" ", prev[2] * k, ix0 * k, prev[2] * k, base * k, prev[3], size * k,
                                rgb, 1.0, prev[4], False, seq))
            if parts:  # 同一個詞裡有不同顏色的字（例如 Deloitte 後面的綠色句點）：逐字上色
                for c, cx0, cx1, ccol in parts:
                    chars.append(Ch(c, cx0 * k, cx1 * k, cx0 * k, base * k, fam, size * k,
                                    RGBColor(*[int(v) for v in ccol]), 1.0, bold, False, seq))
            else:
                chars.append(Ch(wt, ix0 * k, ix1 * k, ix0 * k, base * k, fam, size * k, rgb, 1.0, bold, False, seq))
            prev = (wt, ix0, ix1, fam, bold)

    # ---- 擦掉背景上的字
    if mask.any():
        mask = cv2.dilate(mask * 255, np.ones((kern, kern), np.uint8), iterations=1)
        for sg in segs:
            rx0, ry0, rx1, ry1 = sg["roi"]
            rx1 = int(min(max(rx1, max(t[2] for t in sg["toks"]) + kern), W))
            m = mask[ry0:ry1, rx0:rx1]
            if not m.any():
                continue
            # 用周圍像素修補（比填單一顏色自然，背景有漸層或雜訊也不會留下字的形狀）
            e = 8
            ex0, ey0, ex1, ey1 = max(rx0 - e, 0), max(ry0 - e, 0), min(rx1 + e, W), min(ry1 + e, H)
            sub = np.ascontiguousarray(img[ey0:ey1, ex0:ex1])
            img[ey0:ey1, ex0:ex1] = cv2.inpaint(sub, np.ascontiguousarray(mask[ey0:ey1, ex0:ex1]), 5,
                                                cv2.INPAINT_NS)
    if kept_logo:
        warnings.append("「%s」找不到相近的字型，看起來是標誌，保留原圖（要改成文字請加 --ocr-logo-text）"
                        % "」「".join(t[0] for t in kept_logo))
    if not opts.no_split:
        add_split_layers(slide, img, k, S, ox, oy, page, warnings)
    else:
        buf = io.BytesIO()
        Image.fromarray(img).save(buf, "JPEG", quality=90)
        pic = slide.shapes.add_picture(io.BytesIO(buf.getvalue()), Emu(int(ox)), Emu(int(oy)),
                                       Emu(int(page.rect.width * S)), Emu(int(page.rect.height * S)))
        name_shape(pic, "背景（已擦除文字）")

    # ---- 標誌：原圖的筆畫直接做成去背圖片放在最上層（不經過拆圖層，邊緣不會被重描變形）
    for word, ly0, lx0, keep, sub in kept_logo:
        ys, xs = np.where(keep)
        if not len(ys):
            continue
        y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
        # 邊緣反鋸齒的像素混了背景色：依離背景色的遠近給半透明，並把背景色扣掉，換到別的底色也不會有一圈灰邊
        px = sub[y0:y1, x0:x1].astype(np.float32)
        d = px - bg_of[word]
        dist = np.sqrt((d ** 2).sum(axis=2))
        # 每個像素跟附近最飽和的筆畫比（黑字、綠點各自算），筆畫內部是不透明，只有邊緣半透明
        full = cv2.dilate(dist, np.ones((7, 7), np.uint8))
        a = np.clip(dist / np.maximum(full, 1.0) * 1.1, 0, 1) * keep[y0:y1, x0:x1]
        rgb = np.clip(bg_of[word] + d / np.maximum(a, 1e-3)[..., None], 0, 255)
        rgba = np.dstack([rgb, a * 255]).astype(np.uint8)
        buf = io.BytesIO()
        Image.fromarray(rgba, "RGBA").save(buf, "PNG")
        pic = slide.shapes.add_picture(io.BytesIO(buf.getvalue()), Emu(int(ox + (lx0 + x0) * k * S)),
                                       Emu(int(oy + (ly0 + y0) * k * S)), Emu(int((x1 - x0) * k * S)),
                                       Emu(int((y1 - y0) * k * S)))
        name_shape(pic, "標誌 " + word)

    # ---- 文字框：沿用一般流程的分行、分段（同一行的多段 OCR 會接回同一行）
    chars.sort(key=lambda c: (c.seq, c.x0))
    lines = build_lines(_order_by_rows(chars), space_gap=1.2)
    for blk in group_blocks(lines):
        add_text_block(slide, blk, fonts.resolve, S, ox, oy)
    return len(lines)


def _order_by_rows(chars: list[Ch]) -> list[Ch]:
    """把字依「行」排好（同一條基線的放一起、由左到右），讓分開辨識的片段能接成同一行"""
    rows: list[list[Ch]] = []
    for c in sorted(chars, key=lambda c: c.oy):
        if rows and abs(rows[-1][0].oy - c.oy) < 0.3 * max(rows[-1][0].size, c.size) \
                and abs(rows[-1][0].size - c.size) < 0.2 * rows[-1][0].size:
            rows[-1].append(c)
        else:
            rows.append([c])
    out = []
    for r in rows:
        out.extend(sorted(r, key=lambda c: c.x0))
    return out


# ---------------------------------------------------------------- OCR 字型比對
# OCR 只知道字長什麼樣子，不知道字型名稱。這裡把辨識到的字用電腦上常見的字型各畫一次，
# 跟原圖的筆畫比對，挑最像的那一個。只比對常見字型，避免掃完整個字型資料夾太慢。
_LATIN_FONTS = ("Arial", "Arial Black", "Segoe UI", "Segoe UI Semibold", "Segoe UI Black", "Calibri", "Verdana",
                "Tahoma", "Trebuchet MS", "Century Gothic", "Franklin Gothic Medium", "Bahnschrift", "Gill Sans MT",
                "Georgia", "Times New Roman", "Microsoft JhengHei", "Noto Sans TC", "Montserrat", "Roboto",
                "Open Sans", "Inter", "Lato", "Poppins", "Liberation Sans", "DejaVu Sans",
                # 中文海報的數字、英文常直接用中文字型打
                "Microsoft YaHei", "Noto Sans CJK TC", "Source Han Sans TC", "Noto Sans TC Black",
                "Noto Sans CJK TC Black")
_CJK_FONTS = ("Microsoft JhengHei", "Microsoft YaHei", "PMingLiU", "MingLiU", "DFKai-SB", "Noto Sans TC",
              "Noto Sans CJK TC", "Source Han Sans TC", "Noto Serif TC", "Noto Serif CJK TC",
              "Noto Sans TC Black", "Noto Sans CJK TC Black")
_HEAVY_WORDS = ("black", "heavy", "extrabold", "ultrabold")
_FONT_FILES = None


def _font_files():
    """[(PowerPoint 字型名稱, 是否粗體, 字型檔, 集合索引)]：只收常見字型、只收正體（非斜體）"""
    global _FONT_FILES
    if _FONT_FILES is not None:
        return _FONT_FILES
    wanted = {_norm_font(f): f for f in _LATIN_FONTS + _CJK_FONTS}
    found = {}

    def add(full_name, path, index=0):
        words = full_name.split()
        style = []
        while len(words) > 1 and _norm_font(words[-1]) in _STYLE_WORDS + ("semibold",):
            style.insert(0, words.pop().lower())
        if any(s in ("italic", "oblique") for s in style):
            return
        base = " ".join(words)
        # Office 把 Black／Semibold／Light 當成獨立的字型名稱（例如 Segoe UI Black、Arial Black）
        heavy = [s for s in style if s not in ("bold", "regular", "normal")]
        fam = base + (" " + " ".join(w.capitalize() for w in heavy) if heavy else "")
        bold = "bold" in style
        key = _norm_font(fam)
        if key not in wanted or not os.path.isfile(path):
            return
        if "[" in os.path.basename(path) or "italic" in os.path.basename(path).lower():
            return  # 可變字型、斜體檔：畫出來的粗細不固定，不拿來比對
        found.setdefault((wanted[key], bold), (path, index))

    if os.name == "nt":
        try:
            import winreg
            fontdir = os.path.join(os.environ.get("WINDIR", r"C:\\Windows"), "Fonts")
            userdir = os.path.join(os.environ.get("LOCALAPPDATA", ""), "Microsoft", "Windows", "Fonts")
            for root in (winreg.HKEY_LOCAL_MACHINE, winreg.HKEY_CURRENT_USER):
                try:
                    k = winreg.OpenKey(root, r"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\Fonts")
                except OSError:
                    continue
                i = 0
                while True:
                    try:
                        name, val, _ = winreg.EnumValue(k, i)
                    except OSError:
                        break
                    i += 1
                    name = re.sub(r"\\s*\\((TrueType|OpenType)\\)\\s*$", "", name)
                    path = val if os.path.isabs(val) else next(
                        (p for p in (os.path.join(fontdir, val), os.path.join(userdir, val)) if os.path.isfile(p)), "")
                    for idx, part in enumerate(name.split("&")):
                        add(part.strip(), path, idx if path.lower().endswith(".ttc") else 0)
        except Exception:
            pass
    else:  # macOS／Linux：用 fontconfig 找（方便測試）
        import subprocess
        try:
            out = subprocess.run(["fc-list", "--format", "%{family[0]}|%{style[0]}|%{file}|%{index}\\n"],
                                 capture_output=True, text=True, timeout=20).stdout
        except Exception:
            out = ""
        for line in out.splitlines():
            parts = line.split("|")
            if len(parts) == 4:
                fam, style, path, idx = parts
                add(f"{fam} {style}", path, int(idx or 0))
    _FONT_FILES = [(fam, bold, path, idx) for (fam, bold), (path, idx) in found.items()]
    return _FONT_FILES


def _glyph_norm(mask, n=64):
    import numpy as np
    import cv2

    h, w = mask.shape
    s = n / max(h, w)
    r = cv2.resize(mask.astype(np.uint8) * 255, (max(1, round(w * s)), max(1, round(h * s))),
                   interpolation=cv2.INTER_AREA)
    out = np.zeros((n + 16, n + 16), np.float32)
    y, x = (n + 16 - r.shape[0]) // 2, (n + 16 - r.shape[1]) // 2
    out[y:y + r.shape[0], x:x + r.shape[1]] = r / 255.0
    return cv2.GaussianBlur(out, (0, 0), 2)


def _split_glyphs(ink, n):
    """一段中文的筆畫遮罩切成 n 個字：中文字等寬，依整段寬度平均切，比 OCR 給的單字框準"""
    import numpy as np

    out = []
    w = ink.shape[1] / n
    for i in range(n):
        c = ink[:, int(round(i * w)):int(round((i + 1) * w))]
        ys, xs = np.where(c)
        out.append(c[ys.min():ys.max() + 1, xs.min():xs.max() + 1] if len(xs) >= 10 else None)
    return out


def _shape_score(target, text, path, index, glyph=False):
    """把 text 用指定字型畫出來，跟原圖的筆畫遮罩比對：重疊率扣掉長寬比的差距"""
    import numpy as np
    import cv2
    from PIL import ImageFont

    try:
        font = ImageFont.truetype(path, 96, index=index)
        m = np.array(font.getmask(text, mode="L"))
        if m.size == 0:
            return -1.0
        m = m.reshape(font.getmask(text).size[1], font.getmask(text).size[0])
    except Exception:
        return -1.0
    ys, xs = np.where(m > 127)
    if len(xs) == 0:
        return -1.0
    m = m[ys.min():ys.max() + 1, xs.min():xs.max() + 1] > 127
    if glyph:
        # 單一個字：兩邊都等比縮進同樣大小的方格、模糊後算相關係數，對筆畫粗細與位置的小誤差比較寬容
        a, b = _glyph_norm(m), _glyph_norm(target)
        a, b = a - a.mean(), b - b.mean()
        return float((a * b).sum() / max(np.sqrt((a * a).sum() * (b * b).sum()), 1e-6))
    # 一整個英文字：縮成同樣高度、模糊後算相關係數，再扣掉長寬比的差距
    th, tw = target.shape
    aspect = abs(math.log((m.shape[1] / m.shape[0]) / (tw / th)))
    size = (max(8, round(tw * 48 / th)), 48)

    def prep(x):
        x = cv2.GaussianBlur(cv2.resize(x.astype(np.float32), size, interpolation=cv2.INTER_AREA), (0, 0), 1.2)
        return x - x.mean()

    a, b = prep(m), prep(target)
    corr = (a * b).sum() / max(np.sqrt((a * a).sum() * (b * b).sum()), 1e-6)
    return float(corr - 0.8 * aspect)


# 最像的字型分數低於這個值，就當成標誌保留原圖（中文逐字比，分數本來就比整個英文字高）
_LOGO_LATIN, _LOGO_CJK = 0.85, 0.7


def _match_font(samples, bold, cjk):
    """從已安裝的常見字型裡挑跟原圖最像的；粗細沿用已經判斷好的結果，只在同粗細的字型裡挑。
    samples 是 [(筆畫遮罩, 文字), …]，分數取平均。回傳 (字型名稱, 粗體, 分數) 或 None"""
    pool = _CJK_FONTS if cjk else _LATIN_FONTS
    best = None
    for fam, fbold, path, idx in _font_files():
        if fam not in pool:
            continue
        heavy = any(w in fam.lower() for w in _HEAVY_WORDS)
        if bold and not (fbold or heavy):
            continue
        if not bold and (fbold or heavy or "semibold" in fam.lower()):
            continue
        sc = sorted(_shape_score(t, x, path, idx, cjk) for t, x in samples)
        sc = sc[len(sc) // 2] if cjk else sc[0]  # 中文取中位數，少數幾個字切歪不影響
        if heavy:
            # 粗體和特粗只差一點點時選粗體：特粗字型較少人裝，同一段的各行也才不會一行粗一行特粗
            sc -= 0.06
        if best is None or sc > best[0]:
            best = (sc, fam, fbold)
    if best is None or best[0] < 0.2:
        return None
    return best[1], best[2], best[0]


def _ink_target(img, bg, T, x0, x1, base, size):
    """原圖上這段文字的筆畫遮罩：只留碰到字身中段的墨跡，不會把上下行或圖案一起框進來"""
    import numpy as np
    import cv2

    H, W = img.shape[:2]
    y0, y1 = base - 1.2 * size, base + 0.35 * size
    # 框放寬半個字再依筆畫中心挑：OCR 的字框邊界不準，直接裁會切到前後字的一半
    cx0, cx1 = x0, x1
    x0, x1 = x0 - 0.5 * size, x1 + 0.5 * size
    x0, x1, y0, y1 = max(int(x0), 0), min(int(x1), W), max(int(y0), 0), min(int(y1), H)
    if x1 - x0 < 4 or y1 - y0 < 4:
        return None
    ink = (np.sqrt(((img[y0:y1, x0:x1].astype(np.int32) - bg) ** 2).sum(axis=2)) > T).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(ink, connectivity=8)
    b0, b1 = base - 0.6 * size - y0, base - 0.15 * size - y0
    keep = [i for i in range(1, n) if st[i, 1] <= b1 and st[i, 1] + st[i, 3] >= b0
            and cx0 <= x0 + st[i, 0] + st[i, 2] / 2 <= cx1]
    ink = np.isin(lab, keep)
    ys, xs = np.where(ink)
    if len(xs) < 10:
        return None
    return ink[ys.min():ys.max() + 1, xs.min():xs.max() + 1]


# ---------------------------------------------------------------- 主流程
def convert_page(doc, page, slide, fonts: FontResolver, S, ox, oy, opts, warnings):
    if opts.mode == "ocr" or (opts.mode == "full" and page_is_scanned(page)):
        if get_ocr_engine() is None:
            warnings.append(f"第 {page.number + 1} 頁整頁是圖片、沒有文字；要辨識文字請先安裝："
                            "pip install rapidocr onnxruntime")
        else:
            n = convert_page_ocr(page, slide, fonts, S, ox, oy, opts, warnings)
            warnings.append(f"第 {page.number + 1} 頁沒有文字物件，已用 OCR 辨識出 {n} 行文字，請校對內容")
            return
    pr = tuple(page.rect)
    items: list[tuple[int, int, object]] = []  # (seqno, 次序, callable)
    text_mode = opts.mode == "text"

    if text_mode:
        tmp = fitz.open()
        tmp.insert_pdf(doc, from_page=page.number, to_page=page.number)
        tp = tmp[0]
        for b in tp.get_text("dict")["blocks"]:
            if b["type"] == 0:
                tp.add_redact_annot(b["bbox"])
        try:
            tp.apply_redactions(images=fitz.PDF_REDACT_IMAGE_NONE,
                                graphics=getattr(fitz, "PDF_REDACT_LINE_ART_NONE", 0),
                                text=getattr(fitz, "PDF_REDACT_TEXT_REMOVE", 0))
        except TypeError:
            tp.apply_redactions(images=fitz.PDF_REDACT_IMAGE_NONE)
        png = tp.get_pixmap(dpi=opts.dpi).tobytes("png")
        pic = slide.shapes.add_picture(io.BytesIO(png), Emu(int(ox)), Emu(int(oy)),
                                       Emu(int(page.rect.width * S)), Emu(int(page.rect.height * S)))
        name_shape(pic, "背景")
    else:
        # ---- 向量圖形與裁切
        drawings = page.get_drawings(extended=True)
        stack: list = []
        last_seq = -1
        snapshots: dict[int, list] = {}  # last_seq -> 最深的裁切堆疊（給圖片用）
        page_box = box(*pr)
        for dr in drawings:
            t = dr["type"]
            if t == "clip":
                lvl = dr.get("level", 0)
                g = contours_to_geom(path_to_contours(dr.get("items", [])), dr.get("even_odd", False))
                stack = stack[:lvl] + [g]
                prev = snapshots.get(last_seq)
                if prev is None or len(stack) >= len(prev):
                    snapshots[last_seq] = list(stack)
                continue
            if t == "group":
                continue
            seq = dr.get("seqno", last_seq + 1)
            last_seq = seq
            lvl = dr.get("level", 0)
            active = [g for g in stack[:lvl] if g is not None]
            fill = to_rgb(dr.get("fill")) if "f" in t else None
            fop = dr.get("fill_opacity", 1.0) if fill is not None else None
            stroke = to_rgb(dr.get("color")) if "s" in t else None
            sop = dr.get("stroke_opacity", 1.0) if stroke is not None else None
            if fill is not None and (fop or 0) <= 0.001:
                fill = None
            if stroke is not None and (sop or 0) <= 0.001:
                stroke = None
            if fill is None and stroke is None:
                continue
            contours = path_to_contours(dr["items"])
            if not contours:
                continue
            name = str(seq)
            if fill is not None:
                g = contours_to_geom(contours, dr.get("even_odd", False))
                if g is None:
                    continue
                g_ext = g
                for c in active:
                    if _is_rect(c):  # 矩形裁切：只取頁內效果，形狀可延伸到頁外
                        g = g.intersection(page_neutral(c, pr))
                    else:
                        g = g.intersection(c)
                    g_ext = g_ext.intersection(page_neutral(c, pr))
                if g.is_empty or g.area < 0.05:
                    continue
                if not g.intersects(page_box):
                    continue
                if isinstance(g, MultiPolygon) is False and not isinstance(g, Polygon):
                    g = unary_union([p for p in getattr(g, "geoms", []) if isinstance(p, (Polygon, MultiPolygon))])
                    if g.is_empty:
                        continue
                lw = dr.get("width") if stroke is not None else None
                items.append((seq, 0, lambda g=g, ge=g_ext, fill=fill, fop=fop, stroke=stroke, lw=lw, sop=sop, name=name:
                              add_geom_shape(slide, g, fill, fop, stroke, lw, sop, S, ox, oy, name, pr, ge)))
            else:
                closed = bool(dr.get("closePath")) or (len(contours) == 1 and len(contours[0]) > 2 and
                                                       math.dist(contours[0][0], contours[0][-1]) < 0.01)
                if closed and len(contours) == 1:
                    g = contours_to_geom(contours, False)
                    if g is not None and recognize(g):
                        items.append((seq, 0, lambda g=g, stroke=stroke, w=dr.get("width") or 1, sop=sop, name=name:
                                      add_geom_shape(slide, g, None, None, stroke, w, sop, S, ox, oy, name)))
                        continue
                items.append((seq, 0, lambda c=contours, cl=closed, stroke=stroke, w=dr.get("width") or 1, sop=sop, name=name:
                              add_stroke_path(slide, c, cl, stroke, w, sop, S, ox, oy, name)))

        # ---- 圖片
        log = page.get_bboxlog()
        img_seqs = [i for i, (kind, _) in enumerate(log) if kind == "fill-image"]
        infos = page.get_image_info(xrefs=True)
        for n, info in enumerate(infos):
            xref = info.get("xref", 0)
            bb = info["bbox"]
            seq = img_seqs[n] if n < len(img_seqs) else 10**6 + n
            if not xref:
                warnings.append(f"第 {page.number + 1} 頁有內嵌圖片無法取出，略過")
                continue
            tr = info.get("transform", (1, 0, 0, 1, 0, 0))
            if abs(tr[1]) > 1e-3 or abs(tr[2]) > 1e-3:
                warnings.append(f"第 {page.number + 1} 頁有旋轉的圖片，已放成未旋轉")
            prior = [s for s in snapshots if s < seq]
            clip = None
            if prior:
                st = [g for g in snapshots[max(prior)] if g is not None]
                for c in st:
                    c = page_neutral(c, pr)
                    clip = c if clip is None else clip.intersection(c)
                if clip is not None:
                    full = box(*bb)
                    vis = full.intersection(clip)
                    if vis.is_empty or vis.area / full.area > 0.995:
                        clip = None
                    else:
                        clip = vis
            flip_h, flip_v = tr[0] < 0, tr[3] < 0

            def add_img(xref=xref, bb=bb, clip=clip, fh=flip_h, fv=flip_v, n=n):
                data, _ = image_bytes_with_clip(doc, xref, bb, clip)
                if fh or fv:
                    im = Image.open(io.BytesIO(data))
                    if fh:
                        im = im.transpose(Image.FLIP_LEFT_RIGHT)
                    if fv:
                        im = im.transpose(Image.FLIP_TOP_BOTTOM)
                    b = io.BytesIO()
                    im.save(b, "PNG")
                    data = b.getvalue()
                pic = slide.shapes.add_picture(io.BytesIO(data), Emu(int(ox + bb[0] * S)), Emu(int(oy + bb[1] * S)),
                                               Emu(int((bb[2] - bb[0]) * S)), Emu(int((bb[3] - bb[1]) * S)))
                name_shape(pic, f"圖片 {n + 1}")
            items.append((seq, 1, add_img))

    # ---- 文字
    lines = extract_lines(page)
    for blk in group_blocks(lines):
        seq = min(l.seq for l in blk.lines)
        items.append((seq if not text_mode else 10**7 + seq, 2,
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
    ap.add_argument("--mode", choices=["full", "text", "ocr"], default="full",
                    help="full：形狀、圖片、文字全部可編輯（預設；整頁是圖片時自動改用 OCR）；"
                         "text：背景轉成圖片，只有文字可編輯；ocr：強制用 OCR 辨識文字")
    ap.add_argument("--font", help="所有文字強制使用這個字型")
    ap.add_argument("--map", action="append", default=[], metavar="原字型=新字型",
                    help="指定字型替換，可重複，例如 --map \"Noto Sans TC=微軟正黑體\"")
    ap.add_argument("--cjk-fallback", default="Microsoft JhengHei",
                    help="中日韓文字的備用字型（原字型沒安裝時使用，預設 Microsoft JhengHei）")
    ap.add_argument("--latin-fallback", default="Arial", help="英文字的備用字型（預設 Arial）")
    ap.add_argument("--dpi", type=int, default=200, help="text / ocr 模式背景圖解析度（預設 200）")
    ap.add_argument("--no-split", action="store_true",
                    help="OCR 模式不拆圖層，背景保持一整張圖片")
    ap.add_argument("--ocr-min-score", type=float, default=0.85,
                    help="OCR 信心度門檻，低於這個值的文字不轉（預設 0.85）")
    ap.add_argument("--ocr-logo-text", action="store_true",
                    help="OCR 模式下，找不到相近字型的單字（多半是標誌）也轉成文字，不保留原圖")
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
    for pno in pages:  # 先記下哪些字型寫過中文，決定備用字型時整個字型一致
        for t in doc[pno].get_texttrace():
            fonts.note_cjk(family_from_psname(t["font"])[0], "".join(chr(c[0]) for c in t["chars"] if c[0] > 0))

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
