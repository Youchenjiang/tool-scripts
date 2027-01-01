# 圖表定位的回歸測試：以 PyMuPDF 產生合成頁面，重現 2026-11 修正的各種剪裁錯誤。
# 用法：python media/pdf-to-markdown/test_figure_regions.py
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lightweight_parser as lp  # noqa: E402
from lightweight_parser import fitz  # noqa: E402

PAGE_W, PAGE_H = 612.0, 792.0
LEFT_COL = (54, 297)
RIGHT_COL = (315, 558)
PROSE = ("This paragraph is ordinary body text that explains the method in detail and is long enough "
         "to be recognised as prose rather than a label inside a figure. ") * 2


def _png_bytes(w: int, h: int) -> bytes:
    pix = fitz.Pixmap(fitz.csRGB, fitz.IRect(0, 0, w, h), False)
    pix.clear_with(200)
    return pix.tobytes("png")


def _text(page, rect, text, size=8, align=fitz.TEXT_ALIGN_LEFT):
    page.insert_textbox(fitz.Rect(*rect), text, fontsize=size, align=align)


def _rule(page, x0, x1, y):
    """LaTeX 的 hrule、booktabs 線條是有厚度的填色矩形"""
    page.draw_rect(fitz.Rect(x0, y - 0.2, x1, y + 0.2), color=None, fill=(0, 0, 0))


def _ordered_blocks(page):
    blocks = lp._filter_valid_blocks(page, PAGE_W, PAGE_H)
    return lp._reorder_reading_flow(blocks, PAGE_W, PAGE_H, PAGE_W / 2.0)


def _locate(page, caption_prefix):
    ob = _ordered_blocks(page)
    for i, b in enumerate(ob):
        if b[4].strip().startswith(caption_prefix):
            return lp._locate_figure_region(page, ob, i), ob
    raise AssertionError(f"caption not found: {caption_prefix}")


class FigureRegionTest(unittest.TestCase):
    def setUp(self):
        self.doc = fitz.open()
        self.page = self.doc.new_page(width=PAGE_W, height=PAGE_H)

    def tearDown(self):
        self.doc.close()

    def test_tall_vector_figure_keeps_its_top(self):
        """高的向量圖上半部沒有短文字時，不能被切掉（Respector Fig. 4、Blockaid Fig. 1）"""
        p = self.page
        _text(p, (LEFT_COL[0], 60, LEFT_COL[1], 140), PROSE)
        for y in range(160, 380, 20):  # 一串方塊，上半部只有繪圖
            p.draw_rect(fitz.Rect(80, y, 260, y + 14), color=(0, 0, 0))
        _text(p, (LEFT_COL[0], 390, LEFT_COL[1], 410), "Figure 4: Overview of the approach.")
        _text(p, (RIGHT_COL[0], 60, RIGHT_COL[1], 400), PROSE * 2)
        (clip, _, _), _ = _locate(p, "Figure 4")
        self.assertLessEqual(clip.y0, 160)
        self.assertGreaterEqual(clip.y0, 140)  # 不越過上方的正文段落
        self.assertLessEqual(clip.x1, PAGE_W / 2.0)  # 不跨到右欄

    def test_small_raster_icon_does_not_replace_vector_figure(self):
        """向量圖裡的小圖示不能被當成整張圖（CVE-Genie Fig. 2）"""
        p = self.page
        for x in range(60, 540, 60):
            p.draw_rect(fitz.Rect(x, 100, x + 50, 300), color=(0, 0, 0))
        p.insert_image(fitz.Rect(70, 150, 140, 210), stream=_png_bytes(140, 120))
        _text(p, (54, 310, 558, 330), "Figure 2: Architecture and an end-to-end example.")
        (clip, xref, _), _ = _locate(p, "Figure 2")
        self.assertEqual(xref, 0)
        self.assertLessEqual(clip.x0, 60)
        self.assertGreaterEqual(clip.x1, 530)
        self.assertLessEqual(clip.y0, 100)

    def test_full_raster_figure_uses_embedded_image(self):
        """單張佔滿範圍的內嵌影像直接取原檔"""
        p = self.page
        p.insert_image(fitz.Rect(80, 100, 520, 300), stream=_png_bytes(440, 200))
        _text(p, (54, 310, 558, 330), "Figure 1: A plot.")
        (_, xref, _), _ = _locate(p, "Figure 1")
        self.assertNotEqual(xref, 0)

    def test_two_raster_images_are_rendered_together(self):
        """兩張影像拼成的圖要整體渲染，不能只取其中一張（MoreFixes Fig. 3）"""
        p = self.page
        p.insert_image(fitz.Rect(80, 100, 300, 300), stream=_png_bytes(220, 200))
        p.insert_image(fitz.Rect(310, 100, 530, 300), stream=_png_bytes(220, 200))
        _text(p, (54, 310, 558, 330), "Figure 3: Two panels.")
        (clip, xref, _), _ = _locate(p, "Figure 3")
        self.assertEqual(xref, 0)
        self.assertLessEqual(clip.x0, 80)
        self.assertGreaterEqual(clip.x1, 530)

    def test_author_block_above_figure_is_excluded(self):
        """圖上方的作者欄等短文字不能被併入，也不能從正文移除（CVE-Genie Fig. 1）"""
        p = self.page
        for i, name in enumerate(["Alice Author", "Bob Author", "Carol Author", "Dan Author"]):
            _text(p, (60 + i * 130, 80, 180 + i * 130, 120), f"{name}\nSome University\nmail@example.edu")
        _text(p, (LEFT_COL[0], 150, LEFT_COL[1], 400), "Abstract\n" + PROSE * 2)
        p.draw_rect(fitz.Rect(330, 260, 540, 320), color=(0, 0, 0))
        _text(p, (RIGHT_COL[0], 330, RIGHT_COL[1], 345), "Figure 1: System overview.")
        (clip, _, inner), ob = _locate(p, "Figure 1")
        self.assertGreaterEqual(clip.y0, 240)
        self.assertGreaterEqual(clip.x0, PAGE_W / 2.0 - 1)
        consumed_text = " ".join(ob[i][4] for i in inner)
        self.assertNotIn("Author", consumed_text)

    def test_axis_labels_are_included(self):
        """離繪圖稍遠的座標軸標籤要納入（Seth Fig. 3、FlowWatcher Fig. 5）"""
        p = self.page
        p.draw_rect(fitz.Rect(200, 100, 500, 300), color=(0, 0, 0))
        for k, y in enumerate(range(110, 300, 30)):  # 刻度標籤靠右對齊座標軸
            _text(p, (90, y, 195, y + 12), f"0{k}: Long category label", size=7, align=fitz.TEXT_ALIGN_RIGHT)
        p.insert_text(fitz.Point(100, 250), "Category", fontsize=8, rotate=90)  # 座標軸標題在刻度標籤外側
        _text(p, (54, 310, 558, 330), "Figure 5: Results by category.")
        (clip, _, _), _ = _locate(p, "Figure 5")
        self.assertLessEqual(clip.x0, 100)

    def test_caption_below_figure_is_supported(self):
        """Caption 在上方、內容在下方的圖（例如以 Figure 標示的表格）"""
        p = self.page
        _text(p, (54, 80, 558, 95), "Figure 5: Real-world APIs used in the evaluation.")
        _rule(p, 60, 550, 102)
        for k, y in enumerate(range(116, 200, 14)):
            p.insert_text(fitz.Point(60, y), f"api-{k}    Spring Boot    1.{k}K    description of api {k}", fontsize=8)
        _rule(p, 60, 550, 205)
        _text(p, (54, 230, 558, 400), PROSE * 2)
        (clip, _, _), _ = _locate(p, "Figure 5")
        self.assertGreaterEqual(clip.y0, 95)
        self.assertGreaterEqual(clip.y1, 200)
        self.assertLessEqual(clip.y1, 230)

    def test_side_by_side_figures_are_split(self):
        """同一列並排的兩張圖各自剪裁（LoBREST Fig. 8、9）。

        PyMuPDF 會把同一基線上的兩個 Caption 合成一個文字區塊，所以這裡直接給定區塊。
        """
        p = self.page
        p.draw_rect(fitz.Rect(60, 100, 230, 250), color=(0, 0, 0))
        p.draw_rect(fitz.Rect(240, 100, 440, 250), color=(0, 0, 0))
        _rule(p, 240, 440, 175)
        ob = [(46, 260, 227, 280, "Fig. 8. Average line coverage."),
              (231, 260, 441, 280, "Fig. 9. Heatmap of coverage rates.")]
        clip8 = lp._locate_figure_region(p, ob, 0)[0]
        clip9 = lp._locate_figure_region(p, ob, 1)[0]
        self.assertLessEqual(clip8.x1, 236)
        self.assertGreaterEqual(clip9.x0, 228)
        self.assertLessEqual(clip8.x0, 60)
        self.assertGreaterEqual(clip9.x1, 440)

    def test_left_aligned_caption_under_full_width_figure(self):
        """靠左的短 Caption 配整頁寬的圖，不能只取左欄；也不能抓到另一欄的圖"""
        p = self.page
        p.draw_rect(fitz.Rect(60, 100, 300, 300), color=(0, 0, 0))
        p.draw_rect(fitz.Rect(310, 100, 550, 300), color=(0, 0, 0))
        _text(p, (54, 310, 297, 325), "Figure 3: Two panels.")
        (clip, _, _), _ = _locate(p, "Figure 3")
        self.assertGreaterEqual(clip.x1, 550)

    def test_full_width_table_above_column_figure_is_excluded(self):
        """整頁寬表格的線條不屬於任何一欄，不能併入下方的欄內圖（INTENTFIX Fig. 2）"""
        p = self.page
        _text(p, (90, 60, 520, 75), "Table 2: Overall comparison")
        _rule(p, 90, 520, 80)
        for k, y in enumerate(range(92, 140, 12)):
            p.insert_text(fitz.Point(95, y), f"Approach {k}      1107/1107      409/1107      287/1107", fontsize=7)
        _rule(p, 90, 520, 145)
        p.draw_rect(fitz.Rect(60, 160, 280, 300), color=(0, 0, 0))
        _text(p, (54, 310, 297, 325), "Figure 2: Accuracy by type.")
        (clip, _, _), _ = _locate(p, "Figure 2")
        self.assertGreaterEqual(clip.y0, 150)
        self.assertLessEqual(clip.x1, PAGE_W / 2.0)

    def test_neighbour_in_other_column_does_not_widen(self):
        """另一欄剛好緊鄰的方框不能讓圖變成整頁寬（CVE-Genie Fig. 8、RealVuln Fig. 1）"""
        p = self.page
        p.draw_rect(fitz.Rect(60, 70, 290, 250), color=(0, 0, 0))
        _text(p, (RIGHT_COL[0], 60, RIGHT_COL[1], 150), PROSE)
        p.draw_rect(fitz.Rect(312, 160, 560, 240), color=(0, 0, 0))
        _text(p, (54, 260, 297, 275), "Figure 8: Performance over runs.")
        (clip, _, _), _ = _locate(p, "Figure 8")
        self.assertLessEqual(clip.y0, 70)
        self.assertLessEqual(clip.x1, PAGE_W / 2.0)

    def test_labels_from_other_column_are_not_included(self):
        """另一欄緊鄰的表格文字不能當成圖的標籤納入（RealVuln Fig. 1）"""
        p = self.page
        p.draw_rect(fitz.Rect(60, 80, 297, 240), color=(0, 0, 0))
        for k, y in enumerate(range(140, 240, 14)):
            p.insert_text(fitz.Point(316, y), f"Model {k}   GP-LLM   51.{k}   83", fontsize=8)
        _text(p, (54, 254, 297, 270), "Figure 1: Precision vs. recall.")
        (clip, _, inner), ob = _locate(p, "Figure 1")
        self.assertLessEqual(clip.x1, PAGE_W / 2.0)
        self.assertFalse(any("GP-LLM" in ob[i][4] for i in inner))

    def test_text_only_figure_does_not_take_text_below(self):
        """純文字的圖（例如文法）找不到繪圖時，不能改抓 Caption 下方的正文（PyCG Fig. 3）"""
        p = self.page
        _text(p, (RIGHT_COL[0], 100, RIGHT_COL[1], 200), "e ::= x | e e | fun x -> e\nv ::= fun x -> e")
        _text(p, (RIGHT_COL[0], 210, RIGHT_COL[1], 230), "Fig. 3: The syntax for representing programs.")
        _text(p, (RIGHT_COL[0], 235, RIGHT_COL[1], 260), "call graph for the given program.")
        _text(p, (RIGHT_COL[0], 265, RIGHT_COL[1], 280), "A. The Core Analysis")
        located, _ = _locate(p, "Fig. 3")
        self.assertIsNone(located)

    def test_content_above_next_caption_belongs_to_next_figure(self):
        """Caption 下方緊接另一張圖的 Caption 時，中間的內容屬於下一張圖（Zeller Fig. 1、2）"""
        p = self.page
        _text(p, (150, 245, 460, 260), "Fig. 1. Printing this HTML page makes the browser crash.")
        for y in range(275, 400, 12):
            p.draw_rect(fitz.Rect(80, y, 300, y + 8), color=(0, 0, 0))
        _text(p, (90, 410, 300, 425), "Fig. 2. Simplifying the input.")
        located, _ = _locate(p, "Fig. 1")
        self.assertIsNone(located)

    def test_text_figure_does_not_grab_other_column(self):
        """左欄只有文字的圖（例如文法）不能抓到右欄的圖"""
        p = self.page
        p.draw_rect(fitz.Rect(330, 100, 550, 300), color=(0, 0, 0))
        _text(p, (54, 100, 297, 290), "e ::= x | e e | fun x -> e\nv ::= fun x -> e")
        _text(p, (54, 300, 297, 315), "Figure 3: Syntax of the language.")
        located, _ = _locate(p, "Figure 3")
        self.assertTrue(located is None or located[0].x1 <= PAGE_W / 2.0)

    def test_caption_between_stacked_listings_is_not_absorbed(self):
        """夾在上下兩個程式碼框線之間的 Caption 不能被下一張圖吞掉（PatchLoc Fig. 10）"""
        p = self.page
        _rule(p, 320, 560, 80)
        _text(p, (320, 85, 560, 130), "1 int a = 0;\n2 a += 1;\n3 return a;")
        _rule(p, 320, 560, 138)
        _text(p, (344, 150, 532, 160), "Figure 10: Developer patch.")
        _rule(p, 320, 560, 171)
        _text(p, (320, 176, 560, 220), "1 int b = 0;\n2 b += 2;\n3 return b;")
        _rule(p, 320, 560, 228)
        _text(p, (318, 240, 560, 260), "Figure 11: Equivalent patch.")
        (_, _, inner), ob = _locate(p, "Figure 11")
        self.assertFalse(any(ob[i][4].strip().startswith("Figure 10") for i in inner))

    def test_prose_mentions_are_not_captions(self):
        """正文提到圖時不是 Caption（BountyBench、Yi 等的「Figure 6 summarizes ...」）"""
        self.assertFalse(lp._is_figure_caption("Figure 6 summarizes the distribution of vulnerabilities"))
        self.assertFalse(lp._is_figure_caption("Figure 4 shows an example of the failure"))
        self.assertTrue(lp._is_figure_caption("Figure 6: BountyBench OWASP Top 10 Risks"))
        self.assertTrue(lp._is_figure_caption("Fig. 8. Average line coverage"))
        self.assertTrue(lp._is_figure_caption("Fig. 1 Overview of the approach"))
        self.assertTrue(lp._is_figure_caption("Figure 2"))


class WholeWordClipTest(unittest.TestCase):
    def test_edges_grow_to_include_cut_words_only(self):
        doc = fitz.open()
        page = doc.new_page(width=PAGE_W, height=PAGE_H)
        page.insert_text((52, 95), "Application", fontsize=10)
        page.insert_text((540, 95), "Detected", fontsize=10)
        page.insert_text((10, 95), "far", fontsize=10)
        words = {w[4]: w for w in page.get_text("words")}
        clip = lp._widen_to_whole_words(page, fitz.Rect(60, 50, 560, 150), 0.0, PAGE_W)
        self.assertLessEqual(clip.x0, words["Application"][0])
        self.assertGreaterEqual(clip.x1, words["Detected"][2])
        self.assertGreater(clip.x0, words["far"][2])

class FallbackTableTest(unittest.TestCase):
    def test_rows_are_rebuilt_below_a_caption(self):
        doc = fitz.open()
        page = doc.new_page(width=PAGE_W, height=PAGE_H)
        page.insert_text((60, 100), "TABLE I", fontsize=10)
        for i, row in enumerate((("Name", "Top1"), ("Chart", "16"), ("Lang", "44"))):
            for x, cell in zip((60, 160), row):
                page.insert_text((x, 118 + 12 * i), cell, fontsize=9)
        cap = next(b for b in page.get_text("blocks") if b[4].startswith("TABLE"))
        table = lp._fallback_table(page, cap)
        self.assertIn("| Name | Top1 |", table)
        self.assertIn("| Lang | 44 |", table)

    def test_prose_mentioning_a_table_is_not_a_heading(self):
        self.assertIsNone(lp.re.match(lp.REGEX_TABLE_HEADING, "Table VII details the results."))


if __name__ == "__main__":
    unittest.main()
