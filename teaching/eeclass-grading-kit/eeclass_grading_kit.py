"""eeclass 助教評分工具組：整理 eeclass 作業包、檢查 PDF 字型、存分析記錄、匯出成績。

子指令：
    organize  集中附件並抽出每位學生的文字（--identify 只看是哪份作業）
    fonts     掃描 PDF 的中文字型，標出不是指定字型的檔案
    records   從子代理執行記錄為每位學生存一份分析記錄
    export    依學員名單順序匯出最終成績 Excel

每個子指令加 -h 看參數，例如：python eeclass_grading_kit.py organize -h
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import export_final  # noqa: E402
import organize  # noqa: E402
import save_records  # noqa: E402
import scan_fonts  # noqa: E402

COMMANDS = {
    'organize': organize.main,
    'fonts': scan_fonts.main,
    'records': save_records.main,
    'export': export_final.main,
}


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if not argv or argv[0] in ('-h', '--help') or argv[0] not in COMMANDS:
        sys.stdout.reconfigure(encoding='utf-8')
        print(__doc__)
        return 0 if not argv or argv[0] in ('-h', '--help') else 2
    return COMMANDS[argv[0]](argv[1:]) or 0


if __name__ == '__main__':
    sys.exit(main())
