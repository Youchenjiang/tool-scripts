#!/usr/bin/env python3
"""Split one mixed git branch into several topic branches, by file path.

Local only: it never pushes, never moves an existing branch, and does not touch
your current checkout (cherry-picks run in a temporary worktree).
"""

import argparse
import fnmatch
import json
import subprocess
import sys
import tempfile
from collections import Counter, OrderedDict
from pathlib import Path

RISKY_PATHS = [
    "*.sql", "*.sql.gz", "*.dump", "*.bak", "*.sqlite", "*.sqlite3", "*.db",
    ".env", ".env.*", "*.pem", "*.key", "*.pfx", "*.p12", "id_rsa", "id_ed25519",
    "*cookie*.txt", "*credential*", "*secret*",
]
SAFE_PATHS = ["*.example", "*.sample", "*.template", "*.md"]


class SplitError(Exception):
    """An expected failure, shown to the user without a traceback."""


class Repo:
    def __init__(self, path):
        self.path = str(path)

    def run(self, *args, check=True, stdin=None):
        # Bytes, not text mode: Windows would turn "\n" on stdin into "\r\n".
        proc = subprocess.run(
            ["git", "-C", self.path, *args],
            input=None if stdin is None else stdin.encode("utf-8", "surrogateescape"),
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        )
        proc.stdout = proc.stdout.decode("utf-8", "surrogateescape")
        proc.stderr = proc.stderr.decode("utf-8", "replace")
        if check and proc.returncode != 0:
            detail = (proc.stderr or proc.stdout).strip()
            raise SplitError(f"git {args[0]} failed: {detail}")
        return proc

    def out(self, *args, **kwargs):
        return self.run(*args, **kwargs).stdout.strip()

    def commit(self, ref):
        return self.out("rev-parse", "--verify", "--end-of-options", f"{ref}^{{commit}}")


def matches(path, pattern):
    if pattern.endswith("/"):
        return path.startswith(pattern)
    return fnmatch.fnmatchcase(path, pattern)


def load_rules(path):
    try:
        rules = json.loads(Path(path).read_text(encoding="utf-8"))
        categories = rules["categories"]
        branches = [c["branch"] for c in categories.values()]
        for cat in categories.values():
            if not isinstance(cat["paths"], list):
                raise SplitError("each category's 'paths' must be a list")
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as exc:
        raise SplitError(f"cannot use rules file {path}: {exc!r}") from exc
    if len(set(branches)) != len(branches):
        raise SplitError("two categories use the same branch name")
    unknown = set(rules.get("overrides", {}).values()) - set(categories)
    if unknown:
        raise SplitError(f"overrides name unknown categories: {sorted(unknown)}")
    return rules


def category_of(path, rules):
    for name, cat in rules["categories"].items():
        if any(matches(path, p) for p in cat["paths"]):
            return name
    return None


def read_commits(repo, start, source, rules):
    overrides = {repo.commit(h): c for h, c in rules.get("overrides", {}).items()}
    lines = repo.out("rev-list", "--reverse", "--topo-order", "--parents",
                     f"{start}..{source}").splitlines()
    commits = []
    for line in lines:
        sha, *parents = line.split()
        # -z keeps non-ASCII paths unquoted; --no-renames shows both sides of a move.
        raw = repo.run("diff-tree", "-r", "--root", "--no-commit-id", "--name-only",
                       "--no-renames", "-z", sha).stdout
        files = [f for f in raw.split("\0") if f]
        cats = list(OrderedDict.fromkeys(category_of(f, rules) for f in files))
        target = overrides.get(sha) or (cats[0] if len(cats) == 1 else None)
        commits.append({
            "sha": sha, "merge": len(parents) > 1, "files": files, "cats": cats,
            "target": target, "subject": repo.out("log", "-1", "--format=%s", sha),
        })
    stray = set(overrides) - {c["sha"] for c in commits}
    if stray:
        raise SplitError(f"overrides name commits outside the range: {sorted(stray)}")
    return commits


def analyze(repo, base, source, rules):
    base_sha, source_sha = repo.commit(base), repo.commit(source)
    start = repo.out("merge-base", base_sha, source_sha)
    ahead = repo.out("rev-list", "--count", f"{start}..{base_sha}")
    commits = read_commits(repo, start, source_sha, rules)

    print(f"{len(commits)} commits on {source} since {start[:8]}; "
          f"{base} has {ahead} newer commit(s)")
    merged = repo.run("merge-tree", "--write-tree", base_sha, source_sha, check=False)
    if merged.returncode not in (0, 1):
        raise SplitError(f"git merge-tree failed (needs git 2.38+): {merged.stderr.strip()}")
    print(f"Merging {source} into {base}: "
          f"{'no conflicts' if merged.returncode == 0 else 'CONFLICTS'}")

    counts = Counter(c["target"] for c in commits)
    print("\nCommits per category:")
    for name, cat in rules["categories"].items():
        print(f"  {counts[name]:4}  {name} -> {cat['branch']}")

    problems = [c for c in commits if c["merge"] or c["target"] is None]
    if problems:
        print(f"\nNeeds a decision ({len(problems)}):")
        for c in problems:
            why = "merge commit" if c["merge"] else (
                " + ".join(x or "UNMATCHED" for x in c["cats"]) or "empty commit")
            print(f"  {c['sha'][:10]}  [{why}]  {c['subject']}")
            for f in [f for f in c["files"] if category_of(f, rules) is None][:5]:
                print(f"      no rule for: {f}")

    owners = {}
    for c in commits:
        for f in c["files"]:
            owners.setdefault(f, set()).add(c["target"] or "undecided")
    shared = {f: o for f, o in owners.items() if len(o) > 1}
    if shared:
        print(f"\nFiles changed by more than one category ({len(shared)}), "
              "cherry-picks may conflict:")
        for f, o in sorted(shared.items()):
            print(f"  {f}  ({', '.join(sorted(o))})")
    return start, source_sha, commits, problems


def cherry_pick(repo, start, groups):
    """Return the tip commit per category, built in a throwaway worktree."""
    tips = {}
    with tempfile.TemporaryDirectory(prefix="git-branch-split-") as tmp:
        tree = Path(tmp) / "work"
        repo.run("worktree", "add", "--detach", str(tree), start)
        work = Repo(tree)
        try:
            for name, shas in groups.items():
                work.run("checkout", "--detach", start)
                for i in range(0, len(shas), 100):  # stay under the Windows argv limit
                    try:
                        work.run("cherry-pick", "--allow-empty",
                                 "--keep-redundant-commits", *shas[i:i + 100])
                    except SplitError as exc:
                        at = work.run("rev-parse", "CHERRY_PICK_HEAD", check=False)
                        raise SplitError(
                            f"category '{name}' stopped at {at.stdout.strip()[:10]}; "
                            f"no branch was created.\n{exc}") from exc
                tips[name] = work.out("rev-parse", "HEAD")
        finally:
            repo.run("worktree", "remove", "--force", str(tree), check=False)
    return tips


def merged_tree(repo, start, tips):
    """Merge every tip in memory and return the resulting tree hash."""
    current = start
    for tip in tips:
        proc = repo.run("merge-tree", "--write-tree", current, tip, check=False)
        if proc.returncode != 0:
            raise SplitError("the split branches do not merge cleanly with each other")
        tree = proc.stdout.split()[0]
        current = repo.out("commit-tree", tree, "-p", current, "-p", tip,
                           "-m", "git-branch-split verification")
    return repo.out("rev-parse", f"{current}^{{tree}}")


def split(repo, args, rules):
    start, source_sha, commits, problems = analyze(repo, args.base, args.source, rules)
    if problems:
        raise SplitError("resolve the commits listed above first (paths or overrides; "
                         "merge commits are not supported)")
    groups = OrderedDict()
    for name in rules["categories"]:
        shas = [c["sha"] for c in commits if c["target"] == name]
        if shas:
            groups[name] = shas
    if not groups:
        raise SplitError("nothing to split")
    branches = {name: rules["categories"][name]["branch"] for name in groups}
    for branch in branches.values():
        repo.run("check-ref-format", "--branch", branch)
        if repo.run("show-ref", "--verify", "--quiet", f"refs/heads/{branch}",
                    check=False).returncode == 0:
            raise SplitError(f"branch {branch} already exists")
    if not args.apply:
        print("\nDry run: nothing was created. Add --apply to create the branches.")
        return

    tips = cherry_pick(repo, start, groups)
    want = repo.out("rev-parse", f"{source_sha}^{{tree}}")
    got = merged_tree(repo, start, tips.values())
    if got != want:
        raise SplitError(f"merged result {got[:10]} differs from {args.source} "
                         f"{want[:10]}; no branch was created")
    repo.run("update-ref", "--stdin", stdin="".join(
        f"create refs/heads/{branches[n]} {tip}\n" for n, tip in tips.items()))
    print(f"\nVerified: the merged branches equal {args.source} (tree {want[:10]}).")
    for name, tip in tips.items():
        print(f"  created {branches[name]} at {tip[:10]} ({len(groups[name])} commits)")
    print("Nothing was pushed. Run 'scan' on each branch before you publish it.")


def scan(repo, refs, max_mb):
    """List risky or large files anywhere in the history a push would publish."""
    shas = [repo.commit(r) for r in refs]
    listing = repo.run("rev-list", "--objects", *shas).stdout
    named = [line.split(" ", 1) for line in listing.splitlines() if " " in line]
    info = repo.run("cat-file", "--batch-check=%(objecttype) %(objectsize)",
                    stdin="".join(f"{sha}\n" for sha, _ in named)).stdout.splitlines()
    hits = {}
    for (sha, path), line in zip(named, info):
        kind, size = line.split()
        if kind != "blob":
            continue
        name = path.rsplit("/", 1)[-1].lower()
        reasons = []
        if (any(fnmatch.fnmatchcase(name, p) for p in RISKY_PATHS)
                and not any(fnmatch.fnmatchcase(name, p) for p in SAFE_PATHS)):
            reasons.append("risky name")
        if int(size) > max_mb * 1024 * 1024:
            reasons.append("large")
        if reasons:
            hits[path] = (max(int(size), hits.get(path, (0,))[0]), ", ".join(reasons))
    if not hits:
        print("No risky file names or large files in the history. File contents were "
              "not checked: also run a secret scanner such as TruffleHog.")
        return 0
    print(f"{len(hits)} file(s) in the history to check before publishing, "
          "including files that were deleted later:")
    for path, (size, why) in sorted(hits.items()):
        print(f"  {size / 1024:10.1f} KB  {path}  [{why}]")
    return 1


def main(argv=None):
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", default=".", help="repository path (default: .)")
    sub = parser.add_subparsers(dest="command", required=True)
    for name, text in (("analyze", "classify commits; read-only"),
                       ("split", "create the topic branches (dry run without --apply)")):
        p = sub.add_parser(name, help=text)
        p.add_argument("source", help="the mixed branch")
        p.add_argument("--base", default="main")
        p.add_argument("--rules", required=True, help="JSON rules file")
        if name == "split":
            p.add_argument("--apply", action="store_true")
    p = sub.add_parser("scan", help="find risky files in the full history of refs")
    p.add_argument("refs", nargs="+")
    p.add_argument("--max-mb", type=float, default=5)
    args = parser.parse_args(argv)

    repo = Repo(args.repo)
    try:
        if args.command == "scan":
            return scan(repo, args.refs, args.max_mb)
        rules = load_rules(args.rules)
        if args.command == "analyze":
            analyze(repo, args.base, args.source, rules)
        else:
            split(repo, args, rules)
    except SplitError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
