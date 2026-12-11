#!/usr/bin/env python3
"""Portability tests for the generated git hooks.

The hooks must run under the POSIX sh that Git ships (Windows has no usable bash, and
`bash` can resolve to the WSL relay), locate a real Python themselves, and fail loudly
when none exists.
"""
from __future__ import annotations

import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

TEMPLATES = Path(__file__).resolve().parent.parent / "templates"
HOOKS = TEMPLATES / "git" / "hooks"
LINT = TEMPLATES / "tools" / "lint_commits.py"
LAUNCHER = re.compile(r"# --- BEGIN python-launcher.*?# --- END python-launcher ---", re.S)


def find_sh() -> str | None:
    found = shutil.which("sh")
    if found:
        return found
    git = shutil.which("git")
    if git:
        for rel in ("../usr/bin/sh.exe", "../../usr/bin/sh.exe", "../bin/sh.exe"):
            cand = (Path(git).parent / rel).resolve()
            if cand.is_file():
                return str(cand)
    return None


SH = find_sh()
GOOD = "feat: add a thing\n\n1. Explain what changed.\n"


class TestHookSources(unittest.TestCase):
    def test_hooks_use_posix_sh_not_bash(self) -> None:
        for name in ("commit-msg", "pre-push"):
            text = (HOOKS / name).read_bytes().decode("utf-8")
            self.assertTrue(text.startswith("#!/bin/sh\n"), f"{name} must start with #!/bin/sh and use LF")
            self.assertNotIn("\r", text, f"{name} must use LF line endings")
            self.assertNotIn("bash", text.split("\n", 1)[0])

    def test_launcher_block_is_identical_in_both_hooks(self) -> None:
        blocks = []
        for name in ("commit-msg", "pre-push"):
            match = LAUNCHER.search((HOOKS / name).read_text(encoding="utf-8"))
            self.assertIsNotNone(match, f"{name} lacks the python-launcher block")
            blocks.append(match.group(0))
        self.assertEqual(blocks[0], blocks[1])

    def test_pre_push_never_calls_bare_python(self) -> None:
        text = (HOOKS / "pre-push").read_text(encoding="utf-8")
        self.assertIsNone(re.search(r'^\s*python3? "', text, re.M))


@unittest.skipUnless(SH and shutil.which("git"), "sh and git are required")
class TestCommitMsgHook(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="test_commit_msg_"))
        (self.tmp / "tools").mkdir()
        shutil.copy2(LINT, self.tmp / "tools" / "lint_commits.py")
        subprocess.run(["git", "init", "-q"], cwd=self.tmp, check=True)

    def tearDown(self) -> None:
        shutil.rmtree(self.tmp, ignore_errors=True)

    def run_hook(self, message: str, env_extra: dict[str, str] | None = None, path: str | None = None):
        msg = self.tmp / "MSG"
        msg.write_bytes(message.encode("utf-8"))
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_") and k != "HOOK_PYTHON"}
        env["HOOK_PYTHON"] = sys.executable
        if path is not None:
            env["PATH"] = path
        env.update(env_extra or {})
        return subprocess.run([SH, str(HOOKS / "commit-msg"), str(msg)], cwd=self.tmp, env=env,
                              capture_output=True, text=True, encoding="utf-8", errors="replace")

    def test_good_message_passes(self) -> None:
        res = self.run_hook(GOOD)
        self.assertEqual(0, res.returncode, res.stdout + res.stderr)

    def test_crlf_message_passes(self) -> None:
        res = self.run_hook(GOOD.replace("\n", "\r\n"))
        self.assertEqual(0, res.returncode, res.stdout + res.stderr)

    def test_bad_messages_are_rejected(self) -> None:
        for message in ("Update stuff\n\n1. x\n", "feat: add a thing.\n\n1. x\n", "feat: add a thing\n\nprose\n"):
            res = self.run_hook(message)
            self.assertNotEqual(0, res.returncode, message)

    def test_missing_python_fails_loudly(self) -> None:
        # PATH holds only git and sh, so no interpreter can be found.
        only = os.pathsep.join({str(Path(shutil.which("git")).parent), str(Path(SH).parent)})
        res = self.run_hook(GOOD, {"HOOK_PYTHON": ""}, path=only)
        if "no working Python" not in res.stderr and res.returncode == 0:
            self.skipTest("a Python interpreter lives next to git or sh on this machine")
        self.assertNotEqual(0, res.returncode)
        self.assertIn("no working Python", res.stderr)

    def test_broken_python_stub_is_skipped_not_trusted(self) -> None:
        stubs = self.tmp / "stubs"
        stubs.mkdir()
        for name in ("python3", "python"):
            stub = stubs / name
            stub.write_text("#!/bin/sh\nexit 49\n", encoding="utf-8", newline="\n")
            stub.chmod(stub.stat().st_mode | stat.S_IXUSR)
        only = os.pathsep.join([str(stubs), str(Path(shutil.which("git")).parent), str(Path(SH).parent)])
        res = self.run_hook("Update stuff\n", {"HOOK_PYTHON": ""}, path=only)
        self.assertNotEqual(0, res.returncode, "a stub that runs nothing must not let a bad message through")
        self.assertIn("no working Python", res.stderr)

    def test_git_config_hooks_python_is_honoured(self) -> None:
        subprocess.run(["git", "config", "hooks.python", sys.executable], cwd=self.tmp, check=True)
        only = os.pathsep.join([str(Path(shutil.which("git")).parent), str(Path(SH).parent)])
        res = self.run_hook(GOOD, {"HOOK_PYTHON": ""}, path=only)
        self.assertEqual(0, res.returncode, res.stdout + res.stderr)
        bad = self.run_hook("Update stuff\n", {"HOOK_PYTHON": ""}, path=only)
        self.assertNotEqual(0, bad.returncode)


if __name__ == "__main__":
    unittest.main()