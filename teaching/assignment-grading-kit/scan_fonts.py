"""掃描資料夾內所有 PDF 的中文字型比例，標出不是指定字型的檔案。

字型名稱是亂碼或 CIDFont+F1 之類無法辨識時也會標出，這些要從頁面圖目視判斷。
名稱常被誤解碼成 latin-1（例如「標楷體」變成「æ¨æ¥·é«」），比對前會先嘗試以 UTF-8 / Big5 還原。
"""
import argparse
import collections
import glob
import os
import re
import sys

import pymupdf

PRESETS = {
    '標楷體': r'kai|標楷|BiauKai|DFKai',
    '細明體': r'mingliu|細明|PMingLiU|MingLiU',
}


def matches(pattern, name):
    """字型名稱是否符合；會嘗試修復 latin-1 誤解碼的 UTF-8 / Big5 名稱。"""
    candidates = [name]
    for enc in ('utf-8', 'cp950'):
        try:
            candidates.append(name.encode('latin-1').decode(enc))
        except (UnicodeEncodeError, UnicodeDecodeError):
            pass
    return any(pattern.search(c) for c in candidates)


def scan(path):
    with pymupdf.open(path) as doc:
        count = collections.Counter()
        for page in doc:
            for block in page.get_text('dict')['blocks']:
                for line in block.get('lines', []):
                    for span in line['spans']:
                        n = len(re.findall(r'[\u4e00-\u9fff]', span['text']))
                        if n:
                            count[re.sub(r'^[A-Z]{6}\+', '', span['font'])] += n
        return len(doc), count


def main(argv=None):
    ap = argparse.ArgumentParser(prog='fonts', description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('folder', help='含 PDF 的資料夾')
    ap.add_argument('--font', default='標楷體',
                    help=f'要求的字型：{"、".join(PRESETS)}，或自訂正規表示式（預設 標楷體）')
    ap.add_argument('--threshold', type=float, default=0.8, help='符合比例低於此值即標出（預設 0.8）')
    args = ap.parse_args(argv)
    sys.stdout.reconfigure(encoding='utf-8')
    pattern = re.compile(PRESETS.get(args.font, args.font), re.I)

    for f in sorted(glob.glob(os.path.join(args.folder, '*.pdf'))):
        try:
            pages, c = scan(f)
        except Exception as e:  # noqa: BLE001 - 壞檔也要繼續掃其他檔
            print(f'{os.path.basename(f)}  讀取失敗：{e}')
            continue
        total = sum(c.values()) or 1
        hit = sum(v for k, v in c.items() if matches(pattern, k))
        top = '、'.join(f'{k} {v * 100 // total}%' for k, v in c.most_common(3))
        flag = ''
        if any(k.startswith('CIDFont') for k in c):
            flag = '  <<< 字型名稱無法辨識，需目視'
        elif hit / total < args.threshold:
            flag = f'  <<< 不是以{args.font}為主'
        print(f'{os.path.basename(f)}  {pages} 頁  {top}{flag}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
