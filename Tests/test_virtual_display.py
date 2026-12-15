#!/usr/bin/env python3
"""scripts/virtual-display.sh: on-demand wrapper mode (-- <cmd>), standalone start, and stop."""
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/virtual-display.sh"


def write_stub(path: Path, body: str) -> None:
    path.write_text("#!/bin/bash\n" + body)
    path.chmod(path.stat().st_mode | stat.S_IXUSR)


def pid_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


class VirtualDisplayTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="cra-vdisplay-test."))
        self.addCleanup(lambda: shutil.rmtree(self.tmp, ignore_errors=True))
        self.state_dir = self.tmp / "state"
        self.stub = self.tmp / "vdisplay-stub.sh"
        self.pid_record = self.tmp / "stub.pid"
        self.args_record = self.tmp / "stub.args"
        write_stub(
            self.stub,
            f"""set -u
echo "$$" > "{self.pid_record}"
printf '%s\n' "$@" > "{self.args_record}"
trap 'exit 0' TERM INT
echo "ready 99 0,1117 1728x1117"
while true; do sleep 0.1; done
""",
        )

    def env(self, stub: Path | None = None) -> dict[str, str]:
        return dict(
            os.environ,
            CRA_VDISPLAY_BIN=str(stub or self.stub),
            CRA_VDISPLAY_STATE_DIR=str(self.state_dir),
        )

    def test_wrapper_sets_screen_preserves_cwd_keeps_stdout_clean_and_cleans_up(self):
        caller_dir = self.tmp / "caller"
        caller_dir.mkdir()
        r = subprocess.run(
            [
                str(SCRIPT),
                "1600",
                "1000",
                "--",
                sys.executable,
                "-c",
                "import os; print(os.environ.get('CRA_TEST_SCREEN')); print(os.getcwd())",
            ],
            cwd=caller_dir,
            env=self.env(),
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(r.returncode, 0, r.stderr)
        lines = r.stdout.splitlines()
        self.assertEqual(lines, ["Cra Test Display", str(caller_dir.resolve())])
        self.assertEqual(self.args_record.read_text().splitlines(), ["1600", "1000"])
        stub_pid = int(self.pid_record.read_text().strip())
        self.assertFalse(pid_alive(stub_pid), "wrapper left vdisplay process running")

    def test_wrapper_preserves_nonzero_exit_and_still_cleans_up(self):
        r = subprocess.run(
            [str(SCRIPT), "--", sys.executable, "-c", "import sys; sys.exit(42)"],
            cwd=self.tmp,
            env=self.env(),
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(r.returncode, 42)
        stub_pid = int(self.pid_record.read_text().strip())
        self.assertFalse(pid_alive(stub_pid), "wrapper leaked vdisplay on nonzero child exit")

    def test_wrapper_requires_command_after_separator(self):
        r = subprocess.run(
            [str(SCRIPT), "--"],
            cwd=self.tmp,
            env=self.env(),
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(r.returncode, 2)
        self.assertIn("usage:", r.stderr)
        self.assertFalse(self.pid_record.exists())

    def test_wrapper_exits_when_vdisplay_fails_to_start(self):
        bad_stub = self.tmp / "bad-vdisplay.sh"
        ran_marker = self.tmp / "ran"
        write_stub(bad_stub, 'echo "vdisplay: refused" >&2\nexit 1\n')
        r = subprocess.run(
            [str(SCRIPT), "--", "touch", str(ran_marker)],
            cwd=self.tmp,
            env=self.env(bad_stub),
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(r.returncode, 1)
        self.assertIn("vdisplay: refused", r.stderr)
        self.assertFalse(ran_marker.exists())

    def test_standalone_start_and_stop(self):
        start = subprocess.run(
            [str(SCRIPT)],
            cwd=self.tmp,
            env=self.env(),
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(start.returncode, 0, start.stderr)
        self.assertIn("ready 99", start.stdout)
        pid_file = self.state_dir / "vdisplay.pid"
        self.assertTrue(pid_file.exists())
        stub_pid = int(pid_file.read_text().strip())
        try:
            self.assertTrue(pid_alive(stub_pid))
            stop = subprocess.run(
                [str(SCRIPT), "stop"],
                cwd=self.tmp,
                env=self.env(),
                capture_output=True,
                text=True,
                timeout=15,
            )
            self.assertEqual(stop.returncode, 0, stop.stderr)
            for _ in range(30):
                if not pid_alive(stub_pid):
                    break
                time.sleep(0.05)
            self.assertFalse(pid_alive(stub_pid))
            self.assertFalse(pid_file.exists())
            stop_again = subprocess.run(
                [str(SCRIPT), "stop"],
                cwd=self.tmp,
                env=self.env(),
                capture_output=True,
                text=True,
                timeout=15,
            )
            self.assertEqual(stop_again.returncode, 0)
        finally:
            if pid_alive(stub_pid):
                os.kill(stub_pid, 9)


    def test_stop_leaves_a_process_that_is_not_vdisplay(self):
        # A pid file from an older run can name a pid another process has since been given.
        other = subprocess.Popen(["sleep", "30"])
        self.addCleanup(lambda: (other.kill(), other.wait()))
        self.state_dir.mkdir(parents=True, exist_ok=True)
        (self.state_dir / "vdisplay.pid").write_text(f"{other.pid}\n")
        r = subprocess.run([str(SCRIPT), "stop"], env=self.env(), capture_output=True, text=True, timeout=10)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIsNone(other.poll(), "stop killed a process that isn't vdisplay")
        self.assertFalse((self.state_dir / "vdisplay.pid").exists())

if __name__ == "__main__":
    unittest.main()
