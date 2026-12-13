#!/usr/bin/env python3
"""automation/project-scaffold/tests/test_scaffold_e2e.py

End-to-end integration tests for Youchen project scaffolding engine.
Validates zero cross-ecosystem contamination, archetype coverage, Jitter determinism, and test passing.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

# Add project-scaffold directory to path
CURRENT_DIR = Path(__file__).resolve().parent
SCAFFOLD_DIR = CURRENT_DIR.parent
if str(SCAFFOLD_DIR) not in sys.path:
    sys.path.insert(0, str(SCAFFOLD_DIR))

from scaffold_engine import calculate_jitter_cron, render_flow_blocks, scaffold


class TestScaffoldEngineE2E(unittest.TestCase):
    def setUp(self) -> None:
        self.temp_dir = tempfile.mkdtemp(prefix="test_scaffold_e2e_")
        self.target_path = Path(self.temp_dir)

    def tearDown(self) -> None:
        shutil.rmtree(self.temp_dir, ignore_errors=True)

    def test_backend_python_zero_node_pollution(self) -> None:
        """backend-python must produce zero Node/npm artifacts."""
        ctx = scaffold(
            target_dir=self.target_path,
            archetype="backend-python",
            project_name="CleanPythonApp",
        )
        self.assertEqual(ctx.ecosystem, "python")

        # Zero Node.js footprint assertions
        self.assertFalse((self.target_path / "package.json").exists())
        self.assertFalse((self.target_path / "package-lock.json").exists())
        self.assertFalse((self.target_path / "eslint.config.mjs").exists())
        self.assertFalse((self.target_path / "scripts" / "install-hooks.mjs").exists())

        # Python artifacts assertions
        self.assertTrue((self.target_path / "scripts" / "install-hooks.py").exists())
        self.assertTrue((self.target_path / "environment.yml").exists())

        # CI workflow inspection
        ci_content = (self.target_path / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
        self.assertIn("Setup Python", ci_content)
        self.assertIn("ruff check", ci_content)
        self.assertNotIn("setup-node", ci_content)
        self.assertIn("cancel-in-progress: ${{ github.event_name == 'pull_request' }}", ci_content)

        # project.json inspection
        pj_data = json.loads((self.target_path / "tools" / "project.json").read_text(encoding="utf-8"))
        self.assertEqual(pj_data["ecosystem"], "python")
        self.assertEqual(pj_data["release"]["strategy"], "python-version")

    def test_backend_node_includes_node_tooling(self) -> None:
        """backend-node must properly scaffold Node/npm tooling."""
        ctx = scaffold(
            target_dir=self.target_path,
            archetype="backend-node",
            project_name="NodeApp",
        )
        self.assertEqual(ctx.ecosystem, "node")
        self.assertTrue((self.target_path / "scripts" / "install-hooks.mjs").exists())
        self.assertFalse((self.target_path / "scripts" / "install-hooks.py").exists())

        ci_content = (self.target_path / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
        self.assertIn("Setup Node.js", ci_content)
        self.assertNotIn("Setup Python", ci_content)

    def test_all_archetypes_scaffold_successfully(self) -> None:
        """All archetypes defined in presets.json must scaffold without error."""
        presets_file = SCAFFOLD_DIR / "presets.json"
        config = json.loads(presets_file.read_text(encoding="utf-8"))
        for arch_key in config.get("archetypes", {}):
            with tempfile.TemporaryDirectory(prefix=f"arch_{arch_key}_") as arch_temp:
                arch_path = Path(arch_temp)
                ctx = scaffold(target_dir=arch_path, archetype=arch_key, project_name=f"Test_{arch_key}")
                self.assertTrue((arch_path / "AGENTS.md").exists())
                self.assertTrue((arch_path / "MEMORY.md").exists())
                self.assertTrue((arch_path / "tools" / "project.json").exists())
                self.assertTrue((arch_path / ".github" / "workflows" / "ci.yml").exists())

    def test_render_flow_blocks_keeps_only_matching_flow(self) -> None:
        """Flow blocks render for the matching flow only and leave no markers behind."""
        text = "a\n<!-- flow:pr -->\nPR rule\n<!-- /flow -->\n<!-- flow:direct-push -->\nTrunk rule\n<!-- /flow -->\nb\n"
        self.assertEqual(render_flow_blocks(text, "pr"), "a\nPR rule\nb\n")
        self.assertEqual(render_flow_blocks(text, "direct-push"), "a\nTrunk rule\nb\n")
        self.assertEqual(render_flow_blocks("plain\n", "pr"), "plain\n")

    def test_authorization_gate_matches_flow(self) -> None:
        """direct-push projects get the trunk gate; PR projects keep the feature-branch/merge gate."""
        scaffold(target_dir=self.target_path, archetype="script-tool", project_name="TrunkTool")
        trunk = (self.target_path / "AGENTS.md").read_text(encoding="utf-8")
        self.assertIn("Tier 3 (Trunk Commit & Push)", trunk)
        self.assertNotIn("Branch Mutation / Remote Feature Push", trunk)
        self.assertNotIn("<!-- flow", trunk)

        with tempfile.TemporaryDirectory(prefix="pr_flow_") as pr_temp:
            pr_path = Path(pr_temp)
            scaffold(target_dir=pr_path, archetype="minimal", project_name="PrTool")
            pr_rules = (pr_path / "AGENTS.md").read_text(encoding="utf-8")
            self.assertIn("Branch Mutation / Remote Feature Push", pr_rules)
            self.assertNotIn("Tier 3 (Trunk Commit & Push)", pr_rules)
            self.assertNotIn("<!-- flow", pr_rules)

    def test_jitter_determinism_and_staggering(self) -> None:
        """Jitter cron calculation must be deterministic for the same name."""
        cron1 = calculate_jitter_cron("ProjectAlpha")
        cron2 = calculate_jitter_cron("ProjectAlpha")
        self.assertEqual(cron1, cron2)

        # Different projects should yield staggered schedules
        cron_beta = calculate_jitter_cron("ProjectBetaXYZ123")
        self.assertIn("*", cron_beta["monthly"])
        self.assertIn("*", cron_beta["weekly"])

    def test_release_override_options(self) -> None:
        """Release strategies can be overridden to none or github-tag."""
        scaffold(
            target_dir=self.target_path,
            archetype="minimal",
            no_release=True,
            project_name="NoReleaseApp",
        )
        pj_data = json.loads((self.target_path / "tools" / "project.json").read_text(encoding="utf-8"))
        self.assertEqual(pj_data["release"]["strategy"], "none")
        self.assertFalse((self.target_path / "VERSION").exists())

        with tempfile.TemporaryDirectory() as tag_dir:
            scaffold(
                target_dir=Path(tag_dir),
                archetype="minimal",
                release="github-tag",
                project_name="TagApp",
            )
            self.assertTrue((Path(tag_dir) / "VERSION").exists())
            self.assertEqual((Path(tag_dir) / "VERSION").read_text(encoding="utf-8").strip(), "0.1.0")

    def test_install_hooks_python_execution(self) -> None:
        """Test that install-hooks.py successfully installs hooks into .git/hooks/."""
        scaffold(target_dir=self.target_path, archetype="backend-python", project_name="HooksTest")
        # Initialize a mock git repo
        git_dir = self.target_path / ".git"
        git_dir.mkdir(parents=True, exist_ok=True)

        script_path = self.target_path / "scripts" / "install-hooks.py"
        res = subprocess.run([sys.executable, str(script_path)], cwd=self.target_path, capture_output=True, text=True, encoding="utf-8", errors="replace")
        self.assertEqual(res.returncode, 0, f"install-hooks.py failed: {res.stderr}")
        self.assertTrue((git_dir / "hooks" / "commit-msg").exists())
        self.assertTrue((git_dir / "hooks" / "pre-push").exists())

    def test_policy_workflow_only_runs_pr_body_check_when_tool_is_deployed(self) -> None:
        """policy.yml must not call tools/pr_preflight.py in a repo that does not ship it."""
        direct = self.target_path / "direct"
        scaffold(target_dir=direct, archetype="script-tool", project_name="DirectRepo", flow="direct-push", no_features=True)
        policy = (direct / ".github" / "workflows" / "policy.yml").read_text(encoding="utf-8")
        self.assertFalse((direct / "tools" / "pr_preflight.py").exists())
        self.assertNotIn("pr_preflight.py --check-body", policy)
        self.assertNotIn("PR_BODY_CONTRACT", policy)
        self.assertIn("actions/github-script", policy)

        pr_flow = self.target_path / "pr"
        scaffold(target_dir=pr_flow, archetype="backend-python", project_name="PrRepo", flow="pr", no_features=True)
        policy = (pr_flow / ".github" / "workflows" / "policy.yml").read_text(encoding="utf-8")
        self.assertTrue((pr_flow / "tools" / "pr_preflight.py").exists())
        self.assertIn("pr_preflight.py --check-body", policy)
        self.assertNotIn("PR_BODY_CONTRACT", policy)

    def test_scaffolded_project_tests_pass(self) -> None:
        """Generated project tests must pass 100% when executed in the scaffolded project."""
        scaffold(
            target_dir=self.target_path,
            archetype="backend-python",
            project_name="SelfCheckApp",
            no_features=True,  # Avoid env_tool which needs actual conda/mamba CLI
        )
        res = subprocess.run(
            [sys.executable, "-m", "unittest", "discover", "-s", "tests", "-p", "test_*.py"],
            cwd=self.target_path,
            capture_output=True,
            text=True, encoding="utf-8", errors="replace",
        )
        self.assertEqual(res.returncode, 0, f"Scaffolded project test discovery failed:\n{res.stderr}\n{res.stdout}")

    def test_script_tool_bot_pr_exempt_policy(self) -> None:
        """script-tool archetype enables bot-pr-exempt and guards missing pr_preflight.py."""
        scaffold(
            target_dir=self.target_path,
            archetype="script-tool",
            project_name="ScriptToolBotCheck",
        )
        policy = (self.target_path / ".github" / "workflows" / "policy.yml").read_text(encoding="utf-8")
        self.assertIn("if [ -f base/tools/pr_preflight.py ]", policy)
        self.assertIn("github.event.pull_request.user.type != 'Bot'", policy)
        self.assertIn("const exemptBotPr = true;", policy)


if __name__ == "__main__":
    unittest.main()
