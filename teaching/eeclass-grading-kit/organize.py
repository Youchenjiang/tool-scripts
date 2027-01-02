"""整理 eeclass 下載的作業包：集中附件並抽出每位學生的文字，方便評分。

作業包的結構（eeclass「下載全部作業」解壓後）：
    <作業包>/index.html                 作業名稱在 exerciseName 元素裡
    <作業包>/<學號> (<姓名>)/content.html  作業區填寫的文字與繳交時間
    <作業包>/<學號> (<姓名>)/<附件…>

輸出（原始作業包不會被改動，檔案一律用複製）：
    <輸出>/集中檔案/<學號>_<姓名>_<標籤>_<原檔名去掉學號姓名後的部分>.<副檔名>
    <輸出>/提取文字/<學號>_<姓名>_<標籤>.txt   作業區文字 + PDF 每頁文字 + .md/.txt 附件全文

只想知道作業包是哪份作業時，用 --identify。
"""
import argparse
import html
import os
import re
import shutil
import sys
from html.parser import HTMLParser

import pymupdf

STUDENT_DIR = re.compile(r'(\d{6,12}) \((.+)\)$')
TEXT_EXTS = ('.md', '.txt')


class _TextExtractor(HTMLParser):
    """取出 HTML 的可見文字，略過 style 與 script。"""

    BLOCK = {'p', 'div', 'br', 'li', 'tr', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'td', 'th', 'pre'}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts = []
        self._skip = 0

    def handle_starttag(self, tag, attrs):
        if tag in ('style', 'script'):
            self._skip += 1
        elif tag in self.BLOCK:
            self.parts.append('\n')

    def handle_endtag(self, tag):
        if tag in ('style', 'script') and self._skip:
            self._skip -= 1
        elif tag in self.BLOCK:
            self.parts.append('\n')

    def handle_data(self, data):
        if not self._skip:
            self.parts.append(data)


def html_text(path):
    parser = _TextExtractor()
    with open(path, encoding='utf-8', errors='ignore') as fp:
        parser.feed(fp.read())
    lines = (line.strip() for line in ''.join(parser.parts).split('\n'))
    return '\n'.join(line for line in lines if line)


def exercise_name(package):
    """從 index.html 讀出作業名稱；找不到時回傳空字串。"""
    index = os.path.join(package, 'index.html')
    if not os.path.isfile(index):
        return ''
    with open(index, encoding='utf-8', errors='ignore') as fp:
        # 要比對 class 屬性，不能比對 <style> 裡的 .exerciseName 選擇器
        m = re.search(r"""class=['"][^'"]*\bexerciseName\b[^'"]*['"][^>]*>([^<]+)<""", fp.read())
    return html.unescape(m.group(1)).strip() if m else ''


def pdf_text(path):
    try:
        with pymupdf.open(path) as doc:
            pages = [f'--- 第 {i} 頁 ---\n' + page.get_text() for i, page in enumerate(doc, 1)]
            return len(pages), '\n\n'.join(pages)
    except Exception as e:  # noqa: BLE001 - 壞檔也要繼續處理其他學生
        return 0, f'PDF 讀取失敗：{e}'


def collected_name(sid, name, tag, filename):
    """集中檔名：去掉原檔名裡重複的學號與姓名，統一用半形底線。"""
    stem, ext = os.path.splitext(filename.replace('＿', '_'))
    rest = stem
    for token in (sid, name):
        rest = rest.replace(token, '')
    rest = re.sub(r'^[\s_\-]+|[\s_\-]+$', '', re.sub(r'[\s_\-]{2,}', '_', rest))
    parts = [sid, name]
    if tag and rest != tag:
        parts.append(tag)
    if rest:
        parts.append(rest)
    return '_'.join(parts) + ext


def students(package):
    for entry in sorted(os.listdir(package)):
        folder = os.path.join(package, entry)
        m = STUDENT_DIR.match(entry)
        if os.path.isdir(folder) and m:
            yield m.group(1), m.group(2), folder


def organize(package, out, tag):
    files_out = os.path.join(out, '集中檔案')
    texts_out = os.path.join(out, '提取文字')
    os.makedirs(files_out, exist_ok=True)
    os.makedirs(texts_out, exist_ok=True)
    n_students = n_files = 0
    for sid, name, folder in students(package):
        n_students += 1
        attachments = sorted(f for f in os.listdir(folder)
                             if f != 'content.html' and not f.startswith('.') and os.path.isfile(os.path.join(folder, f)))
        sections = []
        content = os.path.join(folder, 'content.html')
        if os.path.exists(content):
            sections.append('##### 作業區內容（content.html）#####\n' + html_text(content))
        copied = []
        for f in attachments:
            src = os.path.join(folder, f)
            new_name = collected_name(sid, name, tag, f)
            stem, ext = os.path.splitext(new_name)
            k = 2
            while new_name in copied:  # 同一位學生的兩個附件去掉學號姓名後同名
                new_name = f'{stem}_{k}{ext}'
                k += 1
            shutil.copy2(src, os.path.join(files_out, new_name))
            copied.append(new_name)
            n_files += 1
            low = f.lower()
            if low.endswith('.pdf'):
                pages, text = pdf_text(src)
                sections.append(f'##### 附件：{f}（{pages} 頁）#####\n{text}')
            elif low.endswith(TEXT_EXTS):
                with open(src, encoding='utf-8', errors='ignore') as fp:
                    sections.append(f'##### 附件：{f} #####\n{fp.read()}')
        header = (f'學號: {sid}\n姓名: {name}\n作業: {tag}\n'
                  f'附件: {", ".join(attachments) if attachments else "（無）"}\n'
                  f'集中檔名: {", ".join(copied) if copied else "（無）"}\n' + '=' * 50 + '\n\n')
        txt_name = f'{sid}_{name}_{tag}.txt' if tag else f'{sid}_{name}.txt'
        with open(os.path.join(texts_out, txt_name), 'w', encoding='utf-8') as fp:
            fp.write(header + '\n\n'.join(sections))
    return n_students, n_files


def main(argv=None):
    ap = argparse.ArgumentParser(prog='organize', description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('package', help='eeclass 作業包資料夾（內含 index.html 與各學生資料夾）')
    ap.add_argument('out', nargs='?', help='評分分區資料夾（會建立 集中檔案/ 與 提取文字/）')
    ap.add_argument('--tag', default='', help='加在檔名裡的作業代號，例如 A3')
    ap.add_argument('--identify', action='store_true', help='只印出作業名稱與學生人數，不輸出檔案')
    args = ap.parse_args(argv)
    sys.stdout.reconfigure(encoding='utf-8')

    title = exercise_name(args.package) or '（index.html 找不到作業名稱）'
    if args.identify or not args.out:
        print(f'{title}：{sum(1 for _ in students(args.package))} 位學生')
        return 0
    n_students, n_files = organize(args.package, args.out, args.tag)
    print(f'{title}：{n_students} 位學生，{n_files} 個附件 -> {args.out}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
