"""依學員名單順序匯出最終成績 Excel。

工作表「最終成績」：序號、學號、姓名、分數、評語、判定摘要、個別分析記錄（可點擊連結）。
工作表「分數分布」：各分數人數與平均（公式，Excel 開檔時自動重算）。

用法：
    python assignment_grading_kit.py export --table <主表.xlsx> --roster <學員名單.xlsx> \
        --out <輸出.xlsx> [--records <個別分析記錄資料夾>] [--summary <判定摘要.md>]
主表格式：第 1 列標題，第一欄含學號、第二欄分數、第三欄評語。
學員名單格式：平台匯出的 xlsx，第 1 列標題、第 2 列欄名（姓名、帳號…），第 3 列起為學生。
"""
import argparse
import datetime
import glob
import os
import re
import sys
from collections import Counter

import openpyxl
from openpyxl.styles import Alignment, Border, Font, PatternFill, Side


def main(argv=None):
    ap = argparse.ArgumentParser(prog='export', description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--table', required=True, help='評分主表 xlsx')
    ap.add_argument('--roster', required=True, help='平台匯出的學員名單 xlsx')
    ap.add_argument('--out', required=True, help='輸出的 xlsx')
    ap.add_argument('--records', help='個別分析記錄資料夾（選填，會產生可點擊連結）')
    ap.add_argument('--summary', help='含判定摘要的 Markdown 文件（選填）')
    args = ap.parse_args(argv)
    sys.stdout.reconfigure(encoding='utf-8')

    table = {}
    for r in openpyxl.load_workbook(args.table).active.iter_rows(min_row=2, values_only=True):
        m = re.search(r'\d{9}', str(r[0]))
        if m:
            table[m.group()] = (r[1], r[2])
    summary = {}
    lines = open(args.summary, encoding='utf-8').read().split('\n') if args.summary else []
    for line in lines:
        m = re.match(r'\s*- \*\*Rank \d+ (\S+) \((\d+)\)\*\*：(.*)', line)
        if m:
            summary[m.group(1)] = m.group(3).strip()
    roster = [r for r in openpyxl.load_workbook(args.roster).active.iter_rows(min_row=3, values_only=True) if r[1]]
    records = ({os.path.basename(f).split('_')[0]: f for f in glob.glob(os.path.join(args.records, '*.md'))}
               if args.records else {})
    out_dir = os.path.dirname(os.path.abspath(args.out))

    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = '最終成績'
    ws.append(['序號', '學號', '姓名', '分數', '評語', '判定摘要', '個別分析記錄'])
    font = Font(name='Arial', size=11)
    thin = Side(style='thin', color='BFBFBF')
    missing = []
    for i, (name, sid, *_rest) in enumerate(roster, 1):
        sid = str(sid)
        if sid not in table:
            missing.append(f'{sid} {name}')
            continue
        score, comment = table[sid]
        link = os.path.relpath(records[sid], out_dir).replace(os.sep, '/') if sid in records else ''
        ws.append([i, sid, name, int(score) if str(score).isdigit() else score, comment,
                   summary.get(name, ''), os.path.basename(link)])
        if link:
            c = ws.cell(row=ws.max_row, column=7)
            c.hyperlink = link
            c.font = Font(name='Arial', size=11, color='0563C1', underline='single')
    for c in ws[1]:
        c.font = Font(name='Arial', size=11, bold=True, color='FFFFFF')
        c.fill = PatternFill('solid', fgColor='305496')
        c.alignment = Alignment(horizontal='center', vertical='center')
    for row in ws.iter_rows(min_row=2):
        for c in row:
            if c.column != 7:
                c.font = font
            c.alignment = Alignment(vertical='top', wrap_text=c.column in (5, 6),
                                    horizontal='center' if c.column in (1, 2, 4) else 'left')
            c.border = Border(top=thin, bottom=thin, left=thin, right=thin)
    for col, w in zip('ABCDEFG', [6, 12, 9, 7, 48, 80, 34]):
        ws.column_dimensions[col].width = w
    ws.freeze_panes = 'D2'
    ws.auto_filter.ref = f'A1:G{ws.max_row}'
    n = ws.max_row

    s = wb.create_sheet('分數分布')
    s.append(['分數', '人數'])
    buckets = sorted({v for v in (table[s][0] for s in table) if str(v).isdigit()}, key=int, reverse=True)
    for v in [int(v) for v in buckets]:
        s.append([v, f'=COUNTIF(最終成績!$D$2:$D${n},A{s.max_row + 1})'])
    s.append(['合計', f'=SUM(B2:B{s.max_row})'])
    s.append([])
    s.append(['平均', f'=AVERAGE(最終成績!$D$2:$D${n})'])
    s.cell(row=s.max_row, column=2).number_format = '0.00'
    for row in s.iter_rows():
        for c in row:
            c.font = Font(name='Arial', size=11, bold=(c.row == 1))
    s.append([])
    source = os.path.basename(args.summary) if args.summary else '（無）'
    s.append([f'說明：分數與評語取自 {os.path.basename(args.table)}，判定摘要取自 {source}，'
              f'{datetime.date.today().isoformat()} 匯出。'])
    s.cell(row=s.max_row, column=1).font = Font(name='Arial', size=10, italic=True)

    wb.calculation.fullCalcOnLoad = True
    wb.save(args.out)
    vals = [ws.cell(row=r, column=4).value for r in range(2, n + 1)]
    nums = [v for v in vals if isinstance(v, int)]
    print(f'已匯出 {n - 1} 人：{args.out}')
    print('分布（供核對）：', sorted(Counter(vals).items(), key=lambda x: str(x[0]), reverse=True),
          '平均', round(sum(nums) / len(nums), 2) if nums else '-')
    if missing:
        print('主表找不到：', missing)
    return 0


if __name__ == '__main__':
    sys.exit(main())
