"""從子代理執行記錄取出覆核報告原文，為每位學生存一份分析記錄 `學號_姓名.md`。

子代理的執行記錄在 Claude Code 的工作階段資料夾，例如：
    C:/Users/<使用者>/.claude/projects/<專案>/<工作階段 id>/subagents/agent-*.jsonl
腳本以提示詞中的「學生：<學號> <姓名>」找出每位學生對應的子代理，取最後一份交回的報告。

分數與評語取自評分主表（第一欄含學號、第二欄分數、第三欄評語）。若用 --summary 指定判定摘要文件，
會取其中「  - **Rank NN 姓名 (分數)**：…」格式的那一行。主表或摘要找不到的學生，表頭會寫「待核定」。
提示詞裡要寫「學生：<學號> <姓名>」，腳本才找得到每位學生對應的子代理。

用法：
    python assignment_grading_kit.py records --subagents <subagents 資料夾> \
        --out <評分分區>/個別分析記錄 --table <評分主表.xlsx> --suffix _<作業代號>
已存在的記錄預設不覆蓋，要覆蓋請加 --force。
"""
import argparse
import datetime
import glob
import json
import os
import re
import sys

import openpyxl


def last_report(jsonl_path):
    best = None
    with open(jsonl_path, encoding='utf-8', errors='replace') as fp:
        for line in fp:
            try:
                obj = json.loads(line)
            except json.JSONDecodeError:
                continue
            msg = obj.get('message') or {}
            content = msg.get('content')
            if msg.get('role') != 'assistant' or not isinstance(content, list):
                continue
            for block in content:
                if block.get('type') == 'tool_use' and 'handback' in block.get('name', '').lower():
                    text = max((v for v in block.get('input', {}).values() if isinstance(v, str)), key=len, default='')
                    if text:
                        best = text
    return best


def main(argv=None):
    ap = argparse.ArgumentParser(prog='records', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--subagents', required=True, help='子代理 jsonl 所在資料夾')
    ap.add_argument('--out', required=True, help='分析記錄輸出資料夾')
    ap.add_argument('--table', required=True, help='評分主表 xlsx')
    ap.add_argument('--summary', help='含判定摘要的 Markdown 文件（選填）')
    ap.add_argument('--files-dir', default='../集中檔案', help='記錄中引用的繳交檔相對路徑')
    ap.add_argument('--texts-dir', default='../提取文字', help='記錄中引用的提取文字相對路徑')
    ap.add_argument('--suffix', default='', help='繳交檔名中姓名後的字尾，例如 _wireshark')
    ap.add_argument('--only', nargs='*', help='只處理這些學號')
    ap.add_argument('--force', action='store_true', help='覆蓋已存在的記錄')
    args = ap.parse_args(argv)
    sys.stdout.reconfigure(encoding='utf-8')

    table = {}
    for row in openpyxl.load_workbook(args.table).active.iter_rows(min_row=2, values_only=True):
        m = re.search(r'\d{9}', str(row[0]))
        if m:
            table[m.group()] = (row[1], row[2])
    summary = {}
    lines = open(args.summary, encoding='utf-8').read().split('\n') if args.summary else []
    for line in lines:
        m = re.match(r'\s*- \*\*Rank \d+ (\S+) \((\d+)\)\*\*：(.*)', line)
        if m:
            summary[m.group(1)] = line.strip()[2:]

    found = {}
    for f in glob.glob(os.path.join(args.subagents, 'agent-*.jsonl')):
        head = open(f, encoding='utf-8', errors='replace').read(8000)
        m = re.search(r'學生：(\d{9}) ([\u4e00-\u9fff]{2,4})', head)
        if m:
            found.setdefault((m.group(1), m.group(2)), []).append(f)

    os.makedirs(args.out, exist_ok=True)
    today = datetime.date.today().isoformat()
    for (sid, name), files in sorted(found.items()):
        if args.only and sid not in args.only:
            continue
        out = os.path.join(args.out, f'{sid}_{name}.md')
        if os.path.exists(out) and not args.force:
            print(f'略過（已存在）：{out}')
            continue
        report = None
        for f in sorted(files, key=os.path.getmtime):
            report = last_report(f) or report
        if not report:
            print(f'找不到報告：{sid} {name}')
            continue
        score, comment = table.get(sid, ('待核定', '待核定'))
        md = f"""# {sid} {name}｜分析記錄

- **核定分數**：{score}
- **核定評語**：{comment}
- **核定摘要**：{summary.get(name, '待核定')}
- **檢驗日期**：{today}
- **檢驗方式**：獨立子代理逐頁檢視截圖並對照作業說明，子代理不知道既有分數；分數由助教核定。
- **原始檔**：`{args.files_dir}/{sid}_{name}{args.suffix}.pdf`；提取文字：`{args.texts_dir}/{sid}_{name}{args.suffix}.txt`

---

## 子代理覆核報告（原文）

{report.strip()}
"""
        open(out, 'w', encoding='utf-8', newline='').write(md)
        print(f'已存：{out}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
