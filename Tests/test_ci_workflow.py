#!/usr/bin/env python3
"""What .github/workflows/ci.yml runs on a debug build."""
from pathlib import Path
import os
import re
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]


def step(workflow, name):
    """The text of the step called `name`: from its `- name:` line to the next step's."""
    match = re.search(r"\n( +)- name: " + re.escape(name) + r"\n(.*?)(?=\n\1- |\n\S|\Z)", workflow, re.S)
    return match and match.group(0)


class CIWorkflowTests(unittest.TestCase):
    def test_the_scenario_on_the_debug_build_reports_its_budgets(self):
        # Budgets are a release build's numbers (the recorder costs 0.15-0.3 % of a core on debug, budget 0.1 %): the
        # step failed on all 13 runs before 8 Dec 2026, so a crash in the journey looked like every other run.
        ci = (ROOT / ".github/workflows/ci.yml").read_text()
        self.assertIn("scripts/build.sh debug", ci, "ci.yml no longer builds debug: give the Scenario step its budgets back")
        scenario = step(ci, "Scenario")
        self.assertIsNotNone(scenario, "ci.yml has no Scenario step")
        self.assertRegex(scenario, r"CRA_BUDGETS: report")


def needs(*paths, arch_code=""):
    """What scripts/ci-changes.sh says a change to `paths` needs: {"app": bool, "ios": bool, "arch": bool}.
    `arch_code` is a file whose diff touches #if arch(…), as the workflow finds it."""
    env = {**os.environ, "ARCH_CODE": arch_code}
    out = subprocess.run([str(ROOT / "scripts/ci-changes.sh")], input="".join(p + "\n" for p in paths),
                         capture_output=True, text=True, check=True, env=env).stdout
    return {k: v == "true" for k, v in (line.split("=", 1) for line in out.split())}


class CIChangesTests(unittest.TestCase):
    """Which macOS jobs a push or pull request takes (18 Dec 2026: jobs ran 5-14 min but waited 10-50 for a runner,
    and every run took four). A job left out must be one that can't fail on the change."""

    def test_a_swift_change_builds_the_mac_app_but_not_intel_or_the_iphone_on_its_own(self):
        self.assertEqual(needs("Sources/Cra/UI/PaneToolbarView.swift"), {"app": True, "ios": False, "arch": False})

    def test_cracore_builds_both_apps(self):
        self.assertEqual(needs("Packages/CraCore/Sources/CraCore/ToolbarAddressText.swift"),
                         {"app": True, "ios": True, "arch": False})

    def test_the_iphone_app_alone_skips_the_mac_builds(self):
        self.assertEqual(needs("iOS/Cra/App.swift"), {"app": False, "ios": True, "arch": False})

    def test_tests_and_text_build_nothing_but_still_run_tests(self):
        # The Tests job has no condition: it always runs.
        self.assertEqual(needs("Tests/Scenarios/a.scenario", "Packages/CraCore/Tests/CraCoreTests/A.swift", "docs/x.md"),
                         {"app": False, "ios": False, "arch": False})

    def test_engine_bridge_and_build_scripts_build_intel(self):
        for path in ("engine/chromium/cra/a.mm", "Sources/CraEngine/include/CraEngine.h", "scripts/build.sh", "Package.swift"):
            with self.subTest(path=path):
                self.assertTrue(needs(path)["arch"])
                self.assertTrue(needs(path)["app"])

    def test_code_for_one_cpu_builds_intel(self):
        self.assertTrue(needs("Sources/Cra/Services/Hardware.swift", arch_code="Sources/Cra/Services/Hardware.swift")["arch"])

    def test_the_workflow_itself_runs_everything(self):
        self.assertEqual(needs(".github/workflows/ci.yml"), {"app": True, "ios": True, "arch": True})
        self.assertEqual(needs("scripts/ci-changes.sh"), {"app": True, "ios": True, "arch": True})

    def test_ci_yml_gates_the_jobs_on_it_and_never_the_tests(self):
        ci = (ROOT / ".github/workflows/ci.yml").read_text()
        self.assertIn("scripts/ci-changes.sh", ci)
        body = ci[ci.index("\njobs:\n"):]
        heads = list(re.finditer(r"^  ([a-z-]+):$", body, re.M))
        jobs = {m.group(1): body[m.end():(heads[i + 1].start() if i + 1 < len(heads) else len(body))]
                for i, m in enumerate(heads)}
        self.assertNotIn("\n    if:", jobs["test"], "the Tests job must run on every change")
        self.assertIn("needs.changes.outputs.ios", jobs["iphone"])
        self.assertIn("needs.changes.outputs.app", jobs["build"])
        self.assertIn("needs.changes.outputs.arch", jobs["build-intel"])
        # Intel on main too only when the change can differ by CPU; once a day main builds everything.
        self.assertNotIn("github.event_name == 'push'", jobs["build-intel"])
        self.assertIn("schedule:", ci[:ci.index("\njobs:\n")])
        # ... in a concurrency group of its own, so a push to main never cancels it while it waits for a runner.
        self.assertIn("github.event_name == 'schedule' && '-daily'", ci[:ci.index("\njobs:\n")])
        self.assertIn("arch\\((x86_64|arm64)\\)", jobs["changes"])
        # The non-blocking launch checks run on main, where a failure is seen, not on every pull request.
        for name in ("Smoke test", "Scenario"):
            self.assertRegex(step(ci, name), r"if: github.event_name != 'pull_request'")


if __name__ == "__main__":
    unittest.main()
