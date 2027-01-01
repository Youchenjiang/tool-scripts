# PDF to PPTX

Turn every page of a PDF into a slide whose contents are native PowerPoint objects, so text can be edited, shapes recoloured and pictures moved. Built for editing posters and decks that were handed over as PDFs.

## Key Features

| In the PDF | Becomes |
|---|---|
| Text | Text boxes that keep size, colour and weight; lines of one paragraph share one box; rotated text is kept |
| Vector paths | Rectangles, ovals and rounded rectangles when recognised, freeform shapes otherwise (recolourable) |
| Strokes | Lines |
| Images | Pictures; PDF clip paths (e.g. round portraits) become transparency |
| Whole-page images (flattened exports, scans) | OCR text boxes, text erased from the background, and the background split into layers: background colour, flat colour shapes, and cut-out pictures for photos, icons and patterns |

It also repairs common PDF quirks:

- **Canva radical glyphs**: characters such as 行 長 人 大 stored as look-alike radical code points (⾏ ⻑ ⼈ ⼤) are mapped back.
- **ActualText-only glyphs** are recovered.
- **Bullets** from Symbol / Wingdings private-use code points become •, ▪ and so on.
- **Shapes clipped at the page edge** (e.g. pill labels bleeding off the page) are restored as whole rounded rectangles.
- **Spaces in PowerPoint exports**, which are encoded only as gaps, are restored.
- **Punctuation dropped by OCR** (、 。) is recovered from the remaining ink marks.

## Requirements

- Python 3.9+
- `pymupdf`, `python-pptx`, `shapely`, `pillow`
- OCR (only needed for whole-page-image PDFs): `rapidocr`, `onnxruntime`

```bash
pip install -r requirements.txt
```

## Usage

```bash
python pdf_to_pptx.py <input.pdf> [-o output.pptx] [--pages 1-3,5] [--mode full|text|ocr]
```

Or through `ts.bat`, which provisions the environment:

```powershell
.\ts.bat run pdf-to-pptx poster.pdf
```

The output defaults to `<name>_可編輯.pptx` next to the PDF.

| Option | Description |
|---|---|
| `-o` | Output file |
| `--pages` | Page selection, e.g. `1-3,5` |
| `--mode full` | Default. Shapes, pictures and text are all editable; whole-page-image pages switch to OCR automatically |
| `--mode text` | Background (shapes and pictures) flattened into one picture, only text editable. Safer for complex PDFs |
| `--mode ocr` | Force OCR |
| `--no-split` | Keep the OCR background as a single picture |
| `--ocr-min-score` | Minimum OCR confidence (default 0.85) |
| `--ocr-logo-text` | Also turn logo words into text (by default a lone word or a short CJK line that matches no font, e.g. a company logo, is kept as a picture) |
| `--font` | Force one font for all text |
| `--map OLD=NEW` | Replace a specific font; repeatable |
| `--cjk-fallback` | Font for CJK text when the original font is missing (default Microsoft JhengHei) |
| `--latin-fallback` | Font for Latin text when the original font is missing (default Arial) |
| `--dpi` | Background resolution for `text` / `ocr` modes (default 200) |

### Examples

```bash
python pdf_to_pptx.py poster.pdf
python pdf_to_pptx.py poster.pdf --font "Microsoft JhengHei"
python pdf_to_pptx.py poster.pdf --map "Noto Sans TC=Microsoft JhengHei"
python pdf_to_pptx.py scan.pdf --no-split
```

On Windows the tool checks whether each original font is installed, substitutes the fallback font when it is not, and lists the substitutions at the end.

## Limitations

- One slide size for the whole deck (taken from the first page); pages with another orientation are scaled to fit.
- Gradients, shadows and pattern fills become flat colours or are skipped; use `--mode text` for such files.
- Line spacing follows the PDF baselines; a substituted font may make lines slightly wider or narrower.
- OCR mode:
  - Text is recognised and may contain mistakes (e.g. 擊 read as the Japanese 撃, I read as 1); proofread the result.
  - Fonts are guessed by rendering the recognised text in common installed fonts (Arial, Segoe UI, Microsoft JhengHei, Noto Sans TC…) and picking the closest shape; when nothing is close the fallback font is used. Sizes and colours are estimated from the image.
  - A lone word or a short CJK line that matches no installed font (usually a logo, e.g. Deloitte or 中央資管 under a school emblem) is kept as a picture instead of text; other text inside logos is still recognised and erased from the background.
  - Layer shapes are traced from pixels, so edges are slightly rougher than the original vectors, and touching areas of one colour become one shape. Patterns on a shape (e.g. a fingerprint motif) become one cut-out picture on top of it.
  - About 30–40 seconds per page.
