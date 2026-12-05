"""Tests of the gate's pure parts: python3 -m unittest scripts/pr_gate_test.py"""

import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import pr_gate  # noqa: E402


class PlanTest(unittest.TestCase):
    def test_names_are_unique_and_categorised(self):
        for scope in ("quick", "full"):
            names = [stage.name for stage in pr_gate.stages_for(scope)]
            self.assertEqual(len(names), len(set(names)))
            for name in names:
                category, _, detail = name.partition(": ")
                self.assertTrue(category.isupper() and detail, name)

    def test_full_extends_quick(self):
        quick = pr_gate.stages_for("quick")
        full = pr_gate.stages_for("full")
        self.assertEqual(full[: len(quick)], quick)
        self.assertIn("TEST: js", [stage.name for stage in full])

    def test_integration_runs_follow_ci(self):
        workflow = (
            "        run: |\n"
            "          moon build . --target native\n"
            "          moon run tests/integration/a.mbtx _build/x.exe\n"
            "          moon run tests/integration/b-c.mbtx _build/y.exe\n"
            "          moon run tests/integration/a.mbtx _build/x.exe\n"
            "        run: moon run tests/integration/workflows\n"
        )
        self.assertEqual(
            pr_gate.integration_runs(workflow),
            [("tests/integration/a.mbtx", "_build/x.exe"), ("tests/integration/b-c.mbtx", "_build/y.exe")],
        )
        for script, _ in pr_gate.integration_runs(pr_gate.CI_WORKFLOW.read_text()):
            self.assertTrue((pr_gate.ROOT / script).exists(), script)

    def test_select_only_and_from(self):
        plan = pr_gate.stages_for("quick")
        only = pr_gate.select(plan, ["cram"], None)
        self.assertEqual([stage.name for stage in only], ["CRAM: CLI docs", "CRAM: TUI docs"])
        tail = pr_gate.select(plan, [], "integration: subagents")
        self.assertEqual(tail[0].name, "INTEGRATION: subagents")
        with self.assertRaises(ValueError):
            pr_gate.select(plan, [], "no such stage")
        with self.assertRaises(ValueError):
            pr_gate.select(plan, ["no such stage"], None)

    def test_format_duration(self):
        self.assertEqual(pr_gate.format_duration(4.4), "4s")
        self.assertEqual(pr_gate.format_duration(125), "2m 05s")


class LockTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.lock = Path(self.dir.name) / "sub" / "gate.lock"

    def tearDown(self):
        self.dir.cleanup()

    def test_free_lock_is_taken(self):
        self.assertTrue(pr_gate.acquire(self.lock, "test"))
        self.assertEqual(json.loads(self.lock.read_text())["pid"], os.getpid())

    def test_live_holder_refuses(self):
        self.lock.parent.mkdir(parents=True)
        self.lock.write_text(json.dumps({"pid": os.getpid(), "started": "now", "command": "other"}))
        self.assertFalse(pr_gate.acquire(self.lock, "test"))

    def test_dead_or_damaged_holder_is_taken_over(self):
        self.lock.parent.mkdir(parents=True)
        for text in ("not json", json.dumps({"pid": 2**22 + 12345, "started": "then", "command": "gone"})):
            self.lock.write_text(text)
            self.assertTrue(pr_gate.acquire(self.lock, "test"))
            self.lock.unlink()

    def test_isolated_environment_keeps_moon_home(self):
        env = pr_gate.environment(Path("/tmp/h"))
        self.assertEqual(env["HOME"], "/tmp/h")
        self.assertIn("MOON_HOME", env)
        self.assertEqual(pr_gate.environment(None).get("HOME"), os.environ.get("HOME"))


if __name__ == "__main__":
    unittest.main()
