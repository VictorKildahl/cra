#!/usr/bin/env python3
"""scripts/ci-unstarted-jobs.py: which finished CI runs .github/workflows/ci-retry.yml runs again. No network.

7 Dec 2026: most red CI runs on main were jobs GitHub never gave a macOS runner ("not acquired by Runner of type
hosted", no step run), rerun by hand. A run is retried only when those are all that kept it from passing.
"""
import importlib.util
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/ci-unstarted-jobs.py"
spec = importlib.util.spec_from_file_location("ci_unstarted_jobs", SCRIPT)
jobs_module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(jobs_module)
decide = jobs_module.decide


def job(name, conclusion, steps=None):
    return {"name": name, "conclusion": conclusion, "steps": steps if steps is not None else
            [{"name": "Set up job", "conclusion": "success"}, {"name": "Run", "conclusion": conclusion}]}


NO_RUNNER = []  # as GitHub lists a job no runner took: no steps at all


class Decide(unittest.TestCase):
    def test_a_run_whose_only_misses_had_no_runner_is_retried(self):
        retry, reason = decide([job("Tests", "success"), job("Build Cra.app", "cancelled", NO_RUNNER),
                                job("Build Cra.app (Intel)", "cancelled", NO_RUNNER), job("Drop superseded caches", "success")])
        self.assertTrue(retry)
        self.assertIn("Build Cra.app, Build Cra.app (Intel)", reason)

    def test_steps_that_never_ran_count_as_no_runner(self):
        steps = [{"name": "Set up job", "conclusion": None}, {"name": "Build", "conclusion": "skipped"}]
        self.assertTrue(decide([job("Tests", "success"), job("Build Cra.app", "cancelled", steps)])[0])

    def test_a_real_failure_is_not_retried_with_it(self):
        retry, reason = decide([job("Tests", "failure"), job("Build Cra.app", "cancelled", NO_RUNNER)])
        self.assertFalse(retry)
        self.assertIn("Tests", reason)

    def test_a_job_cancelled_while_running_is_not_retried(self):
        # A timeout or a cancel by hand: something ran, and a retry would only repeat it.
        retry, _ = decide([job("Tests", "cancelled"), job("Build Cra.app", "cancelled", NO_RUNNER)])
        self.assertFalse(retry)

    def test_a_timed_out_job_is_not_retried(self):
        self.assertFalse(decide([job("Tests", "timed_out"), job("Build Cra.app", "cancelled", NO_RUNNER)])[0])

    def test_a_run_that_passed_is_left_alone(self):
        retry, reason = decide([job("Tests", "success"), job("Build Cra.app", "success")])
        self.assertFalse(retry)
        self.assertIn("no job was left without a runner", reason)


def compared(*files, status="ahead"):
    return {"status": status, "files": [f if isinstance(f, dict) else {"filename": f} for f in files]}


class DocsOnly(unittest.TestCase):
    """24 Dec 2026: d1860c742's build had no runner, a docs commit came after it, and nothing built it."""

    def test_docs_after_the_commit_leave_it_uncovered(self):
        yes, reason = jobs_module.docs_only(compared("docs/testing.md", "README.md", "Packages/CraCore/NOTES.md", "LICENSE"))
        self.assertTrue(yes)
        self.assertIn("only gained docs", reason)

    def test_code_after_the_commit_has_a_run_of_its_own(self):
        yes, reason = jobs_module.docs_only(compared("docs/testing.md", "Sources/Cra/App/AppDelegate.swift"))
        self.assertFalse(yes)
        self.assertIn("AppDelegate.swift", reason)

    def test_a_file_moved_into_docs_changed_the_code(self):
        moved = {"filename": "docs/old.txt", "previous_filename": "scripts/old.txt"}
        self.assertFalse(jobs_module.docs_only(compared(moved))[0])

    def test_a_list_cut_short_or_another_history_is_no_answer(self):
        self.assertFalse(jobs_module.docs_only(compared(*[f"docs/{i}.md" for i in range(300)]))[0])
        self.assertFalse(jobs_module.docs_only(compared("docs/a.md", status="diverged"))[0])

    def test_docs_are_what_ci_ignores_on_main(self):
        ci = (SCRIPT.parents[1] / ".github/workflows/ci.yml").read_text()
        ignored = re.findall(r"paths-ignore: \[(.*)\]", ci)
        self.assertTrue(ignored)
        for line in ignored:
            self.assertEqual(tuple(re.findall(r"'([^']+)'", line)), jobs_module.DOCS)


class CommandLine(unittest.TestCase):
    def run_script(self, payload, *flags):
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump(payload, f)
        return subprocess.run([sys.executable, "-I", str(SCRIPT), *flags, f.name], capture_output=True, text=True)

    def test_docs_only_exits_0_for_docs_and_1_for_code(self):
        self.assertEqual(self.run_script(compared("docs/a.md"), "--docs-only").returncode, 0)
        self.assertEqual(self.run_script(compared("Package.swift"), "--docs-only").returncode, 1)

    def test_the_workflow_asks_before_it_gives_up(self):
        workflow = (SCRIPT.parents[1] / ".github/workflows/ci-retry.yml").read_text()
        self.assertIn("ci-unstarted-jobs.py --docs-only compare.json || exit 0", workflow)

    def test_exits_0_to_retry_and_1_not_to_reading_the_api_shape(self):
        yes = self.run_script({"total_count": 2, "jobs": [job("Tests", "success"), job("Build Cra.app", "cancelled", NO_RUNNER)]})
        self.assertEqual(yes.returncode, 0, yes.stdout + yes.stderr)
        self.assertIn("retrying", yes.stdout)
        no = self.run_script({"total_count": 1, "jobs": [job("Tests", "failure")]})
        self.assertEqual(no.returncode, 1, no.stdout + no.stderr)


if __name__ == "__main__":
    unittest.main()
