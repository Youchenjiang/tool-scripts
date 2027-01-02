# Lesson Plan Builder

Write a lesson plan as one YAML file and build a formatted Word document. The ten fields are fixed: name, objectives, design, content, student side, teacher side, tools, AI use by the teacher, AI use by students, and assessment. Headings are printed in Traditional Chinese.

## Usage

```bash
pip install -r requirements.txt
python lesson_plan_builder.py <content.yaml> <output.docx>
```

1. Copy `example.yaml` to a **private location** and fill it in. Real content holds names and student cases, so keep it out of this public repository.
2. Put images next to the content file and refer to them with `figure`.
3. The tool stops if the output exists, so manual edits are not lost. Pass `--force` to overwrite.

The comments at the top of `example.yaml` describe bold text, lists, steps, tables and figures.

## Messages after a build

- `[待補]`: an empty field, also printed in red in the document.
- `[請檢查]`: placeholders left from the example, and assignment codes such as A3 that outside readers cannot understand. Set `warn_patterns` (a list of regular expressions) in the content file to check for something else.

## Layout

A4, DFKai-SB with Times New Roman, page numbers in the footer. Table rows do not split across pages, header rows repeat, and figures stay with their captions.
