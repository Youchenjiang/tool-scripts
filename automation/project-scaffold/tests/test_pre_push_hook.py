#!/usr/bin/env python3
"""
Integration tests for the template pre-push hook's bootstrap rule.

Each test pushes to a local bare repository, so no network access is needed.
"""
from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TEMPLATES = Path(__file__).resolve().parent.parent / "templates"
HOOK = TEMPLATES / "git" / "hooks" / "pre-push"
LINT = TEMPLATES / "tools" / "lint_commits.py"


def git(cwd: Path, *args: str, check: bool = True) -> subprocess.CompletedProcess:
    env = dict(os.environ)
    # GIT_DIR and friends: a hook running these tests from a linked worktree exports
    # them, and the fixtures must build their own repositories, not touch that one
    for key in ("ALLOW_DIRECT_PUSH", "PR_BODY_FILE", "CLICKRA_PR_BODY_FILE",
                "GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
                "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_COMMON_DIR"):
        env.pop(key, None)
    # the hook looks for a real interpreter itself; python on PATH may be a stub
    env.setdefault("HOOK_PYTHON", sys.executable)
    return subprocess.run(
        ["git", "-c", "user.name=Test", "-c", "user.email=test@example.local",
         "-c", "init.defaultBranch=main", *args],
        cwd=cwd, env=env, capture_output=True, text=True, encoding="utf-8", check=check,
    )


@unittest.skipUnless(shutil.which("git"), "git is required")
class TestPrePushBootstrap(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="test_pre_push_"))
        self.remote = self.tmp / "remote.git"
        git(self.tmp, "init", "--bare", str(self.remote))
        self.work = self.tmp / "work"
        self.work.mkdir()
        git(self.work, "init")
        hooks = self.work / ".git" / "hooks"
        shutil.copy2(HOOK, hooks / "pre-push")
        # git skips a non-executable hook on POSIX, which would make every push pass
        (hooks / "pre-push").chmod(0o755)
        (self.work / "tools").mkdir()
        shutil.copy2(LINT, self.work / "tools" / "lint_commits.py")
        git(self.work, "remote", "add", "origin", str(self.remote))

    def tearDown(self) -> None:
        shutil.rmtree(self.tmp, ignore_errors=True)

    def commit(self, message: str, name: str = "README.md") -> None:
        path = self.work / name
        path.write_text(path.read_text(encoding="utf-8") + "x\n" if path.exists() else "x\n", encoding="utf-8")
        git(self.work, "add", "-A")
        git(self.work, "commit", "-m", message)

    def push(self, refspec: str = "main:main") -> subprocess.CompletedProcess:
        return git(self.work, "push", "origin", refspec, check=False)

    def seed_remote_branch(self, branch: str) -> None:
        """Create a branch on the remote without running the hook under test."""
        git(self.work, "push", "--no-verify", "origin", f"main:{branch}")

    def test_first_push_to_empty_remote_is_allowed(self) -> None:
        self.commit("chore(setup): scaffold project from the minimal template")
        res = self.push()
        self.assertEqual(0, res.returncode, res.stderr)
        self.assertIn("Bootstrap push", res.stdout + res.stderr)

    def test_bootstrap_push_lints_every_commit(self) -> None:
        self.commit("Update stuff")
        self.commit("chore(setup): scaffold project from the minimal template")
        res = self.push()
        output = res.stdout + res.stderr
        self.assertIn("Bootstrap push", output, "the push must get past the main/master rule")
        self.assertIn("Linting commits", output)
        self.assertNotEqual(0, res.returncode, "a bad first commit must still fail lint")

    def test_main_push_blocked_when_remote_has_other_branches(self) -> None:
        self.commit("chore(setup): scaffold project from the minimal template")
        self.seed_remote_branch("feat/existing-work")
        res = self.push()
        self.assertNotEqual(0, res.returncode)
        self.assertIn("prohibited", res.stderr)

    def test_main_push_blocked_when_remote_main_exists(self) -> None:
        self.commit("chore(setup): scaffold project from the minimal template")
        self.seed_remote_branch("main")
        self.commit("docs: add usage notes")
        res = self.push()
        self.assertNotEqual(0, res.returncode)
        self.assertIn("prohibited", res.stderr)

    def test_push_with_nothing_new_is_a_quiet_success(self) -> None:
        self.commit("chore(setup): scaffold project from the minimal template")
        self.assertEqual(0, self.push().returncode)
        res = self.push()  # Git runs the hook again, with empty stdin
        self.assertEqual(0, res.returncode, res.stderr)
        self.assertNotIn("ERROR", res.stderr)
        self.assertIn("up-to-date", res.stdout + res.stderr)

    def test_push_tags_with_no_new_tags_is_a_quiet_success(self) -> None:
        self.commit("chore(setup): scaffold project from the minimal template")
        self.assertEqual(0, self.push().returncode)
        res = git(self.work, "push", "--tags", "origin", check=False)
        self.assertEqual(0, res.returncode, res.stderr)
        self.assertNotIn("ERROR", res.stderr)

    def test_branch_deletion_is_still_blocked(self) -> None:
        self.commit("chore(setup): scaffold project from the minimal template")
        self.seed_remote_branch("feat/old")
        res = git(self.work, "push", "origin", ":refs/heads/feat/old", check=False)
        self.assertNotEqual(0, res.returncode)
        self.assertIn("[pre-push] ERROR", res.stderr)

    def test_real_push_after_a_noop_push_is_still_linted(self) -> None:
        self.commit("chore(setup): scaffold project from the minimal template")
        self.assertEqual(0, self.push().returncode)
        self.assertEqual(0, self.push().returncode)
        git(self.work, "config", "repo.directPush", "true")
        self.commit("Update stuff")
        res = self.push()
        self.assertNotEqual(0, res.returncode, res.stdout + res.stderr)
        self.assertIn("Linting commits", res.stdout + res.stderr)


if __name__ == "__main__":
    unittest.main()
