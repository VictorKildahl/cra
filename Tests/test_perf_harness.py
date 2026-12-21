#!/usr/bin/env python3
"""scripts/test-perf.sh's check that each name in SAMPLES is one of the perf tests the binary lists.

It ran as `printf '%s\\n' "${names[@]}" | grep -qx "$name"` under `set -o pipefail`: grep finds the name and leaves,
printf's remaining write takes a broken pipe, and the pipeline fails, so a perf test that is listed was reported as
missing and the suite exited 1 (two runs of scripts/test.sh, 21 Dec 2026). The race only shows once the list is
longer than the pipe buffer: the construct failed every run from about 2,000 names on (21 Dec 2026), so these tests
drive the check with 20,000 and with the match first, where a pipeline has the most left to write.
"""
from pathlib import Path
import re
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/test-perf.sh"
SAMPLES = "aHangIsWrittenWhileItLastsWithItsStack theFirstSlowPassGetsAStack"
FILLERS = 20000


def membership_loop():
    """The `for name in $SAMPLES` loop of scripts/test-perf.sh, the one that checks SAMPLES against the listed tests."""
    found = re.search(r"^for name in \$SAMPLES; do\n.*?^done$", SCRIPT.read_text(), re.M | re.S)
    assert found, f"{SCRIPT}: no `for name in $SAMPLES; do … done` loop to check"
    return found.group(0)


def run_check(listed):
    """That loop with `names` holding `listed` plus FILLERS more, under the script's own `set -euo pipefail`."""
    program = "\n".join([
        "set -euo pipefail",
        f'SAMPLES="{SAMPLES}"',
        "names=({})".format(" ".join(listed)),
        f'for i in $(seq 1 {FILLERS}); do names+=("filler$i"); done',
        membership_loop(),
        "echo every sample is listed",
    ])
    return subprocess.run(["/bin/bash", "-c", program], capture_output=True, text=True)


class PerfHarnessSampleTests(unittest.TestCase):
    def test_a_listed_sample_is_found_in_a_long_list(self):
        r = run_check(SAMPLES.split())
        self.assertEqual(r.returncode, 0, f"stdout: {r.stdout}stderr: {r.stderr}")
        self.assertEqual(r.stdout, "every sample is listed\n")
        self.assertEqual(r.stderr, "")

    def test_a_sample_that_is_not_listed_still_fails_with_its_message(self):
        r = run_check(["someOtherPerfTest"])
        self.assertEqual(r.returncode, 1, f"stdout: {r.stdout}stderr: {r.stderr}")
        self.assertEqual(r.stdout, f"no perf test {SAMPLES.split()[0]} to run one at a time\n")


if __name__ == "__main__":
    unittest.main()
