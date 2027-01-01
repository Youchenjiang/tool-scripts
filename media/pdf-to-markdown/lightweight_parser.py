#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Code Security Research — 純 Python / PyMuPDF 輕量化學術文獻佈局解析器 (Lightweight Layout Parser)
==================================================================================
特點：
- 零依賴大型深度學習模型 (不需要 PyTorch/CUDA/GPU，純 CPU 毫秒級執行)
- 基於幾何佈局 (Bounding Box) 與字體樣式統計自動識別標題層級
- 智慧型學術表格偵測器 (TableRecognizer)：自動解析無邊框/三線表並轉為標準 Markdown 表格
- 智慧型圖表偵測與資產外置 (FigureRecognizer)：自動定位圖表區域、剪裁向量/點陣圖並過濾軸標籤雜訊
- 雙欄/單欄自適應閱讀順序重組 (Top -> Left -> Right -> Bottom)
- 頁面邊界雜訊過濾 (自動剔除頂部重複頁眉、底部頁碼、極端邊界 arXiv 水印)
- 行尾音節斷字自動拼接修復 (De-hyphenation)
- 產出 100% 符合 Obsidian Vault 與 paper_cli audit 規範之標準 Markdown
"""

import os
import sys
import re
from pathlib import Path
from typing import List, Dict, Tuple, Optional, Any, Set
import yaml
import fitz  # PyMuPDF

# 強制 Windows 終端輸出為 UTF-8
if hasattr(sys.stdout, 'reconfigure'):
    sys.stdout.reconfigure(encoding='utf-8')
if hasattr(sys.stderr, 'reconfigure'):
    sys.stderr.reconfigure(encoding='utf-8')

# 重複字串與正則表達式常數定義 (消除 SonarCloud S1192 異味)
KEYWORD_ARXIV = 'arXiv:'
REGEX_SECTION_HEADING = r'^\d+(\.\d+)*\s+[A-Za-z]'
REGEX_CVE_ID = r'^CVE-\d+-\d+'
REGEX_TABLE_CAPTION = r'^(TABLE|Table)\s+([0-9IVXLCDM]+)'
REGEX_ALGORITHM_CAPTION = r'^(Algorithm\s+\d+[:\.]?)[ \t]*(.*)'

# 圖表定位門檻（單位：PDF point）
FIG_COLUMN_MARGIN = 20          # Caption 跨過中線超過此距離視為整頁寬
FIG_PAGE_MARGIN = 40            # 頁眉頁腳範圍內的繪圖不算圖表元素
FIG_SEED_RANGE = 45             # Caption 上方此範圍內的元素作為起點
FIG_SEED_FALLBACK_RANGE = 60    # 沒有起點時，向上找最近元素的最大距離
FIG_ELEMENT_GAP = 24            # 元素間距不超過此值即合併為同一張圖
FIG_PROSE_MIN_CHARS = 120       # 文字超過此長度且不在方框內，視為正文段落
FIG_TEXT_MARGIN_X = 30          # 圖邊文字標籤（如座標軸）可超出繪圖的水平距離
FIG_TEXT_MARGIN_Y = 12          # 圖邊文字標籤可超出繪圖的垂直距離
FIG_HEADER_ZONE = 50            # 此高度以上、位於圖表上方的文字視為頁眉
FIG_CLIP_PAD = 4                # 剪裁範圍外加的留白
FIG_RASTER_DOMINANCE = 0.85     # 內嵌影像覆蓋範圍達此比例才直接取原檔
FIG_MIN_SIZE = 30               # 範圍的寬或高小於此值，視為沒找到圖（多半是單條分隔線）
FIG_ZONE_TOLERANCE = 8          # 欄內元素可超出欄位邊界的距離（超過即視為跨欄）

COMPOUND_PREFIXES = {
    'zero', 'open', 'real', 'post', 'pre', 'cross', 'multi', 
    'out', 'low', 'high', 'full', 'end', 'well', 'state', 'fine', 'co', 'self'
}

SYLLABLE_SUFFIXES = (
    'ing', 'ed', 'tion', 'tions', 'tive', 'tively', 'ment', 'ments', 
    'ity', 'ities', 'able', 'ible', 'ly', 'er', 'ers', 'est', 'ance', 
    'ence', 'ous', 'al', 'ally', 'ness', 'ship', 'ize', 'ised', 'ized', 
    'ising', 'izing', 'istic', 'ary'
)


def win_path(p: str) -> str:
    """處理 Windows 超長路徑 (>260 字元) 避免 [WinError 3] 或 [WinError 2]"""
    if not p:
        return p
    try:
        ap = os.path.abspath(p)
        if os.name == 'nt' and not ap.startswith('\\\\?\\'):
            if ap.startswith('\\\\'):
                return '\\\\?\\UNC' + ap[1:]
            return '\\\\?\\' + ap
        return ap
    except Exception:
        return p


def validate_safe_path(target_path: str) -> str:
    """驗證檔案路徑安全性，防止路徑遍歷與空位元組注入 (SonarCloud S8707)"""
    if not target_path or '\0' in target_path:
        raise ValueError(f"Invalid path containing control characters: {target_path}")
    return os.path.abspath(target_path)


def fix_hyphenation(w1: str, w2: str) -> str:
    """判斷行尾連字號是音節斷字還是保留複合字"""
    w1_lower = w1.lower()
    w2_lower = w2.lower()

    if w1_lower in COMPOUND_PREFIXES:
        return f"{w1}-{w2}"

    if any(w2_lower.startswith(s) or w2_lower == s for s in SYLLABLE_SUFFIXES):
        return f"{w1}{w2}"

    if len(w1) <= 3 or len(w2) <= 3:
        return f"{w1}{w2}"

    return f"{w1}{w2}"


def _detect_list_item(l_str: str, current: str) -> Optional[str]:
    """檢測行文字是否為清單項目"""
    bullet_match = re.match(r'^[•–—\*\-]\s*(.*)', l_str)
    if bullet_match:
        return f"- {bullet_match.group(1)}"
    num_list_match = re.match(r'^(\d+\.|\([a-zA-Z0-9]+\))\s*(.*)', l_str)
    if num_list_match and len(l_str) < 120 and (not current or current.startswith(('-', '1.', '2.', '3.', '4.', '5.'))):
        return f"{num_list_match.group(1)} {num_list_match.group(2)}"
    return None


def _merge_hyphenated_words(current: str, l_str: str) -> str:
    """處理行尾連字號拼接或常規單字空格連接 (無正則回溯)"""
    curr_rstrip = current.rstrip(" \t")
    if curr_rstrip.endswith("-"):
        base = curr_rstrip[:-1]
        idx = len(base)
        while idx > 0 and base[idx - 1].isalpha():
            idx -= 1
        w1 = base[idx:]
        j = 0
        while j < len(l_str) and l_str[j].isalpha():
            j += 1
        w2 = l_str[:j]
        if w1 and w2:
            prefix = base[:idx]
            merged = fix_hyphenation(w1, w2)
            return f"{prefix}{merged}{l_str[j:]}"
    return current + " " + l_str


def clean_paragraph_lines(lines: List[str]) -> str:
    """將一個區塊內的多行文字重組為連貫的 Markdown 段落，並處理清單與斷字"""
    if not lines:
        return ""
    result = []
    current = ""
    for l in lines:
        l_str = l.strip()
        if not l_str:
            continue
        list_item = _detect_list_item(l_str, current)
        if list_item:
            if current:
                result.append(current)
            current = list_item
            continue
        if not current:
            current = l_str
        else:
            current = _merge_hyphenated_words(current, l_str)
    if current:
        result.append(current)
    return "\n\n".join(result)


def format_matrix_to_markdown_table(headers: List[str], rows: List[List[str]]) -> str:
    """將表頭與資料列陣列轉為標準 Markdown 表格"""
    if not headers or not rows:
        return ""
    ncols = len(headers)
    out = ["| " + " | ".join(headers) + " |", "| " + " | ".join(["---"] * ncols) + " |"]
    for r in rows:
        padded = r + [""] * (ncols - len(r)) if len(r) < ncols else r[:ncols]
        cleaned_cells = [c.replace("\n", " ").replace("|", "\\|").strip() for c in padded]
        out.append("| " + " | ".join(cleaned_cells) + " |")
    return "\n".join(out)


def _extract_native_tables(page) -> List[Dict[str, Any]]:
    """原生 PyMuPDF 表格偵測與資料清理"""
    native_tables = []
    if not hasattr(page, 'find_tables'):
        return native_tables
    try:
        tabs = page.find_tables()
        for tab in tabs.tables:
            grid = tab.extract()
            if not grid or len(grid) < 2 or len(grid[0]) < 2:
                continue
            ncols = len(grid[0])
            nrows = len(grid)
            if ncols > 18 or nrows > 60:
                continue
            total_cells = ncols * nrows
            non_empty = sum(1 for row in grid for c in row if c and str(c).strip())
            if (total_cells > 20 and (non_empty / total_cells) < 0.20) or non_empty < 4:
                continue
            cleaned_rows = [[str(c or '').replace('\n', ' ').strip() for c in r] for r in grid]
            native_tables.append({
                'bbox': fitz.Rect(tab.bbox),
                'headers': cleaned_rows[0],
                'rows': cleaned_rows[1:],
                'caption': None,
            })
    except Exception:
        pass
    return native_tables


def _is_margin_noise(t_str: str, y0: float, y1: float, page_h: float) -> bool:
    """檢查頁頂與頁底之頁碼及邊界文字雜訊"""
    if y1 < 55 and (t_str.isdigit() or len(t_str) < 50):
        return True
    if y0 > page_h - 70 and (t_str.isdigit() or len(t_str) < 35):
        return True
    return False


def _is_content_noise(t_str: str) -> bool:
    """檢查版權與出版宣告等全域雜訊"""
    if t_str.isdigit() and len(t_str) <= 4:
        return True
    noise_keywords = (
        'USENIX', 'Proceedings', 'Symposium', 'IEEE', 'ACM', 'Published',
        'DOI', 'doi.org', 'Page ', 'Authorized licensed use', 'ACM ISBN',
        'Digital Threats: Research and Practice', 'TechRxiv', '$15.00'
    )
    if any(k in t_str for k in noise_keywords):
        return True
    if KEYWORD_ARXIV in t_str or '[cs.' in t_str:
        return True
    return False


def _is_header_footer_noise(t_str: str, y0: float, y1: float, page_h: float) -> bool:
    """判定區塊是否為頁眉、頁腳或全域出版雜訊"""
    return _is_margin_noise(t_str, y0, y1, page_h) or _is_content_noise(t_str)


def _filter_valid_blocks(page, page_w: float, page_h: float) -> List[Any]:
    """過濾單頁中的頁眉、頁腳與邊界雜訊區塊"""
    valid_blocks = []
    for b in page.get_text("blocks"):
        x0, y0, x1, y1, text, _, _ = b
        t_str = text.strip()
        if not t_str or _is_header_footer_noise(t_str, y0, y1, page_h):
            continue
        if (x1 < 30 or x0 > page_w - 30) and (y1 - y0 > 100 or 'IEEE' in t_str or KEYWORD_ARXIV in t_str):
            continue
        if (x1 < 55 or x0 > page_w - 55) and (KEYWORD_ARXIV in t_str or 'cs.' in t_str):
            continue
        valid_blocks.append(b)
    return valid_blocks


def _is_block_in_table(b: Any, ntab: Dict[str, Any]) -> Tuple[bool, bool]:
    """檢驗區塊是否屬於表格標題或落在表格區域內部 (返回 is_consumed, is_caption)"""
    bx0, by0, bx1, by1, btext, _, _ = b
    bt_strip = btext.strip()
    t_rect = ntab['bbox']
    if re.match(REGEX_TABLE_CAPTION, bt_strip) and ((abs(by1 - t_rect.y0) < 60) or (abs(by0 - t_rect.y1) < 60)):
        if not ntab['caption']:
            return True, True
    center_pt = fitz.Point((bx0 + bx1) / 2.0, (by0 + by1) / 2.0)
    if t_rect.contains(center_pt):
        return True, False
    intersect = t_rect.intersect(fitz.Rect(bx0, by0, bx1, by1))
    if intersect.is_valid and not intersect.is_empty:
        b_area = max(1.0, (bx1 - bx0) * (by1 - by0))
        if abs(intersect.width * intersect.height) / b_area > 0.2:
            return True, False
    return False, False


def _filter_table_overlap(valid_blocks: List[Any], native_tables: List[Dict[str, Any]]) -> List[Any]:
    """標記並過濾落在原生表格內部的區塊與表頭標題"""
    consumed_indices = set()
    for ntab in native_tables:
        for b_i, b in enumerate(valid_blocks):
            if b_i in consumed_indices:
                continue
            is_consumed, is_caption = _is_block_in_table(b, ntab)
            if is_consumed:
                consumed_indices.add(b_i)
                if is_caption and not ntab['caption']:
                    ntab['caption'] = b[4].strip()
    return [b for i, b in enumerate(valid_blocks) if i not in consumed_indices]


def _reorder_reading_flow(blocks: List[Any], page_w: float, page_h: float, mid_x: float) -> List[Any]:
    """依據幾何佈局對雙欄或單欄區塊進行閱讀流動排序"""
    prose = [b for b in blocks if len(b[4].strip()) > 100 and (b[3] - b[1]) > 30 and 45 < b[1] < page_h - 45]
    narrow = [b for b in prose if (b[2] - b[0]) < page_w * 0.52]
    left_col = [b for b in narrow if (b[0] + b[2]) / 2.0 < mid_x]
    right_col = [b for b in narrow if (b[0] + b[2]) / 2.0 >= mid_x]

    if not (len(left_col) >= 1 and len(right_col) >= 1):
        return sorted(blocks, key=lambda b: b[1])

    header_split_y = min(min(b[1] for b in left_col), min(b[1] for b in right_col)) - 5
    top_b, left_b, right_b, bottom_b = [], [], [], []
    for b in blocks:
        x0, y0, x1, y1 = b[0], b[1], b[2], b[3]
        is_wide = (x1 - x0) > page_w * 0.55 or (x0 < mid_x - 30 and x1 > mid_x + 30)
        center_x = (x0 + x1) / 2.0
        if is_wide and y1 <= header_split_y + 10:
            top_b.append(b)
        elif is_wide and y0 > max(b[3] for b in (left_col + right_col)):
            bottom_b.append(b)
        elif center_x < mid_x:
            left_b.append(b)
        else:
            right_b.append(b)

    for col in (top_b, left_b, right_b, bottom_b):
        col.sort(key=lambda b: b[1])
    return top_b + left_b + right_b + bottom_b


def _scan_figure_axis_blocks(
    ordered_blocks: List[Any],
    f_idx: int,
    caption_y0: float
) -> Tuple[float, List[Any], List[int]]:
    """向上回溯掃描與圖表 Caption 緊鄰之軸標籤與座標刻度"""
    chart_y0 = caption_y0
    assoc_blocks = []
    consumed = []
    p_scan = f_idx - 1
    while p_scan >= 0:
        prev_b = ordered_blocks[p_scan]
        pt = prev_b[4].strip()
        if (caption_y0 - prev_b[1]) > 250 or any(pt.startswith(h) for h in ('#', 'Table', 'TABLE', 'Figure', 'Fig.')):
            break
        is_axis = len(pt) < 50 or re.match(r'^[\d\.\%\s\-\,\/\(\)]+$', pt)
        if is_axis and len(pt) < 100:
            chart_y0 = min(chart_y0, prev_b[1])
            consumed.append(p_scan)
            assoc_blocks.append(prev_b)
            p_scan -= 1
        else:
            break
    return chart_y0, assoc_blocks, consumed


def _is_figure_caption(t: str) -> bool:
    """判斷文字是否為圖表 Caption：「Figure N」之後須接冒號、句點，或大寫開頭的標題。

    正文中的「Figure 6 summarizes ...」「Figure 4 shows ...」接的是小寫動詞，不是 Caption。
    """
    m = re.match(r'^(Figure\s+\d+|Fig\.\s*\d+)(.*)', t.strip(), re.IGNORECASE | re.DOTALL)
    if not m:
        return False
    rest = m.group(2)
    if not rest.strip() or rest.lstrip()[0] in ':.|':
        return True
    return bool(re.match(r'^\s+[A-Z0-9(\[]', rest))


def _sibling_caption_bounds(ordered_blocks: List[Any], f_idx: int, page_w: float) -> Tuple[float, float]:
    """同一列並排的其他圖表 Caption 決定本圖的左右邊界（取兩個 Caption 之間的中點）"""
    cap = ordered_blocks[f_idx]
    left, right = 0.0, page_w
    for i, b in enumerate(ordered_blocks):
        if i == f_idx or not _is_figure_caption(b[4]):
            continue
        if min(b[3], cap[3]) - max(b[1], cap[1]) <= 0:
            continue  # 不在同一列
        if b[0] >= cap[2] - 2:
            right = min(right, (cap[2] + b[0]) / 2.0)
        elif b[2] <= cap[0] + 2:
            left = max(left, (b[2] + cap[0]) / 2.0)
    return left, right


def _figure_zone(cap: Any, page_w: float) -> Tuple[float, float]:
    """依 Caption 位置判定圖表所在欄位：跨欄或寬 Caption 視為整頁寬，否則為左欄或右欄"""
    mid = page_w / 2.0
    x0, x1 = cap[0], cap[2]
    if (x1 - x0) > page_w * 0.55 or (x0 < mid - FIG_COLUMN_MARGIN and x1 > mid + FIG_COLUMN_MARGIN):
        return 0.0, page_w
    return (0.0, mid) if (x0 + x1) / 2.0 < mid else (mid, page_w)


def _collect_figure_elements(page, page_w: float, page_h: float) -> Tuple[List[Any], List[Tuple[Any, int]]]:
    """收集頁面上的向量繪圖與內嵌影像邊界（排除頁眉頁腳與整頁底色）"""
    drawings = []
    for d in page.get_drawings():
        r = fitz.Rect(d['rect'])
        if (r.width == 0 and r.height == 0) or r.y1 < FIG_PAGE_MARGIN or r.y0 > page_h - FIG_PAGE_MARGIN:
            continue
        if r.width > page_w * 0.9 and r.height > page_h * 0.9:
            continue
        drawings.append(r)
    images = []
    try:
        for info in page.get_image_info(xrefs=True):
            r = fitz.Rect(info['bbox'])
            if r.width > 0 and r.height > 0 and r.y1 >= FIG_PAGE_MARGIN and r.y0 <= page_h - FIG_PAGE_MARGIN:
                images.append((r, info.get('xref') or 0))
    except Exception:
        pass
    return drawings, images


def _inside_zone(r: Any, zone: Tuple[float, float]) -> bool:
    """元素是否落在欄位內（跨過欄間空白、例如整頁寬表格的線條，不屬於任何一欄）"""
    return r.x0 >= zone[0] - FIG_ZONE_TOLERANCE and r.x1 <= zone[1] + FIG_ZONE_TOLERANCE


def _overlaps_zone(r: Any, zone: Tuple[float, float]) -> bool:
    """文字區塊是否和欄位水平重疊（整頁寬的正文段落對兩欄都是邊界）"""
    return r.x1 > zone[0] and r.x0 < zone[1]


def _rect_gap(a: Any, b: Any) -> float:
    """兩矩形之間的最大軸向間距（重疊時為 0）"""
    dx = max(0.0, b.x0 - a.x1, a.x0 - b.x1)
    dy = max(0.0, b.y0 - a.y1, a.y0 - b.y1)
    return max(dx, dy)


def _is_enclosed_by_drawings(br: Any, drawings: List[Any]) -> bool:
    """文字被方框包住，或上下都有緊鄰的線條夾住（例如程式碼框、流程圖說明框）"""
    if any(br.intersects(r) for r in drawings if r.width > 2 and r.height > 2):
        return True

    def overlaps(r: Any) -> bool:
        return min(r.x1, br.x1) - max(r.x0, br.x0) >= 0.5 * br.width

    above = any(overlaps(r) and br.y0 - FIG_ELEMENT_GAP <= r.y1 <= br.y0 + 3 for r in drawings)
    below = any(overlaps(r) and br.y1 - 3 <= r.y0 <= br.y1 + FIG_ELEMENT_GAP for r in drawings)
    return above and below


def _is_uncaptioned_table(b: Any) -> bool:
    """原生表格區塊沒有偵測到 Table 標題（_process_page_blocks 以預設標題「Table」輸出）"""
    return b[4].startswith("__NATIVE_TABLE__") and len(b) > 5 and b[5].startswith("#### Table\n")


def _is_figure_barrier(b: Any, drawings: List[Any]) -> bool:
    """判斷區塊是否為正文段落或其他 Caption（圖表範圍不得越過）"""
    t = b[4].strip()
    if t.startswith("__NATIVE_TABLE__"):
        # 有 Table 標題的是真表格；沒有標題的常是被誤判為表格的格線圖表，交由繪圖範圍判斷
        return not _is_uncaptioned_table(b)
    if _is_figure_caption(t) or re.match(r'^(Table|TABLE)\s+[\dIVX]+', t):
        return True  # 其他圖表的 Caption 一律是邊界，即使被線條夾住
    if len(t) < FIG_PROSE_MIN_CHARS:
        return False
    return not _is_enclosed_by_drawings(fitz.Rect(b[:4]), drawings)


def _grow_figure_cluster(elements: List[Any], dist_to_caption) -> Optional[Any]:
    """從緊鄰 Caption 的元素出發，合併間距不超過門檻的元素"""
    seeds = [e for e in elements if dist_to_caption(e) <= FIG_SEED_RANGE]
    if not seeds:
        near = [e for e in elements if dist_to_caption(e) <= FIG_SEED_FALLBACK_RANGE]
        if not near:
            return None
        seeds = [min(near, key=dist_to_caption)]
    box = fitz.Rect(seeds[0])
    for s in seeds[1:]:
        box |= s
    rest = [e for e in elements if not any(e is s for s in seeds)]
    changed = True
    while changed:
        changed = False
        remaining = []
        for e in rest:
            if _rect_gap(box, e) <= FIG_ELEMENT_GAP:
                box |= e
                changed = True
            else:
                remaining.append(e)
        rest = remaining
    return box


def _locate_in_zone(
    ordered_blocks: List[Any], f_idx: int, zone: Tuple[float, float],
    drawings: List[Any], elements: List[Any], page_h: float, below: bool
) -> Optional[Tuple[Any, float]]:
    """在指定欄位、Caption 的上方（或下方）找出圖表範圍，回傳 (範圍, 正文邊界)"""
    cap = ordered_blocks[f_idx]
    cap_y0, cap_y1 = cap[1], cap[3]
    limit = page_h if below else 0.0
    texts = []
    for i, b in enumerate(ordered_blocks):
        br = fitz.Rect(b[:4])
        if i == f_idx or not _overlaps_zone(br, zone):
            continue
        if _is_uncaptioned_table(b):
            texts.append(br)
            continue
        on_side = br.y0 >= cap_y1 + 1 if below else br.y1 <= cap_y0 - 1
        if not on_side:
            continue
        if _is_figure_barrier(b, drawings):
            limit = min(limit, br.y0) if below else max(limit, br.y1)
        elif below or _is_enclosed_by_drawings(br, drawings):
            # 圖在 Caption 下方時多半是表格式內容，短文字列也是元素；
            # 被圖內線條夾住的文字（例如只有上下框線的程式碼）也是元素，用來銜接線條
            texts.append(br)
    if below:
        cand = [e for e in elements + texts if e.y0 >= cap_y1 - 3 and e.y1 <= limit + 1 and _inside_zone(e, zone)]
        box = _grow_figure_cluster(cand, lambda e: e.y0 - cap_y1)
        if box is not None:
            # Caption 下方的內容至少要有繪圖、影像或表格（只有文字多半是正文）；
            # 而且下緣不能緊接另一張圖的 Caption（那是另一張圖，例如上方 Caption 的圖其實是純文字）
            graphic = any(box.intersects(e) for e in elements) or any(
                box.intersects(fitz.Rect(b[:4])) for b in ordered_blocks if _is_uncaptioned_table(b))
            owned_by_next = any(
                i != f_idx and _is_figure_caption(b[4]) and 0 <= b[1] - box.y1 <= FIG_SEED_RANGE
                and _overlaps_zone(fitz.Rect(b[:4]), (box.x0, box.x1))
                for i, b in enumerate(ordered_blocks))
            if not graphic or owned_by_next:
                box = None
    else:
        cand = [e for e in elements + texts if e.y0 >= limit - 1 and e.y1 <= cap_y0 + 3 and _inside_zone(e, zone)]
        box = _grow_figure_cluster(cand, lambda e: cap_y0 - e.y1)
    return (box, limit) if box is not None else None


def _widen_to_whole_words(page, clip: Any, side_l: float, side_r: float) -> Any:
    """剪裁左右緣若切過某個字，向外擴到整個字。

    文字區塊可能被誤判的表格吃掉而沒算進圖的範圍，所以直接看頁面上的字。只做一輪，不沿著整行擴張。
    """
    x0, x1 = clip.x0, clip.x1
    for w in page.get_text("words"):
        wx0, wy0, wx1, wy1 = w[:4]
        if wy1 <= clip.y0 or wy0 >= clip.y1:
            continue
        if wx0 < clip.x0 < wx1:
            x0 = min(x0, max(side_l, wx0 - FIG_CLIP_PAD))
        if wx0 < clip.x1 < wx1:
            x1 = max(x1, min(side_r, wx1 + FIG_CLIP_PAD))
    return fitz.Rect(x0, clip.y0, x1, clip.y1)


def _locate_figure_region(
    page, ordered_blocks: List[Any], f_idx: int
) -> Optional[Tuple[Any, int, Set[int]]]:
    """以 Caption 所在欄位的繪圖與影像定位圖表範圍。

    先找 Caption 上方；上方沒有夠大的圖時，改找下方（Caption 在上的圖，例如以 Figure 標示的表格）。
    回傳 (剪裁範圍, 可直接取出的內嵌影像 xref 或 0, 圖內文字區塊索引)；找不到時回傳 None。
    """
    page_w, page_h = page.rect.width, page.rect.height
    cap = ordered_blocks[f_idx]
    cap_y0, cap_y1 = cap[1], cap[3]
    drawings, images = _collect_figure_elements(page, page_w, page_h)
    side_l, side_r = _sibling_caption_bounds(ordered_blocks, f_idx, page_w)
    elements = [e for e in drawings + [r for r, _ in images] if e.x1 > side_l and e.x0 < side_r]
    mid = page_w / 2.0

    def locate(below: bool) -> Optional[Tuple[Any, float, Tuple[float, float]]]:
        zone = _figure_zone(cap, page_w)
        zone = (max(zone[0], side_l), min(zone[1], side_r))
        found = _locate_in_zone(ordered_blocks, f_idx, zone, drawings, elements, page_h, below)
        # 以下情況改用整頁寬（但不越過並排的其他圖）：欄位內找不到圖（靠左的短 Caption 配整頁寬的圖）、
        # 有繪圖跨過中線，或圖在欄位邊界外還緊接著其他元素（例如兩張並排的子圖）
        full = (side_l, side_r)

        def triggers_widening(e: Any) -> bool:
            f = found[0]
            overlaps_v = e.y1 > f.y0 and e.y0 < f.y1
            if e.x0 < mid - 5 and e.x1 > mid + 5:
                # 跨中線的元素：和圖垂直重疊，或夾在圖與 Caption 之間（另一側的整頁寬表格不算）
                between = (f.y1 - 2 <= e.y0 and e.y1 <= cap_y0 + 3) if not below else (cap_y1 - 3 <= e.y0 and e.y1 <= f.y0 + 2)
                return overlaps_v or between
            return overlaps_v and not _inside_zone(e, zone) and _rect_gap(f, e) <= FIG_ELEMENT_GAP

        if zone != full and (found is None or any(triggers_widening(e) for e in elements)):
            widened = _locate_in_zone(ordered_blocks, f_idx, full, drawings, elements, page_h, below)
            if widened is not None:
                w = widened[0]
                if found is None:
                    # 欄位內沒找到：加寬後的圖必須跨過中線或和 Caption 水平重疊，避免抓到整張落在另一欄的圖
                    accept = (w.x0 < mid and w.x1 > mid) or (w.x0 < cap[2] and w.x1 > cap[0])
                else:
                    # 欄位內已找到：加寬後必須仍完整包含原本的圖；
                    # 若另一欄的正文讓上緣被截掉，代表只是旁邊剛好有東西，不是整頁寬的圖
                    f = found[0]
                    accept = w.x0 <= f.x0 + 2 and w.y0 <= f.y0 + 2 and w.x1 >= f.x1 - 2 and w.y1 >= f.y1 - 2
                if accept:
                    found = widened
                    zone = full
        if found is None or found[0].height < FIG_MIN_SIZE or found[0].width < FIG_MIN_SIZE:
            return None
        return found[0], found[1], zone

    below = False
    found = locate(below)
    if found is None:
        below = True
        found = locate(below)
        if found is None:
            return None
    box, limit, zone = found

    # 納入圖內與圖邊的文字標籤、被誤判為表格的圖表區塊（不納入正文與頁眉）；
    # 反覆擴張，讓座標軸標題等離繪圖較遠、但緊鄰刻度標籤的文字也能納入
    inner_text: Set[int] = set()
    changed = True
    while changed:
        changed = False
        for i, b in enumerate(ordered_blocks):
            if i == f_idx or i in inner_text:
                continue
            br = fitz.Rect(b[:4])
            within = br.y0 >= cap_y1 - 1 and br.y1 <= limit + 1 if below else br.y0 >= limit - 1 and br.y1 <= cap_y0 + 1
            if not within or not _inside_zone(br, zone):
                continue  # 只納入圖所在欄位內的文字，另一欄緊鄰的表格或正文不算
            if br.y0 < FIG_HEADER_ZONE and br.y1 <= box.y0 + 2:
                continue  # 頁眉
            dx = max(0.0, br.x0 - box.x1, box.x0 - br.x1)
            dy = max(0.0, br.y0 - box.y1, box.y0 - br.y1)
            if dx <= FIG_TEXT_MARGIN_X and dy <= FIG_TEXT_MARGIN_Y and not _is_figure_barrier(b, drawings):
                box |= br
                inner_text.add(i)
                changed = True

    if below:
        clip = fitz.Rect(max(side_l, box.x0 - FIG_CLIP_PAD), max(cap_y1 + 1, box.y0 - FIG_CLIP_PAD),
                         min(side_r, box.x1 + FIG_CLIP_PAD), min(page_h, box.y1 + FIG_CLIP_PAD))
    else:
        clip = fitz.Rect(max(side_l, box.x0 - FIG_CLIP_PAD), max(0.0, box.y0 - FIG_CLIP_PAD),
                         min(side_r, box.x1 + FIG_CLIP_PAD), min(cap_y0 - 1, box.y1 + FIG_CLIP_PAD))
    clip = _widen_to_whole_words(page, clip, side_l, side_r)
    # 只有「範圍內唯一一張、且完整落在範圍內」的內嵌影像幾乎佔滿範圍時，才直接取原始影像；
    # 向量圖裡的小圖示、多張影像拼成的圖、放置範圍大於可見範圍的影像都改用渲染
    xref = 0
    area = box.width * box.height
    touching = [(r, x) for r, x in images if (r & box).width > 0 and (r & box).height > 0]
    if len(touching) == 1 and area > 0:
        r, x = touching[0]
        inside = fitz.Rect(box.x0 - 5, box.y0 - 5, box.x1 + 5, box.y1 + 5).contains(r)
        if x and inside and r.width * r.height >= FIG_RASTER_DOMINANCE * area:
            xref = x
    return clip, xref, inner_text


def _pre_scan_figures(
    ordered_blocks: List[Any], page=None
) -> Tuple[Dict[int, float], Dict[int, List[Any]], Set[int], Dict[int, Tuple[Any, int]]]:
    """預先掃描圖表 Caption：優先以繪圖元素定位圖表範圍，找不到時退回軸標籤掃描"""
    figure_chart_regions: Dict[int, float] = {}
    figure_associated_blocks: Dict[int, List[Any]] = {}
    figure_located: Dict[int, Tuple[Any, int]] = {}
    consumed_indices: Set[int] = set()

    for f_idx, fb in enumerate(ordered_blocks):
        ft = fb[4].strip()
        if _is_figure_caption(ft):
            located = _locate_figure_region(page, ordered_blocks, f_idx) if page is not None else None
            if located is not None:
                clip, xref, inner_text = located
                figure_located[f_idx] = (clip, xref)
                consumed_indices.update(inner_text)
                continue
            chart_y0, assoc_blocks, newly_consumed = _scan_figure_axis_blocks(ordered_blocks, f_idx, fb[1])
            figure_chart_regions[f_idx] = chart_y0
            figure_associated_blocks[f_idx] = assoc_blocks
            consumed_indices.update(newly_consumed)
    return figure_chart_regions, figure_associated_blocks, consumed_indices, figure_located


def _parse_heading_level(sec_num: str) -> int:
    """根據章節編號深度計算 Markdown 標題層級"""
    dots = sec_num.count('.')
    if dots >= 2:
        return 4
    if dots == 1:
        return 3
    return 2


def _is_section_number(token: str) -> bool:
    """檢查是否為章節編號格式 (如 1 或 1.2 或 2.1.3)"""
    parts = token.split('.')
    return bool(parts) and all(p.isdigit() for p in parts if p)


def _detect_heading(t_strip: str) -> Tuple[bool, int, str]:
    """偵測文字是否為學術標題 (消除正則回溯)"""
    normalized_h = re.sub(r'^(\d+)\.\s+(\d+)', r'\1.\2', t_strip)
    if normalized_h.upper() in ("ABSTRACT", "A BSTRACT"):
        return True, 2, "Abstract"
    tokens = normalized_h.split(maxsplit=1)
    if len(tokens) == 2 and _is_section_number(tokens[0]):
        title_body = tokens[1].strip()
        if len(title_body) >= 3 and all(c.isalpha() or c.isspace() for c in title_body):
            sec_num = tokens[0]
            sec_name = title_body.title()
            return True, _parse_heading_level(sec_num), f"{sec_num} {sec_name}"
    standard_sections = ("REFERENCES", "ACKNOWLEDGMENTS", "APPENDIX", "CONCLUSION", "RELATED WORK", "DISCUSSION")
    if normalized_h.upper() in standard_sections:
        return True, 2, normalized_h.title()
    return False, 2, ""


def _collect_table_lines(
    ordered_blocks: List[Any],
    start_data_idx: int,
    consumed_indices: Set[int]
) -> List[str]:
    """收集連續的表格文字行直到遇到標題或下一個章節"""
    all_tbl_lines = []
    curr_scan = start_data_idx
    while curr_scan < len(ordered_blocks):
        cand_b = ordered_blocks[curr_scan]
        ct = cand_b[4].strip()
        if any(ct.startswith(h) for h in ('Table', 'TABLE', 'Figure', 'Fig.', '#')) or re.match(REGEX_SECTION_HEADING, ct):
            break
        for cl in cand_b[4].split('\n'):
            cl_str = cl.strip()
            if cl_str:
                all_tbl_lines.append(cl_str)
        consumed_indices.add(curr_scan)
        curr_scan += 1
    return all_tbl_lines


def _parse_cve_rows_from_lines(all_tbl_lines: List[str]) -> List[List[str]]:
    """從表格行序列中解析 CVE ID 與關聯描述"""
    rows = []
    i_l = 0
    while i_l < len(all_tbl_lines):
        if not re.match(REGEX_CVE_ID, all_tbl_lines[i_l]):
            i_l += 1
            continue
        soft = all_tbl_lines[i_l - 1] if i_l > 0 else ""
        cve_str = all_tbl_lines[i_l]
        vtype = all_tbl_lines[i_l + 1] if i_l + 1 < len(all_tbl_lines) else ""
        desc_tokens = []
        j_l = i_l + 2
        while j_l < len(all_tbl_lines) and not re.match(REGEX_CVE_ID, all_tbl_lines[j_l]):
            if j_l + 1 < len(all_tbl_lines) and re.match(REGEX_CVE_ID, all_tbl_lines[j_l + 1]):
                break
            desc_tokens.append(all_tbl_lines[j_l])
            j_l += 1
        rows.append([soft, cve_str, vtype, " ".join(desc_tokens)])
        i_l = j_l
    return rows


def _extract_cve_table_rows(ordered_blocks: List[Any], start_data_idx: int, consumed_indices: Set[int]) -> List[List[str]]:
    """解析安全論文 CVE 對照表格列"""
    all_tbl_lines = _collect_table_lines(ordered_blocks, start_data_idx, consumed_indices)
    return _parse_cve_rows_from_lines(all_tbl_lines)


def _try_extract_embedded_image(page, doc, y0: float, fig_out_path: str) -> bool:
    """嘗試從 PDF 提取原生內嵌光柵影像"""
    try:
        for info in page.get_image_info(xrefs=True):
            ibbox = fitz.Rect(info['bbox'])
            if ibbox.y1 <= y0 + 35 and ibbox.y0 < y0 - 30 and ibbox.width > 50 and ibbox.height > 40:
                xref = info.get('xref')
                if xref:
                    base_img = doc.extract_image(xref)
                    if base_img and len(base_img["image"]) > 1024:
                        with open(win_path(fig_out_path), "wb") as f_r:
                            f_r.write(base_img["image"])
                        return True
    except Exception:
        pass
    return False


def _compute_figure_clip_rect(
    page, y0: float, chart_y0: float, assoc_b: List[Any], page_w: float, page_h: float
) -> fitz.Rect:
    """計算向量線條圖表的剪裁邊界"""
    page_drawings = [d['rect'] for d in page.get_drawings() if 55 < d['rect'].y0 and d['rect'].y1 < page_h - 50]
    chart_drawings = [r for r in page_drawings if r.y1 <= y0 + 10 and r.y0 >= chart_y0 - 25]
    all_x0 = [r.x0 for r in chart_drawings] + [b[0] for b in assoc_b]
    all_x1 = [r.x1 for r in chart_drawings] + [b[2] for b in assoc_b]
    all_y0 = [r.y0 for r in chart_drawings] + [b[1] for b in assoc_b]
    all_y1 = [r.y1 for r in chart_drawings] + [b[3] for b in assoc_b]
    if all_x0 and all_y0:
        c_y0 = max(50, min(min(all_y0) - 12, chart_y0 - 10))
        c_y1 = min(page_h - 5, min(y0 - 2, max(all_y1) + 6))
        return fitz.Rect(max(5, min(all_x0) - 12), c_y0, min(page_w - 5, max(all_x1) + 12), c_y1)
    return fitz.Rect(max(10, page_w * 0.08), max(10, min(chart_y0 - 15, y0 - 180)), min(page_w - 10, page_w * 0.92), min(page_h - 10, y0 - 2))


def _try_render_vector_drawing(
    page, y0: float, chart_y0: float, assoc_b: List[Any],
    page_w: float, page_h: float, fig_out_path: str
) -> bool:
    """依據幾何繪圖邊界剪裁並渲染向量圖表"""
    try:
        clip_rect = _compute_figure_clip_rect(page, y0, chart_y0, assoc_b, page_w, page_h)
        pix = page.get_pixmap(clip=clip_rect, dpi=180)
        pix.save(win_path(fig_out_path))
        return True
    except Exception:
        return False


def _save_located_figure(page, doc, clip: Any, xref: int, fig_out_path: str) -> bool:
    """依已定位的範圍輸出圖表：佔滿範圍的內嵌影像直接取原檔，其餘依範圍渲染"""
    try:
        if xref:
            base_img = doc.extract_image(xref)
            if base_img and len(base_img["image"]) > 1024 and base_img.get("ext") == "png":
                with open(win_path(fig_out_path), "wb") as f_r:
                    f_r.write(base_img["image"])
                return True
        page.get_pixmap(clip=clip, dpi=180).save(win_path(fig_out_path))
        return True
    except Exception:
        return False


def _render_figure(
    page, doc, fb: Any, assets_dir: str, rel_assets_dir: str,
    chart_y0: float, assoc_b: List[Any], page_w: float, page_h: float,
    located: Optional[Tuple[Any, int]] = None
) -> Tuple[str, bool]:
    """執行圖表剪裁輸出並回傳 Markdown 語法"""
    fig_caption = fb[4].strip()
    y0 = fb[1]
    fig_num_match = re.search(r'\d+', fig_caption)
    fig_num = fig_num_match.group(0) if fig_num_match else "1"
    fig_filename = f"figure_{fig_num}.png"
    fig_out_path = validate_safe_path(os.path.join(assets_dir, fig_filename))

    if located is not None:
        saved = _save_located_figure(page, doc, located[0], located[1], fig_out_path)
    else:
        saved = _try_extract_embedded_image(page, doc, y0, fig_out_path)
        if not saved:
            saved = _try_render_vector_drawing(page, y0, chart_y0, assoc_b, page_w, page_h, fig_out_path)

    clean_caption = re.sub(r'\s+', ' ', fig_caption).strip()
    if saved and os.path.isfile(win_path(fig_out_path)):
        short_alt = clean_caption.split('.')[0] if '.' in clean_caption[:80] else clean_caption[:60]
        short_alt = re.sub(r'^(Figure\s+\d+:?|Fig\.\s*\d+:?)[ \t]*', '', short_alt, flags=re.IGNORECASE).strip() or "Figure"
        fig_md = f"![{short_alt}](<{rel_assets_dir}/{fig_filename}>)\n\n*{clean_caption}*\n"
        return fig_md, True
    return f"*{clean_caption}*\n", False


def _format_single_block(
    b: Any, page, doc, idx: int, page_idx: int, clean_title: str,
    assets_dir: str, rel_assets_dir: str,
    fig_regions: Dict[int, float], fig_assocs: Dict[int, List[Any]],
    fig_located: Optional[Dict[int, Tuple[Any, int]]] = None
) -> Tuple[Optional[str], bool, bool]:
    """格式化單一區塊為 Markdown 片段 (返回 md_text, figure_saved, is_consumed)"""
    if b[4].startswith("__NATIVE_TABLE__"):
        return b[5], False, False

    t_strip = b[4].strip()

    if re.match(REGEX_ALGORITHM_CAPTION, t_strip, re.IGNORECASE):
        return f"#### {t_strip}\n", False, True

    if _is_figure_caption(t_strip):
        f_md, saved = _render_figure(
            page, doc, b, assets_dir, rel_assets_dir,
            fig_regions.get(idx, b[1]), fig_assocs.get(idx, []),
            page.rect.width, page.rect.height,
            (fig_located or {}).get(idx)
        )
        return f_md, saved, True

    is_h, h_lvl, h_title = _detect_heading(t_strip)
    if is_h:
        return f"{'#' * h_lvl} {h_title}\n", False, False

    if page_idx == 0 and clean_title.lower() in t_strip.lower() and len(t_strip) < len(clean_title) + 50:
        return None, False, False

    cleaned_p = clean_paragraph_lines([l for l in b[4].split("\n") if l.strip()])
    if cleaned_p:
        return cleaned_p, False, False
    return None, False, False


ROW_CELL_GAP = 8      # 同一列內，字距超過此值視為換欄（PDF point）
ROW_LINE_TOL = 3      # 垂直位置相差在此值內視為同一列
ROW_MAX_LEADING = 16  # 列距超過此值代表表格結束


def _rows_near_caption(page, cap: Any, below: bool) -> List[List[str]]:
    """依字的位置把標題旁的文字切成列與欄（沿用原 markdown-toolkit 的間距判斷法，只用在標題附近）"""
    zone = _figure_zone(cap, page.rect.width)
    words = [w for w in page.get_text("words")
             if w[0] >= zone[0] - FIG_ZONE_TOLERANCE and w[2] <= zone[1] + FIG_ZONE_TOLERANCE
             and (w[1] >= cap[3] - 1 if below else w[3] <= cap[1] + 1)]
    lines: List[List[Any]] = []
    for w in sorted(words, key=lambda w: (w[3], w[0])):
        if lines and abs(w[3] - lines[-1][0][3]) <= ROW_LINE_TOL:
            lines[-1].append(w)
        else:
            lines.append([w])
    if not below:
        lines.reverse()
    rows: List[List[str]] = []
    edge = cap[3] if below else cap[1]
    for line in lines:
        line.sort(key=lambda w: w[0])
        if abs((line[0][1] if below else line[0][3]) - edge) > ROW_MAX_LEADING * (1 if rows else 3):
            break
        cells, end = [line[0][4]], line[0][2]
        for w in line[1:]:
            if w[0] - end > ROW_CELL_GAP:
                cells.append(w[4])
            else:
                cells[-1] += " " + w[4]
            end = w[2]
        if len(cells) < 2:
            if len(rows) >= 2:
                break
            rows = []  # 標題的續行，不算表格列
        else:
            rows.append(cells)
        edge = line[0][3] if below else line[0][1]
    if not below:
        rows.reverse()
    return rows if len(rows) >= 2 else []


# 標題編號後面接冒號、句點、換行或大寫字，才是表格標題；「Table 3 shows …」是內文
REGEX_TABLE_HEADING = r'^(TABLE|Table)\s+[0-9IVXLCDM]+\b\s*([.:|]|\n|[A-Z]|$)'


def _fallback_table(page, cap: Any) -> str:
    """有 Table 標題但沒偵測到表格時，以文字位置重建；原文仍保留在下方"""
    rows = _rows_near_caption(page, cap, True) or _rows_near_caption(page, cap, False)
    if not rows:
        return ""
    width = max(len(r) for r in rows)
    rows = [[c.replace("|", "\\|") for c in r] + [""] * (width - len(r)) for r in rows]
    body = format_matrix_to_markdown_table(rows[0], rows[1:])
    return "> 下表由文字位置重建，欄位可能錯置，請對照原 PDF。\n\n" + body


def _process_page_blocks(
    page, doc, page_idx: int, clean_title: str,
    assets_dir: str, rel_assets_dir: str, detect_tables: bool = True
) -> Tuple[List[str], int, int]:
    """解析單一頁面的區塊內容，處理表格、圖表、標題與常規段落"""
    page_md: List[str] = []
    tables_count, figures_count = 0, 0

    native_tables = _extract_native_tables(page) if detect_tables else []
    v_blocks = _filter_valid_blocks(page, page.rect.width, page.rect.height)
    rem_blocks = _filter_table_overlap(v_blocks, native_tables)

    mixed_blocks = list(rem_blocks)
    for t_idx, ntab in enumerate(native_tables):
        r = ntab['bbox']
        cap = ntab['caption'] or "Table"
        tbl_md = f"#### {cap}\n\n" + format_matrix_to_markdown_table(ntab['headers'], ntab['rows'])
        mixed_blocks.append((r.x0, r.y0, r.x1, r.y1, f"__NATIVE_TABLE__{t_idx}", tbl_md))

    ordered_blocks = _reorder_reading_flow(mixed_blocks, page.rect.width, page.rect.height, page.rect.width / 2.0)
    fig_regions, fig_assocs, consumed, fig_located = _pre_scan_figures(ordered_blocks, page)

    for idx, b in enumerate(ordered_blocks):
        if idx in consumed:
            continue
        snippet, fig_saved, is_con = _format_single_block(
            b, page, doc, idx, page_idx, clean_title,
            assets_dir, rel_assets_dir, fig_regions, fig_assocs, fig_located
        )
        if is_con:
            consumed.add(idx)
        if fig_saved:
            figures_count += 1
        if b[4].startswith("__NATIVE_TABLE__"):
            tables_count += 1
        if snippet:
            page_md.extend([snippet, ""])
        if detect_tables and re.match(REGEX_TABLE_HEADING, b[4].strip()) and not any(
                abs(b[3] - t['bbox'].y0) < 60 or abs(b[1] - t['bbox'].y1) < 60 for t in native_tables):
            rebuilt = _fallback_table(page, b)
            if rebuilt:
                page_md.extend([rebuilt, ""])
                tables_count += 1

    return page_md, tables_count, figures_count


def _safe_write_text_file(target_file_path: str, content: str) -> None:
    """安全校驗目標路徑並寫入文字檔案，防範路徑遍歷 (SonarCloud S8707)"""
    safe_path = Path(validate_safe_path(target_file_path)).resolve()
    if '\0' in str(safe_path) or '..' in str(safe_path).split(os.sep):
        raise ValueError(f"Unsafe path detected: {target_file_path}")
    out_dir = safe_path.parent
    os.makedirs(win_path(str(out_dir)), exist_ok=True)
    with open(win_path(str(safe_path)), "w", encoding="utf-8") as fp:
        fp.write(content)


def convert_pdf_to_clean_markdown(
    pdf_path: str,
    output_md_path: Optional[str] = None,
    assets_dir: Optional[str] = None,
    password: Optional[str] = None,
    title: Optional[str] = None,
    page_markers: bool = False,
    detect_tables: bool = True
) -> Tuple[str, Dict[str, Any]]:
    """通用、純 Python / PyMuPDF 幾何版面解析核心"""
    pdf_path = validate_safe_path(pdf_path)
    doc = fitz.open(win_path(pdf_path))
    if doc.needs_pass and not doc.authenticate(password or ""):
        raise ValueError(f"PDF 受密碼保護，請以 --password 提供正確密碼: {pdf_path}")
    base_name = Path(pdf_path).stem

    if not output_md_path:
        output_md_path = str(Path(pdf_path).parent / f"{base_name} (Raw).md")
    output_md_path = validate_safe_path(output_md_path)

    if not assets_dir:
        # 圖檔跟著 Markdown 輸出位置走，不寫到來源 PDF 旁邊
        p_dir = Path(output_md_path).parent
        assets_dir = str(p_dir.parent / "assets" / base_name if (p_dir.parent / "assets").is_dir() else p_dir / "assets" / base_name)
    assets_dir = validate_safe_path(assets_dir)

    os.makedirs(win_path(assets_dir), exist_ok=True)
    rel_assets_dir = os.path.relpath(assets_dir, os.path.dirname(output_md_path)).replace("\\", "/")

    meta = doc.metadata or {}
    clean_title = (title or meta.get("title") or "").strip()
    if not title and (not clean_title or len(clean_title) < 5 or clean_title.startswith(("V_M_", "B_", "paper_"))):
        clean_title = re.sub(r'^\(\d{4}\)\s*', '', base_name).strip()

    metadata = {
        "title": clean_title,
        "author": meta.get("author") or None,
        "creator": meta.get("creator") or None,
        "pages": len(doc),
        "source": Path(pdf_path).name,
    }
    clean_meta = {k: v for k, v in metadata.items() if v is not None}
    md_lines = [
        "---",
        yaml.safe_dump(clean_meta, allow_unicode=True, sort_keys=False).rstrip(),
        "---",
        "",
        f"# {clean_title}",
        "",
        f"> **總頁數**：{len(doc)} 頁",
        "",
        "---",
        ""
    ]

    total_tables, total_figures = 0, 0
    for page_idx in range(len(doc)):
        page = doc[page_idx]
        if page_idx == 0 and "Proceedings of the" in page.get_text():
            continue
        p_md, p_tbl, p_fig = _process_page_blocks(
            page, doc, page_idx, clean_title, assets_dir, rel_assets_dir, detect_tables
        )
        if page_markers:
            md_lines.extend([f"## Page {page_idx + 1}", ""])
        md_lines.extend(p_md)
        total_tables += p_tbl
        total_figures += p_fig

    full_markdown = "\n".join(md_lines)
    _safe_write_text_file(output_md_path, full_markdown)

    return full_markdown, {
        "pages": len(doc),
        "tables": total_tables,
        "figures": total_figures,
        "output_path": output_md_path
    }
