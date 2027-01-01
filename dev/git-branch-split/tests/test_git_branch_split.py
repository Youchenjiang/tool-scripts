"""Run with: python -m unittest discover -s tests"""

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "git_branch_split.py"


class SplitTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name) / "repo"
        self.repo.mkdir()
        self.rules = Path(tmp.name) / "rules.json"
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.local")
        self.commit("base", {"README.md": "base\n"})
        self.git("switch", "-q", "-c", "mixed")
        self.write_rules()

    def git(self, *args):
        return subprocess.run(["git", "-C", str(self.repo), *args], check=True,
                              capture_output=True, encoding="utf-8").stdout.strip()

    def commit(self, subject, files):
        for name, text in files.items():
            path = self.repo / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", subject)
        return self.git("rev-parse", "HEAD")

    def write_rules(self, overrides=None):
        self.rules.write_text(json.dumps({
            "categories": {
                "docs": {"branch": "topic/docs", "paths": ["docs/"]},
                "app": {"branch": "topic/app", "paths": ["app/"]},
            },
            "overrides": overrides or {},
        }), encoding="utf-8")

    def tool(self, *args):
        return subprocess.run([sys.executable, str(SCRIPT), "--repo", str(self.repo), *args],
                              capture_output=True, encoding="utf-8")

    def split(self, *extra):
        return self.tool("split", "mixed", "--rules", str(self.rules), *extra)

    def branches(self):
        return self.git("branch", "--format=%(refname:short)").splitlines()

    def test_split_keeps_order_and_checkout(self):
        self.commit("d1", {"docs/筆記.md": "1\n"})
        self.commit("a1", {"app/x.py": "1\n"})
        self.commit("d2", {"docs/筆記.md": "2\n"})
        result = self.split("--apply")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.git("log", "--format=%s", "main..topic/docs"), "d2\nd1")
        self.assertEqual(self.git("log", "--format=%s", "main..topic/app"), "a1")
        self.assertEqual(self.git("branch", "--show-current"), "mixed")
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.assertEqual(len(self.git("worktree", "list").splitlines()), 1)

    def test_dry_run_creates_nothing(self):
        self.commit("d1", {"docs/a.md": "1\n"})
        self.assertEqual(self.split().returncode, 0)
        self.assertEqual(self.branches(), ["main", "mixed"])

    def test_cross_category_needs_override(self):
        sha = self.commit("both", {"docs/a.md": "1\n", "app/x.py": "1\n"})
        self.assertEqual(self.split("--apply").returncode, 2)
        self.assertEqual(self.branches(), ["main", "mixed"])
        self.write_rules({sha: "docs"})
        self.assertEqual(self.split("--apply").returncode, 0)

    def test_unmatched_path_is_refused(self):
        self.commit("other", {"misc.txt": "1\n"})
        result = self.split("--apply")
        self.assertEqual(result.returncode, 2)
        self.assertIn("no rule for: misc.txt", result.stdout)

    def test_conflict_creates_no_branch(self):
        self.commit("app base", {"app/x.py": "1\n"})
        sha = self.commit("moved to docs", {"app/x.py": "2\n"})
        self.write_rules({sha: "docs"})
        self.assertEqual(self.split("--apply").returncode, 2)
        self.assertEqual(self.branches(), ["main", "mixed"])
        self.assertEqual(len(self.git("worktree", "list").splitlines()), 1)

    def test_existing_branch_is_not_moved(self):
        self.commit("d1", {"docs/a.md": "1\n"})
        self.git("branch", "topic/docs", "main")
        self.assertEqual(self.split("--apply").returncode, 2)
        self.assertEqual(self.git("rev-parse", "topic/docs"), self.git("rev-parse", "main"))

    def test_scan_finds_deleted_dump(self):
        self.assertEqual(self.tool("scan", "mixed").returncode, 0)
        self.commit("oops", {"database/dump.sql": "data\n"})
        self.git("rm", "-q", "database/dump.sql")
        self.git("commit", "-q", "-m", "remove")
        result = self.tool("scan", "mixed")
        self.assertEqual(result.returncode, 1)
        self.assertIn("database/dump.sql", result.stdout)


if __name__ == "__main__":
    unittest.main()
