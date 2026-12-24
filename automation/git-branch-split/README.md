# Git Branch Split

[閱讀繁體中文版](README.zh-TW.md)

Splits one branch that mixes several topics into one branch per topic, based on
the files each commit changes. It works locally only: it never pushes, never
moves an existing branch, and leaves your current checkout alone.

**Requirements**: Python 3.8+ (standard library only), Git 2.38+.

## Usage

**1. Write a rules file.** Copy `rules.example.json` and edit it. The first
category that matches a path wins. A pattern ending in `/` matches everything
under that folder; any other pattern is a wildcard on the full path (`*` also
matches `/`).

**2. Analyze** (read-only). Shows the commits per category, whether the base
moved on, whether a direct merge would conflict, and what needs a decision.

```bash
python git_branch_split.py --repo path/to/repo analyze mixed-branch --base main --rules rules.json
```

If the merge has no conflicts and you don't need separate reviews, merging the
whole branch is simpler than splitting it.

**3. Resolve the listed commits.** Add a path rule for `UNMATCHED` files. For a
commit that spans categories, assign it as a whole in `overrides`:

```json
"overrides": { "1a2b3c4d": "course" }
```

**4. Split.** Without `--apply` this is a dry run.

```bash
python git_branch_split.py --repo path/to/repo split mixed-branch --base main --rules rules.json --apply
```

The commits are cherry-picked in their original order in a temporary worktree.
The new branches are created only if merging them together gives exactly the same
files as the original branch (same tree hash). On any failure, none is created.

**5. Scan before publishing.**

```bash
python git_branch_split.py --repo path/to/repo scan docs/course-materials
```

This lists database dumps, keys, `.env` files and large files anywhere in the
branch's full history, including commits it inherits from the base and files
deleted later. Pushing a branch publishes all of that history. The scan checks
names and sizes only, so run a secret scanner such as TruffleHog as well.

## Limits

- New branches start at the merge base, not at the newest commit of the base.
- Commits get new hashes; author, date and message are kept.
- Branches that contain merge commits are refused.
- If two categories change the same file, cherry-picks may conflict. `analyze`
  lists those files.

Exit codes: `0` success, `1` `scan` found something, `2` error.

## Tests

```bash
python -m unittest discover -s tests
```
