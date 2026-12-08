#!/usr/bin/env python3
"""What .github/workflows/ci.yml runs on a debug build."""
from pathlib import Path
import re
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


if __name__ == "__main__":
    unittest.main()
