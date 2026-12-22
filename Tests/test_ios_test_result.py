"""scripts/ios-test-result.py: `scripts/ios.sh test` fails when a test fails and when none ran."""
import importlib.util
import json
import pathlib
import subprocess
import sys
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / "scripts/ios-test-result.py"
spec = importlib.util.spec_from_file_location("ios_test_result", SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class IOSTestResultTests(unittest.TestCase):
    def test_a_run_that_passes(self):
        ok, text = module.verdict({"result": "Passed", "passedTests": 12, "failedTests": 0, "skippedTests": 1})
        self.assertTrue(ok)
        self.assertEqual(text, "iPhone UI tests: 12 passed, 0 failed, 1 skipped")

    def test_a_failed_test_fails_the_run_and_is_named(self):
        ok, text = module.verdict({"result": "Failed", "passedTests": 3, "failedTests": 1, "skippedTests": 0, "testFailures": [
            {"testIdentifierString": "LinkMenuTests/testCopy()", "failureText": "no menu"}]})
        self.assertFalse(ok)
        self.assertIn("✗ LinkMenuTests/testCopy(): no menu", text)

    def test_no_test_at_all_fails_the_run(self):
        ok, text = module.verdict({"result": "unknown", "passedTests": 0, "failedTests": 0, "skippedTests": 0})
        self.assertFalse(ok)
        self.assertIn("no test ran", text)

    def test_a_runner_that_never_started_fails_the_run(self):
        self.assertFalse(module.verdict({"result": "Failed", "passedTests": 2, "failedTests": 0})[0])

    def test_the_script_exits_with_the_verdict(self):
        def run(text):
            return subprocess.run([sys.executable, "-I", str(SCRIPT)], input=text, capture_output=True, text=True).returncode
        self.assertEqual(run(json.dumps({"result": "Passed", "passedTests": 1})), 0)
        self.assertEqual(run(json.dumps({"passedTests": 0})), 1)
        self.assertEqual(run(""), 1)


if __name__ == "__main__":
    unittest.main()
