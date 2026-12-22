#!/usr/bin/env python3
"""scripts/test-exception-diagnostics.sh runs its harness under a name of its own for every run.

The harness crashes a child on purpose and reads the .ips crash report macOS writes for it. macOS keys its
crash-report quota on the process name and not on the files on disk: a probe that called abort() saved reports 1, 2
and 3 of max 25, the next save after all three .ips files were deleted still said 4 of max 25, and a byte-identical
copy under another name said 1 of max 25 (21 Dec 2026). The harness deletes the report it read
(Tests/ExceptionDiagnosticsTests.swift:92), so under a fixed name every passing run spent one of the 25 slots and
gave nothing back. After 25 runs the name was dead, macOS logged "the limit of 25 logs has been reached", and the
harness failed in place of a skip (6 failed steps on 21 Dec 2026). A name of its own per run starts a fresh bucket.

The harness takes the name macOS counts from CommandLine.arguments[0] (ExceptionDiagnosticsTests.swift:58 and :66),
which is the path the script runs it as. So the per-run name belongs to a copy, and -o keeps the one name the compile
cache keys on (scripts/harness-cache/xcrun hashes the basename of -o, and a new one every run would miss every run
and leave an entry in build/harness-bin for 14 days). These tests drive the live script with a stub in place of
xcrun, and check the name it compiles, the name it runs, and that it leaves neither behind.
"""
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/test-exception-diagnostics.sh"
PREFIX = "exception-diagnostics-tests"

# xcrun without a compiler: it takes the -o name, and for swiftc writes a shell script there that reports its own $0.
STUB_XCRUN = r"""#!/bin/bash
set -u
tool="$1"
shift
out=""
while [ "$#" -gt 0 ]; do
  [ "$1" != "-o" ] || { shift; out="$1"; }
  shift
done
[ -n "$out" ] || { echo "stub xcrun: no -o among the arguments of $tool" >&2; exit 2; }
if [ "$tool" = swiftc ]; then
  printf '%s\n' "$out" >> "$CRA_STUB_COMPILED"
  {
    echo '#!/bin/bash'
    printf 'printf "%%s\\n" "$0" >> %s\n' "$CRA_STUB_RAN"
    echo 'echo "Exception diagnostics: 0 checks passed"'
    printf 'exit %s\n' "${CRA_STUB_EXIT:-0}"
  } > "$out"
  chmod +x "$out"
else
  : > "$out"
fi
"""


class ExceptionDiagnosticsHarnessTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="cra-exception-diagnostics-harness-test."))
        self.addCleanup(lambda: shutil.rmtree(self.tmp, ignore_errors=True))
        bin_dir = self.tmp / "bin"
        bin_dir.mkdir()
        stub = bin_dir / "xcrun"
        stub.write_text(STUB_XCRUN)
        stub.chmod(stub.stat().st_mode | stat.S_IXUSR)
        self.compiled = self.tmp / "compiled"
        self.ran = self.tmp / "ran"
        self.env = dict(
            os.environ,
            PATH=f"{bin_dir}:{os.environ['PATH']}",
            CRA_STUB_COMPILED=str(self.compiled),
            CRA_STUB_RAN=str(self.ran),
        )
        self.env.pop("CRA_TEST_KEEP", None)

    def run_script(self, exit_code=0):
        r = subprocess.run([str(SCRIPT)], cwd=self.tmp, env=dict(self.env, CRA_STUB_EXIT=str(exit_code)),
                           capture_output=True, text=True, timeout=60)
        return r

    def recorded(self, path):
        return [Path(line) for line in path.read_text().splitlines() if line]

    def test_two_runs_run_the_harness_under_two_names(self):
        for _ in range(2):
            r = self.run_script()
            self.assertEqual(r.returncode, 0, f"stdout: {r.stdout}stderr: {r.stderr}")
        ran = self.recorded(self.ran)
        self.assertEqual(len(ran), 2, ran)
        for name in (p.name for p in ran):
            self.assertTrue(name.startswith(PREFIX), f"{name} is not the harness")
            self.assertNotEqual(name, PREFIX, "one name spends a crash-report slot of that same name every run")
        self.assertNotEqual(ran[0].name, ran[1].name,
                            f"both runs ran as {ran[0].name}, so they share one crash-report quota of 25")

    def test_two_runs_compile_under_the_one_name_the_compile_cache_keys_on(self):
        # scripts/harness-cache/xcrun hashes the basename of -o: a name per run there would miss the cache every run.
        for _ in range(2):
            self.assertEqual(self.run_script().returncode, 0)
        built = [p.name for p in self.recorded(self.compiled)]
        self.assertEqual(built, [PREFIX, PREFIX])

    def test_it_runs_the_binary_it_compiled_under_the_name_of_the_run(self):
        # Only the path the script runs reaches CommandLine.arguments[0], which is the name macOS counts.
        r = self.run_script()
        self.assertEqual(r.returncode, 0, f"stdout: {r.stdout}stderr: {r.stderr}")
        built, ran = self.recorded(self.compiled)[0], self.recorded(self.ran)[0]
        self.assertEqual(ran.parent, built.parent)
        self.assertTrue(ran.name.startswith(built.name + "-"), f"{ran.name} is no run of {built.name}")

    def test_a_run_takes_both_binaries_with_it(self):
        r = self.run_script()
        self.assertEqual(r.returncode, 0, f"stdout: {r.stdout}stderr: {r.stderr}")
        self.assertLeftNothing("")

    def test_a_failed_run_takes_both_binaries_with_it_too(self):
        # Otherwise a name per run would leave a pile of binaries behind, one for every red run.
        r = self.run_script(exit_code=1)
        self.assertEqual(r.returncode, 1, f"stdout: {r.stdout}stderr: {r.stderr}")
        self.assertLeftNothing(" after a failed run")

    def assertLeftNothing(self, when):
        built, ran = self.recorded(self.compiled)[0], self.recorded(self.ran)[0]
        for path in (built, ran, built.parent):
            self.assertFalse(path.exists(), f"{path} is still on disk{when}")


if __name__ == "__main__":
    unittest.main()
