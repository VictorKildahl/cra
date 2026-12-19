#!/usr/bin/env python3
"""apply-patches.py <chromium src> [--patches <dir>] [--no-hooks]: Cra's changes to Chrome's own code, from
engine/chromium/patches/series and the startup hooks below, into a Chromium checkout. Run by apply.sh.

Every file the series or a hook changes is rebuilt from Chrome's own copy (the checkout's HEAD): the patches go on in
the series' order in a scratch folder, then the hooks and the product strings' rebrand (rebrand_strings.py), and only a file that comes out different is written to the
checkout. So a second run writes nothing and rebuilds nothing, and a patch whose lines a later patch changes doesn't
stop it. apply.sh used to ask each patch whether it was already in (`git apply --reverse --check`); a patch whose
context a later one edits answers no, and apply.sh then stopped on an engine tree it had made itself (30 Nov 2026:
extension-profiles.patch, whose lines cra-demand-content-filter.patch edits next to).

A file the checkout has changed some other way (an edit by hand) is set back to what the series makes, and said."""
import argparse
import pathlib
import re
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))  # python3 -I leaves the script's folder out
import rebrand_strings  # noqa: E402


def series(patches: pathlib.Path) -> list[pathlib.Path]:
    names = [line.strip() for line in (patches / "series").read_text().splitlines()]
    return [patches / n for n in names if n and not n.startswith("#")]


def touched(patch: pathlib.Path) -> set[str]:
    """The paths a patch reads or writes (-p1), /dev/null left out."""
    paths = set()
    for line in patch.read_text(errors="replace").splitlines():
        m = re.match(r"^(?:\+\+\+ b|--- a)/(\S+)", line)
        if m:
            paths.add(m.group(1))
    return paths


# The hooks: (path, old, new, done). Each edit goes in once; `done` says it's in.
NOTIFIER = '''  main_parts->AddParts(
      std::make_unique<ChromeBrowserMainExtraPartsThreadNotifier>(
          std::move(threads_ready_closure)));'''
MAC = "chrome/browser/chrome_browser_main_mac.mm"
# The bridge's Objective-C classes (CraEngine.h), which Cra's app links against: data, after every function.
# CraEngineRuntime is exported under its runtime name, CraCEFRuntime (objc_runtime_name in CraEngine.h).
CLASSES = ["CraApplication", "CraBrowser", "CraCEFRuntime", "CraDownloadInfo", "CraSSLStatus"]
OBJC = "".join(f"_OBJC_CLASS_$_{c}\n_OBJC_METACLASS_$_{c}\n" for c in CLASSES)
HOOKS = [
    ("chrome/browser/chrome_browser_main.cc", NOTIFIER, NOTIFIER + '''
  if (cra::g_extra_parts_factory) {
    main_parts->AddParts(cra::g_extra_parts_factory());
  }''', "cra::g_extra_parts_factory"),
    ("chrome/browser/chrome_browser_main.cc", '#include "chrome/browser/chrome_browser_main.h"\n',
     '#include "chrome/browser/chrome_browser_main.h"\n\n#include "chrome/browser/cra_engine_hooks.h"\n',
     '#include "chrome/browser/cra_engine_hooks.h"'),
    (MAC, '#include "chrome/browser/chrome_browser_main_mac.h"\n',
     '#include "chrome/browser/chrome_browser_main_mac.h"\n\n#include "chrome/browser/cra_engine_hooks.h"\n',
     '#include "chrome/browser/cra_engine_hooks.h"'),
    (MAC, '''  // Create the app delegate by requesting the shared AppController.
  CHECK_EQ(nil, NSApp.delegate);''', '''  // Cra's app keeps its own delegate and main menu.
  if (cra::g_embedder_owns_app) {
    return content::RESULT_CODE_NORMAL_EXIT;
  }

  // Create the app delegate by requesting the shared AppController.
  CHECK_EQ(nil, NSApp.delegate);''', "cra::g_embedder_owns_app) {\n    return"),
    (MAC, '''void ChromeBrowserMainPartsMac::DidEndMainMessageLoop() {
  [AppController.sharedController didEndMainMessageLoop];''', '''void ChromeBrowserMainPartsMac::DidEndMainMessageLoop() {
  if (cra::g_embedder_owns_app) {
    return;
  }
  [AppController.sharedController didEndMainMessageLoop];''',
     "if (cra::g_embedder_owns_app) {\n    return;\n  }\n  [AppController"),
    ("chrome/app/framework.exports", "_ChromeMain\n", "_ChromeMain\n_CraEngineMain\n", "_CraEngineMain"),
    # framework.order wants _ChromeMain last among the functions.
    ("chrome/app/framework.order", "\n_ChromeMain\n", "\n_CraEngineMain\n_ChromeMain\n", "_CraEngineMain"),
    ("chrome/app/framework.exports", "_CraEngineMain\n", "_CraEngineMain\n" + OBJC, "_OBJC_CLASS_$_CraBrowser"),
    ("chrome/app/framework.order", "\n_ChromeMain\n", "\n_ChromeMain\n" + OBJC, "_OBJC_CLASS_$_CraBrowser"),
]
BUILD_GN = "chrome/BUILD.gn"


def hook(work: pathlib.Path) -> None:
    for path, old, new, done in HOOKS:
        p = work / path
        s = p.read_text()
        if done in s:
            continue
        if s.count(old) != 1:
            sys.exit(f"apply.sh: {path} doesn't have the expected text once; update the hook")
        p.write_text(s.replace(old, new))
    # chrome_dll depends on //cra:core.
    p = work / BUILD_GN
    s = p.read_text()
    if '"//cra:core"' not in s:
        i = s.index('target(_dll_target_type, "chrome_dll")')
        anchor = '      "//chrome/common/profiler",\n'
        j = s.index(anchor, i)
        p.write_text(s[:j + len(anchor)] + '      "//cra:core",\n' + s[j + len(anchor):])


def pristine(src: pathlib.Path, paths: list[str]) -> dict[str, bytes | None]:
    """Chrome's own copy of each file (the checkout's HEAD), None for a file a patch adds. One git for all of them:
    a git a file took 0.2 s in Chromium's checkout, 80 s for the series and the translations."""
    r = subprocess.run(["git", "-C", str(src), "cat-file", "--batch"], check=True, capture_output=True,
                       input="".join(f"HEAD:{p}\n" for p in paths).encode())
    out, at = {}, 0
    for path in paths:
        end = r.stdout.index(b"\n", at)
        header = r.stdout[at:end].split()
        if header[-1] == b"missing":
            out[path], at = None, end + 1
            continue
        size = int(header[2])
        out[path], at = r.stdout[end + 1:end + 1 + size], end + 1 + size + 1
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("--patches", default=str(HERE / "patches"))
    ap.add_argument("--no-hooks", action="store_true", help="the series only (Tests/test_apply_patches.py)")
    ap.add_argument("--dry-run", action="store_true", help="say which files would change, write nothing")
    args = ap.parse_args()
    src = pathlib.Path(args.src).resolve()
    patches = series(pathlib.Path(args.patches).resolve())

    paths = set().union(*(touched(p) for p in patches)) if patches else set()
    if not args.no_hooks:
        paths |= {h[0] for h in HOOKS} | {BUILD_GN}
        # Chromium's product strings and their translations say Cra (rebrand_strings.py).
        paths |= set(rebrand_strings.files(lambda path: (pristine(src, [path])[path] or b"").decode("utf-8")))

    with tempfile.TemporaryDirectory() as tmp:
        work = pathlib.Path(tmp)
        for path, data in pristine(src, sorted(paths)).items():
            if data is not None:
                (work / path).parent.mkdir(parents=True, exist_ok=True)
                (work / path).write_bytes(data)
        for patch in patches:
            # Outside any git repository, git apply patches the folder it runs in.
            r = subprocess.run(["git", "apply", str(patch)], cwd=work, capture_output=True, text=True)
            if r.returncode != 0:
                sys.stderr.write(r.stderr)
                name = patch.relative_to(pathlib.Path(args.patches).resolve())
                print(f"apply.sh: {name} doesn't apply to Chrome's files (after the patches before it in the series)",
                      file=sys.stderr)
                return 1
        if not args.no_hooks:
            hook(work)
            rebrand_strings.apply(work, rebrand_strings.grit_ids(src))

        for path in sorted(paths):
            made, target = work / path, src / path
            want = made.read_bytes() if made.exists() else None
            have = target.read_bytes() if target.exists() else None
            if want == have:
                continue
            if args.dry_run:
                print(f"would {'remove' if want is None else 'patch'} {path}")
            elif want is None:
                target.unlink()
                print(f"removed {path}")
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(want)
                print(f"patched {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
