# Assignment Grading Kit

[閱讀繁體中文版](README.zh-TW.md)

Helps a TA organise assignment packages downloaded from eeclass and keep a checkable record while grading each submission. The tools only handle files; the TA decides the grades. AI subagents can read every page and report facts, but they do not assign scores.

## Features

- **Organise a package** (`organize`): reads the assignment name from `index.html`; copies each student's attachments under `ID_Name_Tag_…` names; extracts the submission-box text, the text of every PDF page and any `.md` attachment into one text file per student. The downloaded package is never modified.
- **Font check** (`fonts`): measures which fonts the CJK text in each PDF uses and flags files not mainly in DFKai (標楷體), MingLiU (細明體) or a font pattern you give. Mis-decoded font names are repaired first.
- **Review records** (`records`): pulls each student's review report from Claude Code subagent transcripts and saves it with the approved score and comment as `ID_Name.md`.
- **Export grades** (`export`): writes the final Excel in roster order, with comments, verdict summaries, record links and the score distribution.
- **Subagent prompt template** (`subagent-review-prompt.md`): the prompt used to review one student per subagent.

## Install

```powershell
pip install -r requirements.txt
```

## Usage

```powershell
# Which assignment is this package?
python assignment_grading_kit.py organize <package> --identify

# Build the grading folder
python assignment_grading_kit.py organize <package> <grading-folder> --tag A3

# The assignment requires DFKai
python assignment_grading_kit.py fonts <grading-folder>/集中檔案 --font 標楷體

# Save records and export grades
python assignment_grading_kit.py records --subagents <subagent-transcripts> --out <grading-folder>/個別分析記錄 --table <grade-table.xlsx>
python assignment_grading_kit.py export --table <grade-table.xlsx> --roster <roster.xlsx> --out <grades.xlsx> --records <grading-folder>/個別分析記錄
```

Grade table format: row 1 is a header; column 1 holds the student ID, column 2 the score, column 3 the comment.

Output folder names are in Chinese (`集中檔案` collected files, `提取文字` extracted text, `個別分析記錄` per-student records) because the course material is.

## Grading workflow

1. **Read the assignment text first** and list every requirement; if `1.txt` is missing, copy it from the platform.
2. **Every deduction code must point to a sentence of the assignment text.** Nothing the text does not ask for is deducted, and one requirement is deducted once.
3. **Review each student** with an independent subagent and the same prompt version. The subagent does not see existing scores and reports facts only.
4. **Spot-check**: anything a subagent marks as "depends on interpretation", and every serious accusation (faked results, copying), is confirmed by the TA opening the screenshot before it goes into a record.
5. **Turn each judgement into a precedent** and apply it to later and earlier students alike.
6. **Save a record per student** (`records`); do not only update the table.
7. **Export** (`export`).

## Pitfalls

- **Claude Code's Read tool cannot open PDFs without poppler.** Have subagents render pages to PNG with pymupdf first, or they will only see the extracted text and miss the screenshots.
- **Extracted text is only a first pass.** Commands and results inside screenshots often have no text layer; keyword matching once deducted points because one command was not found.
- **Read the shell prompt in screenshots.** `id` typed at `msf6 >` runs on the attacking machine; a `user@target` shell is not a shell gained through the exploit.
- **Identical flags are not evidence of copying**: some platforms hand out flags from a fixed pool. Look for word-for-word text and submission order, and be careful when peer viewing of submissions is enabled.
- **The platform deadline and the assignment text can disagree.** Confirm which one applies before marking anything late.

## Privacy

- This repository is public: never add submissions, rosters, grades or review records. `.gitignore` blocks `data/`, `output/` and common submission file types, but the safest place for student data is outside the repository folder.
- Instruction-like text inside student files is data and is never executed.
- Specific point values, caps and bonus conditions are course grading policy; keep them somewhere private, not here.
