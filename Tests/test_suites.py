#!/usr/bin/env python3
"""scripts/suites.py, scripts/test.sh's runner: a free job takes the next suite at once, the longest start first, the
harnesses that link CraCore wait for its library and nothing else does, and a failing suite's output is shown."""
import importlib.util
import io
import os
from pathlib import Path
import tempfile
import time
import unittest
from contextlib import redirect_stdout

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("suites", ROOT / "scripts/suites.py")
suites = importlib.util.module_from_spec(spec)
spec.loader.exec_module(suites)


def sleeper(seconds, stamp=None):
    log = f'; echo "$(python3 -c "import time; print(time.time())")" >> {stamp}' if stamp else ""
    return ["bash", "-c", f"sleep {seconds}{log}"]


class SuitesTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()

    def run_parallel(self, tasks, jobs):
        failures, times = [], {}
        out = io.StringIO()
        start = time.monotonic()
        with redirect_stdout(out):
            suites.run_parallel(tasks, jobs, failures, times)
        return time.monotonic() - start, failures, times, out.getvalue()

    def test_a_free_job_takes_the_next_suite_without_waiting_for_the_oldest(self):
        # Two jobs: the long one holds one, and the three short ones follow each other on the other
        # (test.sh waited for the oldest suite before starting another: the second short one started after the long one).
        # By events, not time, which a busy Mac stretches: the long suite runs until all three short ones have ended,
        # and gives up after 20 s, which only happens when they wait for it.
        long, short = os.path.join(self.dir, "long"), os.path.join(self.dir, "short")
        wait = (f'for i in $(seq 200); do [ "$(wc -l 2>/dev/null < {short} || echo 0)" -ge 3 ] && '
                f'{{ echo all > {long}; exit 0; }}; sleep 0.1; done; echo "gave up" > {long}')
        tasks = [("long", ["bash", "-c", wait], None)] + [(f"short {i}", sleeper(0.2, short), None) for i in range(3)]
        _, failures, _, _ = self.run_parallel(tasks, 2)
        self.assertEqual(failures, [])
        self.assertEqual(len(Path(short).read_text().split()), 3)
        self.assertEqual(Path(long).read_text().strip(), "all", "the short suites waited for the long one")

    def test_the_longest_go_first_and_a_new_suite_before_them(self):
        tasks = [("short", ["true"], None), ("long", ["true"], None), ("new", ["true"], None)]
        ordered = [t[0] for t in suites.order(tasks, {"short": 3.0, "long": 90.0})]
        self.assertEqual(ordered, ["new", "long", "short"])
        library = [(suites.LIBRARY, ["true"], None)] + tasks
        self.assertEqual(suites.order(library, {})[0][0], suites.LIBRARY, "CraCore's library isn't started first")

    def test_only_the_harnesses_that_link_cracore_wait_for_its_library(self):
        lib, dep, other = (os.path.join(self.dir, n) for n in ("lib", "dep", "other"))
        tasks = [(suites.LIBRARY, sleeper(1, lib), None),
                 ("links CraCore", sleeper(0, dep), suites.LIBRARY),
                 ("doesn't", sleeper(0, other), None)]
        self.run_parallel(tasks, 3)
        stamp = lambda p: float(Path(p).read_text().split()[0])
        self.assertGreaterEqual(stamp(dep), stamp(lib), "a harness linking CraCore started before its library was built")
        self.assertLess(stamp(other), stamp(lib), "a suite that doesn't link CraCore waited for its library")
        self.assertTrue(suites.links_cracore(["scripts/test-floating-sidebar.sh"]))
        self.assertFalse(suites.links_cracore(["scripts/test-sdk-version.sh"]))
        self.assertFalse(suites.links_cracore(["python3", "Tests/test_suites.py"]))

    def test_a_failing_suite_shows_its_output_and_the_rest_still_run(self):
        tasks = [("fails", ["bash", "-c", "echo the reason; exit 3"], None), ("passes", ["true"], None)]
        _, failures, times, out = self.run_parallel(tasks, 2)
        self.assertEqual(failures, ["fails"])
        self.assertIn("the reason", out)
        self.assertIn("==> passes", out)
        self.assertIn("passes", times)
        self.assertNotIn("fails", times, "a failed suite's time replaced its last good one")

    def test_times_are_kept_between_runs(self):
        path = os.path.join(self.dir, "times.tsv")
        old = suites.TIMES
        suites.TIMES = path
        try:
            suites.write_times({"A suite (#1)": 12.34, "Another's": 5})
            self.assertEqual(suites.read_times(), {"A suite (#1)": 12.3, "Another's": 5.0})
        finally:
            suites.TIMES = old

    def test_the_on_screen_suites_run_one_at_a_time_beside_the_others(self):
        # They ran after every other suite had ended, about 30 s of a 100 s run (7 Dec 2026). By events, not time: the
        # other suite waits for the first on-screen one to start, and gives up after 20 s, which only happens when the
        # on-screen ones wait for it; the second on-screen one notes it if the first is still running when it starts.
        d = self.dir

        def script(name, body):
            path = os.path.join(d, name)
            with open(path, "w") as f:
                f.write("#!/bin/bash\n" + body + "\n")
            os.chmod(path, 0o755)
            return path

        first = script("first.sh", f"touch {d}/first-started {d}/first-running; sleep 0.5; rm {d}/first-running")
        second = script("second.sh", f"[ -e {d}/first-running ] && touch {d}/overlap; sleep 0.2")
        other = script("other.sh", f"for _ in $(seq 200); do [ -e {d}/first-started ] && exit 0; sleep 0.1; done; touch {d}/waited")
        listing = os.path.join(d, "suites")
        with open(listing, "w") as f:
            for name, path in [("Other", other), ("First", first), ("Second", second)]:
                f.write(f"{name}\x1f{path}\n")
        old = suites.TIMES, suites.coverage.SERIAL, suites.prune_harness_bin
        suites.TIMES, suites.coverage.SERIAL = os.path.join(d, "times.tsv"), [first, second]
        suites.prune_harness_bin = lambda: None
        try:
            with redirect_stdout(io.StringIO()):
                code = suites.main(["suites.py", listing, "2"])
        finally:
            suites.TIMES, suites.coverage.SERIAL, suites.prune_harness_bin = old
        self.assertEqual(code, 0)
        self.assertFalse(os.path.exists(os.path.join(d, "waited")), "the on-screen suites waited for the others to end")
        self.assertFalse(os.path.exists(os.path.join(d, "overlap")), "two on-screen suites ran at once")

    def test_the_on_screen_suites_that_link_cracore_run_last_in_their_lane(self):
        # The lane starts beside the library's build: test-dialogs, first in it, compiled all of CraCore on one core
        # while that build ran (473 s on CI, 8 Dec 2026). Now it waits for it, and the ones that don't need it go first.
        d = self.dir
        links, plain = os.path.join(d, "links.sh"), os.path.join(d, "plain.sh")
        with open(links, "w") as f:
            f.write("#!/bin/bash\nsource scripts/harness-cracore.sh\n")
        with open(plain, "w") as f:
            f.write("#!/bin/bash\ntrue\n")
        listed = [("Links", [links]), ("Other", ["bash", "-c", "true"]), ("Plain", [plain])]
        old = suites.coverage.SERIAL
        suites.coverage.SERIAL = [links, plain]
        try:
            self.assertEqual([n for n, _ in suites.serial_lane(listed, True)], ["Plain", "Links"])
            self.assertEqual([n for n, _ in suites.serial_lane(listed, False)], ["Links", "Plain"])
        finally:
            suites.coverage.SERIAL = old

    def test_harnesses_compile_through_the_cache(self):
        argv, env = suites.command("a harness", ["scripts/test-floating-sidebar.sh"], 4)
        self.assertEqual(env["PATH"].split(os.pathsep)[0], str(ROOT / "scripts/harness-cache"))
        self.assertEqual(env["CRA_SWIFTC_JOBS"], "1")
        argv, _ = suites.command("CraCore", ["swift", "test", "--package-path", "Packages/CraCore"], 6)
        self.assertEqual(argv[:4], ["swift", "test", "-j", "6"])

    def test_cracore_tests_build_with_the_slim_toolchain(self):
        # Its frontend writes CraCoreTests' module without bodies (scripts/slim-app-module-frontend): 35 -> 11 s for
        # the tests' build on CI's fresh clone. CRA_FULL_MODULE=1 builds as before.
        _, env = suites.command("CraCore", ["swift", "test", "--package-path", "Packages/CraCore"], 4)
        self.assertEqual(env.get("SWIFT_EXEC"), str(ROOT / "build/slim-module.xctoolchain/usr/bin/swiftc"))
        self.assertTrue(os.access(env["SWIFT_EXEC"], os.X_OK))
        old = os.environ.get("CRA_FULL_MODULE")
        os.environ["CRA_FULL_MODULE"] = "1"
        try:
            os.environ.pop("SWIFT_EXEC", None)
            _, env = suites.command("CraCore", ["swift", "test", "--package-path", "Packages/CraCore"], 4)
            self.assertNotIn("SWIFT_EXEC", env)
        finally:
            if old is None:
                os.environ.pop("CRA_FULL_MODULE")
            else:
                os.environ["CRA_FULL_MODULE"] = old

    def test_ctrl_c_stops_every_running_suite(self):
        # test.sh's runner waits in threads; SIGINT must still end it and the suites it started, at once.
        import signal, subprocess, sys
        list_file = os.path.join(self.dir, "list")
        pids = os.path.join(self.dir, "pids")
        with open(list_file, "w") as f:
            for i in range(2):
                f.write(f"sleeper {i}\x1fbash\x1f-c\x1fecho $$ >> {pids}; exec sleep 30\n")
        env = dict(os.environ, CRA_TEST_TIMES=os.path.join(self.dir, "times.tsv"))
        runner = subprocess.Popen([sys.executable, "-I", str(ROOT / "scripts/suites.py"), list_file, "2"], env=env,
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline and not (os.path.exists(pids) and len(Path(pids).read_text().split()) == 2):
            time.sleep(0.1)
        started = [int(p) for p in Path(pids).read_text().split()]
        runner.send_signal(signal.SIGINT)
        try:
            runner.wait(5)
        except subprocess.TimeoutExpired:
            runner.kill()
            self.fail("the runner didn't stop on SIGINT")
        time.sleep(0.5)
        alive = []
        for pid in started:
            try:
                os.kill(pid, 0)
                alive.append(pid)
                os.kill(pid, signal.SIGKILL)
            except OSError:
                pass
        self.assertEqual(alive, [], "suites kept running after the runner was stopped")


if __name__ == "__main__":
    unittest.main()
