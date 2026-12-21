#!/usr/bin/env python3
"""scripts/promises.py pins tests by issue (#n) and by crash ID (crash-a-b), on a throwaway copy of the layout."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/promises.py"

SCENARIO = """# promise: crash-fedcm-dialog
# What the journey checks.
cra://open?url=${PAGE}
expect-log loaded
"""

CORE = """import Testing
struct PerfTests {
    @Test(.bug(id: "crash-perf-counter-overflow")) func saturates() {
        #expect(Int64.max.addingReportingOverflow(0).overflow == false)
    }
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/155")) func themeFollowsMacOS() {
        #expect(true)
    }
    @Test func untagged() {}
}
"""

HARNESS = """enum StoreTests {
    static func main() { zenFaviconSize() }

    // promise: crash-zen-favicon-size
    /// An SVG favicon is drawn small.
    private static func zenFaviconSize() {
        check(64)
    }
}
"""


class PromisesTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        (self.root / "scripts").mkdir()
        shutil.copy(SCRIPT, self.root / "scripts/promises.py")
        self.write("Tests/Scenarios/fedcm.scenario", SCENARIO)
        self.write("Packages/CraCore/Tests/CraCoreTests/PerfTests.swift", CORE)
        self.write("Tests/StoreTests.swift", HARNESS)

    def tearDown(self):
        self.temp.cleanup()

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def run_script(self, *args):
        return subprocess.run(["python3", "-I", str(self.root / "scripts/promises.py"), *args],
                              capture_output=True, text=True)

    def lock(self):
        result = self.run_script("--update")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return "".join(f.read_text() for f in sorted((self.root / "Tests/promises").glob("*.lock")))

    def git(self, *args):
        return subprocess.run(["git", "-C", str(self.root), "-c", "user.name=t", "-c", "user.email=t@t", *args],
                              check=True, capture_output=True, text=True).stdout

    def test_crash_ids_and_issues_are_locked(self):
        lock = self.lock()
        entries = [line.split()[:2] for line in lock.splitlines() if not line.startswith("# ")]
        self.assertEqual(entries, [
            ["#155", "Packages/CraCore/Tests/CraCoreTests/PerfTests.swift::themeFollowsMacOS"],
            ["crash-fedcm-dialog", "Tests/Scenarios/fedcm.scenario"],
            ["crash-perf-counter-overflow", "Packages/CraCore/Tests/CraCoreTests/PerfTests.swift::saturates"],
            ["crash-zen-favicon-size", "Tests/StoreTests.swift::zenFaviconSize"],
        ])
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertIn("4 tests pinned for 1 issues and 3 crash fixes, unchanged", result.stdout)

    def test_a_web_feature_scenario_is_locked_and_counted(self):
        self.write("Tests/Scenarios/page-repost.scenario", "# promise: web-page-repost\n" + SCENARIO.split("\n", 1)[1])
        lock = self.lock()
        self.assertRegex(lock, r"(?m)^web-page-repost +Tests/Scenarios/page-repost\.scenario  [0-9a-f]{12}$")
        result = self.run_script()
        self.assertIn("5 tests pinned for 1 issues and 3 crash fixes and 1 web features, unchanged", result.stdout)
        self.write("Tests/Scenarios/page-repost.scenario", "# promise: web-page-repost\ncra://open?url=${PAGE}\n")
        result = self.run_script()
        self.assertEqual(result.returncode, 1)
        self.assertIn("web-page-repost Tests/Scenarios/page-repost.scenario changed", result.stdout)

    def test_each_promise_has_a_file_of_its_own(self):
        # Two pull requests that lock different issues touch different files, so they never conflict (19 Dec 2026:
        # GitHub's merge ignored the union rule for the one shared lock, and every such pair conflicted in it).
        self.lock()
        folder = self.root / "Tests/promises"
        self.assertEqual(sorted(f.name for f in folder.glob("*.lock")),
                         ["155.lock", "crash-fedcm-dialog.lock", "crash-perf-counter-overflow.lock",
                          "crash-zen-favicon-size.lock"])
        before = {f.name: f.read_text() for f in folder.glob("*.lock")}
        self.write("Tests/Scenarios/tooltip.scenario", "# promise: #2022\nwait 1\n")
        self.lock()
        after = {f.name: f.read_text() for f in folder.glob("*.lock")}
        self.assertEqual(set(after) - set(before), {"2022.lock"})
        self.assertEqual({k: after[k] for k in before}, before, "locking a new issue changes no other file")
        (self.root / "Tests/Scenarios/tooltip.scenario").unlink()
        self.lock()
        self.assertFalse((folder / "2022.lock").exists(), "a promise that is gone takes its file with it")

    def test_the_old_single_lock_still_reads_and_update_moves_it(self):
        self.lock()
        folder = self.root / "Tests/promises"
        legacy = "".join(f.read_text() for f in sorted(folder.glob("*.lock")))
        shutil.rmtree(folder)
        self.write("Tests/promises.lock", "# Tests that pin what a closed issue shipped.\n" + legacy)
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.lock()
        self.assertFalse((self.root / "Tests/promises.lock").exists())
        self.assertEqual(self.run_script().returncode, 0)

    def test_a_commit_is_checked_from_its_own_files(self):
        # The push hook checks the commit (--rev), with either layout.
        self.lock()
        self.git("init", "-q")
        self.git("add", "-A")
        self.git("commit", "-qm", "folder")
        result = self.run_script("--rev", "HEAD")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("4 tests pinned", result.stdout)
        self.write("Tests/StoreTests.swift", HARNESS.replace("check(64)", "check(4096)"))
        self.git("commit", "-qam", "changed")
        result = self.run_script("--rev", "HEAD")
        self.assertEqual(result.returncode, 1)
        self.assertIn("crash-zen-favicon-size Tests/StoreTests.swift::zenFaviconSize changed", result.stdout)
        self.assertEqual(self.run_script("--rev", "HEAD~1").returncode, 0)

    def test_an_issue_line_keeps_its_old_format(self):
        lock = self.lock()
        self.assertRegex(lock, r"(?m)^#155   Packages/CraCore/Tests/CraCoreTests/PerfTests\.swift::themeFollowsMacOS  [0-9a-f]{12}$")

    def test_moving_the_repo_to_the_org_keeps_every_promise(self):
        # The repo moves from VictorKildahl to the crabrowser org: a .bug link that names the new owner pins the
        # same issue under the same hash, so the lock stays as it is and no promise reads as changed.
        before = self.lock()
        self.write("Packages/CraCore/Tests/CraCoreTests/PerfTests.swift",
                   CORE.replace("github.com/VictorKildahl/cra/", "github.com/crabrowser/cra/"))
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("4 tests pinned for 1 issues and 3 crash fixes, unchanged", result.stdout)
        self.assertEqual(self.lock(), before)

    def test_a_changed_crash_test_fails(self):
        self.lock()
        self.write("Tests/Scenarios/fedcm.scenario", SCENARIO.replace("expect-log loaded\n", ""))
        self.write("Tests/StoreTests.swift", HARNESS.replace("check(64)", "check(4096)"))
        result = self.run_script()
        self.assertEqual(result.returncode, 1)
        self.assertIn("crash-fedcm-dialog Tests/Scenarios/fedcm.scenario changed", result.stdout)
        self.assertIn("crash-zen-favicon-size Tests/StoreTests.swift::zenFaviconSize changed", result.stdout)

    def test_a_deleted_or_untagged_crash_test_fails(self):
        self.lock()
        (self.root / "Tests/Scenarios/fedcm.scenario").unlink()
        self.write("Packages/CraCore/Tests/CraCoreTests/PerfTests.swift",
                   CORE.replace('@Test(.bug(id: "crash-perf-counter-overflow")) func saturates', "@Test func saturates"))
        result = self.run_script()
        self.assertEqual(result.returncode, 1)
        self.assertIn("crash-fedcm-dialog Tests/Scenarios/fedcm.scenario is gone", result.stdout)
        self.assertIn("crash-perf-counter-overflow Packages/CraCore/Tests/CraCoreTests/PerfTests.swift::saturates is gone",
                      result.stdout)

    def test_a_new_crash_test_needs_the_lock(self):
        self.lock()
        self.write("Tests/Scenarios/tooltip.scenario", "# promise: crash-tooltip-over-sheet\nwait 1\n")
        result = self.run_script()
        self.assertEqual(result.returncode, 1)
        self.assertIn("crash-tooltip-over-sheet Tests/Scenarios/tooltip.scenario is new", result.stdout)

    def test_a_promise_line_it_cant_read_stops_the_check(self):
        # A misspelt tag would otherwise leave the test unpinned without a word.
        for tag in ["Crash-FedCM", "crash_fedcm", "crash-", "fedcm"]:
            with self.subTest(tag=tag):
                self.write("Tests/Scenarios/fedcm.scenario", SCENARIO.replace("crash-fedcm-dialog", tag))
                result = self.run_script("--update")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("names no issue (#n), crash ID", result.stdout + result.stderr)

    def test_a_crash_promise_nothing_calls_stops_the_check(self):
        self.write("Tests/StoreTests.swift", HARNESS.replace("static func main() { zenFaviconSize() }", "static func main() {}"))
        result = self.run_script("--update")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("zenFaviconSize is a promise that nothing calls", result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
