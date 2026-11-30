#!/usr/bin/env python3
"""engine/chromium/apply-patches.py, on a made-up Chromium checkout: apply.sh must run again on an engine tree it
already patched. It used to ask each patch whether it was in (`git apply --reverse --check`), and a patch whose
lines a later patch edits next to answered no, so apply.sh stopped on the tree it had made (30 Nov 2026,
extension-profiles.patch). Run by scripts/test.sh."""
import pathlib
import subprocess
import sys
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parent.parent / "engine" / "chromium" / "apply-patches.py"

SERVICE = "".join(f"line {i}\n" for i in range(1, 21))


def diff(path: str, old: str, new: str) -> str:
    """A -p1 patch of one file, made by diff -u (new file when old is empty)."""
    with tempfile.TemporaryDirectory() as d:
        a, b = pathlib.Path(d, "a"), pathlib.Path(d, "b")
        a.write_text(old)
        b.write_text(new)
        out = subprocess.run(["diff", "-u", str(a), str(b)], capture_output=True, text=True).stdout
    body = out.split("\n", 2)[2]
    if not old:
        body = body.replace("@@ -1,0 ", "@@ -0,0 ", 1)
        return f"diff --git a/{path} b/{path}\nnew file mode 100644\n--- /dev/null\n+++ b/{path}\n{body}"
    return f"diff --git a/{path} b/{path}\n--- a/{path}\n+++ b/{path}\n{body}"


class ApplyPatches(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        root = pathlib.Path(self.dir.name)
        self.src, self.patches = root / "src", root / "patches"
        self.src.mkdir()
        self.patches.mkdir()
        self.write("chrome/service.cc", SERVICE)
        git = ["git", "-C", str(self.src)]
        subprocess.run(git + ["init", "-q"], check=True)
        subprocess.run(git + ["add", "-A"], check=True)
        subprocess.run(git + ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qm", "chrome"], check=True)

    def tearDown(self):
        self.dir.cleanup()

    def write(self, path, text):
        p = self.src / path
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)

    def series(self, patches):
        for name, text in patches.items():
            (self.patches / name).parent.mkdir(parents=True, exist_ok=True)
            (self.patches / name).write_text(text)
        (self.patches / "series").write_text("# made up\n" + "\n".join(patches) + "\n")

    def apply(self, *extra):
        return subprocess.run([sys.executable, "-I", str(SCRIPT), str(self.src), "--patches", str(self.patches),
                               "--no-hooks", *extra], capture_output=True, text=True)

    def neighbours(self):
        """Two patches of one file, the second editing the line next to the first's."""
        first = SERVICE.replace("line 10\n", "line 10 profiles\n")
        second = first.replace("line 11\n", "line 11 filter\n")
        self.series({"profiles.patch": diff("chrome/service.cc", SERVICE, first),
                     "filter.patch": diff("chrome/service.cc", first, second),
                     "ungoogled/new.patch": diff("chrome/new.cc", "", "made by a patch\n")})
        return second

    def test_runs_again_on_a_tree_it_patched(self):
        want = self.neighbours()
        r = self.apply()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), want)
        self.assertEqual((self.src / "chrome/new.cc").read_text(), "made by a patch\n")
        # What apply.sh asked before: the first patch says it isn't in, though it is.
        check = subprocess.run(["git", "-C", str(self.src), "apply", "--reverse", "--check",
                                str(self.patches / "profiles.patch")], capture_output=True)
        self.assertNotEqual(check.returncode, 0)
        mtimes = {p: (self.src / p).stat().st_mtime_ns for p in ("chrome/service.cc", "chrome/new.cc")}
        again = self.apply()
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertEqual(again.stdout, "")
        self.assertEqual({p: (self.src / p).stat().st_mtime_ns for p in mtimes}, mtimes)

    def test_a_file_changed_by_hand_is_set_back(self):
        want = self.neighbours()
        self.apply()
        self.write("chrome/service.cc", want.replace("line 3\n", "line 3 by hand\n"))
        r = self.apply("--dry-run")
        self.assertIn("would patch chrome/service.cc", r.stdout)
        self.assertIn("line 3 by hand", (self.src / "chrome/service.cc").read_text())
        r = self.apply()
        self.assertIn("patched chrome/service.cc", r.stdout)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), want)

    def test_a_patch_that_does_not_apply_stops_it_and_writes_nothing(self):
        self.series({"good.patch": diff("chrome/service.cc", SERVICE, SERVICE.replace("line 2\n", "line 2 ok\n")),
                     "stale.patch": diff("chrome/service.cc", SERVICE.replace("line 15\n", "line 15 old\n"),
                                         SERVICE.replace("line 15\n", "line 15 new\n"))})
        r = self.apply()
        self.assertEqual(r.returncode, 1)
        self.assertIn("stale.patch doesn't apply", r.stderr)
        self.assertEqual((self.src / "chrome/service.cc").read_text(), SERVICE)


if __name__ == "__main__":
    unittest.main(verbosity=1)
