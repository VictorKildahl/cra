#!/usr/bin/env python3
"""What .github/workflows/ci.yml runs on a debug build."""
from pathlib import Path
import os
import re
import subprocess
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

    def test_a_crash_in_mains_scenario_fails_the_build(self):
        # Engine -4 (pinned 67051cb13, 19 Dec 2026) crashed Cra at launch on the slower runners (a bookmarks CHECK) on
        # every main commit for an hour, and CI stayed green: the Scenario step doesn't block (budgets stay notes).
        ci = (ROOT / ".github/workflows/ci.yml").read_text()
        scenario = step(ci, "Scenario")
        self.assertIn("tee build/scenario.out", scenario)
        crash = step(ci, "Cra didn't crash")
        self.assertIsNotNone(crash, "ci.yml has no step that fails on a crash in the Scenario step")
        self.assertNotIn("continue-on-error", crash)
        self.assertIn("always()", crash)
        self.assertIn("build/scenario.out", crash)
        for line in ("Cra ended on signal", "crash report"):
            self.assertIn(line, crash)
        # The phrases are scenario.sh's own.
        source = (ROOT / "scripts/scenario.sh").read_text() + (ROOT / "scripts/scenario-files.sh").read_text()
        self.assertIn('problem "Cra ended on signal', source)
        self.assertIn('problem "crash report', source)

    def test_the_tests_job_checks_the_translations(self):
        # Only scripts/test.sh ran them, and CI runs that on a branch's first push alone: a translation pull request
        # (#2392) was green with 7 pieces the check refuses (22 Dec 2026).
        ci = (ROOT / ".github/workflows/ci.yml").read_text()
        job = ci[ci.index("\n  test:\n"):]
        translations = step(job[:re.search(r"\n  [a-z-]+:\n", job[1:]).start() + 1], "Translations")
        self.assertIsNotNone(translations, "the Tests job has no Translations step")
        self.assertIn("python3 -I scripts/l10n.py check", translations)
        self.assertIn("python3 Tests/test_l10n.py", translations)
        self.assertNotIn("\n        if:", translations, "it runs for every pull request and push")
        self.assertNotIn("continue-on-error", translations)


def outputs(*paths, arch_code=""):
    """Every line scripts/ci-changes.sh prints for a change to `paths`, as {name: raw value}.
    `arch_code` is a file whose diff touches #if arch(…), as the workflow finds it."""
    env = {**os.environ, "ARCH_CODE": arch_code}
    out = subprocess.run([str(ROOT / "scripts/ci-changes.sh")], input="".join(p + "\n" for p in paths),
                         capture_output=True, text=True, check=True, env=env).stdout
    return dict(line.split("=", 1) for line in out.splitlines())


def needs(*paths, arch_code=""):
    """Which macOS jobs a change to `paths` takes: {"app": bool, "ios": bool, "arch": bool}."""
    out = outputs(*paths, arch_code=arch_code)
    return {k: out[k] == "true" for k in ("app", "ios", "arch")}


class CIChangesTests(unittest.TestCase):
    """Which macOS jobs a push or pull request takes (18 Dec 2026: jobs ran 5-14 min but waited 10-50 for a runner,
    and every run took four). A job left out must be one that can't fail on the change."""

    def test_a_swift_change_builds_the_mac_app_but_not_intel_or_the_iphone_on_its_own(self):
        self.assertEqual(needs("Sources/Cra/UI/PaneToolbarView.swift"), {"app": True, "ios": False, "arch": False})

    def test_cracore_builds_both_apps(self):
        self.assertEqual(needs("Packages/CraCore/Sources/CraCore/ToolbarAddressText.swift"),
                         {"app": True, "ios": True, "arch": False})

    def test_the_iphone_app_alone_skips_the_mac_builds(self):
        self.assertEqual(needs("iOS/Cra/App.swift"), {"app": False, "ios": True, "arch": False})

    def test_tests_and_text_build_nothing_but_still_run_tests(self):
        # The Tests job has no condition: it always runs.
        self.assertEqual(needs("Tests/Scenarios/a.scenario", "Packages/CraCore/Tests/CraCoreTests/A.swift", "docs/x.md"),
                         {"app": False, "ios": False, "arch": False})

    def test_engine_bridge_and_build_scripts_build_intel(self):
        for path in ("engine/chromium/cra/a.mm", "Sources/CraEngine/include/CraEngine.h", "scripts/build.sh", "Package.swift"):
            with self.subTest(path=path):
                self.assertTrue(needs(path)["arch"])
                self.assertTrue(needs(path)["app"])

    def test_code_for_one_cpu_builds_intel(self):
        self.assertTrue(needs("Sources/Cra/Services/Hardware.swift", arch_code="Sources/Cra/Services/Hardware.swift")["arch"])

    def test_the_workflow_itself_runs_everything(self):
        self.assertEqual(needs(".github/workflows/ci.yml"), {"app": True, "ios": True, "arch": True})
        self.assertEqual(needs("scripts/ci-changes.sh"), {"app": True, "ios": True, "arch": True})

    def test_ci_yml_gates_the_jobs_on_it_and_never_the_tests(self):
        ci = (ROOT / ".github/workflows/ci.yml").read_text()
        self.assertIn("scripts/ci-changes.sh", ci)
        body = ci[ci.index("\njobs:\n"):]
        heads = list(re.finditer(r"^  ([a-z-]+):$", body, re.M))
        jobs = {m.group(1): body[m.end():(heads[i + 1].start() if i + 1 < len(heads) else len(body))]
                for i, m in enumerate(heads)}
        self.assertEqual(re.findall(r"\n    if: (.*)", jobs["test"]), ["github.event.pull_request.draft != true"],
                         "the Tests job must run on every change, a draft pull request's aside")
        self.assertIn("needs.changes.outputs.ios", jobs["iphone"])
        self.assertIn("needs.changes.outputs.app", jobs["build"])
        self.assertIn("needs.changes.outputs.arch", jobs["build-intel"])
        # Intel on main too only when the change can differ by CPU; once a day main builds everything.
        self.assertNotIn("github.event_name == 'push'", jobs["build-intel"])
        self.assertIn("schedule:", ci[:ci.index("\njobs:\n")])
        # ... in a concurrency group of its own, so a push to main never cancels it while it waits for a runner.
        self.assertIn("github.event_name == 'schedule' && '-daily'", ci[:ci.index("\njobs:\n")])
        self.assertIn("arch\\((x86_64|arm64)\\)", jobs["changes"])
        # A draft takes no macOS runner: Tests skips itself, the builds with the job they need. Marked ready, it runs.
        self.assertRegex(jobs["changes"], r"\n    if: github.event.pull_request.draft != true\n")
        for name in ("iphone", "build", "build-intel"):
            self.assertIn("\n    needs: changes\n", jobs[name], name)
            self.assertNotRegex(jobs[name], r"\n    if: .*(always|cancelled)\(\)", name)
        types = re.search(r"pull_request:\n    types: \[(.*?)\]", ci).group(1).split(", ")
        self.assertEqual(set(types), {"opened", "synchronize", "reopened", "ready_for_review", "converted_to_draft"})
        # The non-blocking launch checks run on main, where a failure is seen, not on every pull request.
        for name in ("Smoke test", "Scenario"):
            self.assertRegex(step(ci, name), r"if: github.event_name != 'pull_request'")


class PullRequestChecksTests(unittest.TestCase):
    """What a pull request's own build runs that a contributor often can't: the scenarios it adds or changes (no engine
    on their Mac) and the real-app MCP suites. On 19 Dec 2026 three contributor PRs reached review with a scenario never
    run in Cra and three with MCP changes never run through mcp_*.py; each waited for an idle Mac here."""

    def test_changed_scenarios_are_listed_by_name(self):
        out = outputs("Tests/Scenarios/zap-ad-frame.scenario", "Tests/Scenarios/video-watch-on-play.scenario",
                      "Sources/Cra/Services/PageScript.swift", "Tests/Scenarios/README.md")
        # PageScript.swift's row adds its media scenarios after the changed ones, each name once.
        self.assertEqual(out["scenarios"], "zap-ad-frame,video-watch-on-play,player-island,widevine-in-a-frame")

    def test_only_plain_scenario_names_are_listed(self):
        # A name goes on a shell command line in the workflow: nothing but letters, digits, dot, dash and underscore.
        out = outputs("Tests/Scenarios/a b.scenario", "Tests/Scenarios/$(x).scenario", "Tests/Scenarios/sub/c.scenario",
                      "Tests/Scenarios/ok-1.scenario")
        self.assertEqual(out["scenarios"], "ok-1")

    def test_no_scenario_lists_nothing(self):
        self.assertEqual(outputs("Sources/Cra/UI/PaneToolbarView.swift")["scenarios"], "")

    def test_code_with_mapped_scenarios_runs_them(self):
        # #2120 (19 Dec 2026) moved the bundled block lists to declarativeNetRequest with CI green: no scenario changed,
        # so none ran, and blocked-frame-collapses failed 2 runs in 4 here (an ad frame loaded before the rules applied).
        out = outputs("Sources/Cra/Services/BlockLists.swift")
        self.assertIn("blocked-frame-collapses", out["scenarios"].split(","))
        self.assertIn("blocked-request-fails", out["scenarios"].split(","))

    def test_mapped_and_changed_scenarios_are_listed_once(self):
        out = outputs("Tests/Scenarios/blocked-request-fails.scenario", "Sources/Cra/Services/BlockLists.swift",
                      "Tests/Scenarios/zap-ad-frame.scenario")
        names = out["scenarios"].split(",")
        self.assertEqual(names[:2], ["blocked-request-fails", "zap-ad-frame"], "the changed ones first")
        self.assertEqual(len(names), len(set(names)))
        self.assertIn("blocked-frame-collapses", names)

    def test_the_map_names_real_scenarios_and_valid_paths(self):
        rows = [line.split("\t") for line in (ROOT / "Tests/scenario-paths.tsv").read_text().splitlines()
                if line.strip() and not line.startswith("#")]
        self.assertTrue(rows)
        for row in rows:
            with self.subTest(row=row):
                self.assertEqual(len(row), 2, "a path pattern, a tab, then scenario names joined by commas")
                re.compile(row[0])
                for name in row[1].split(","):
                    self.assertRegex(name, r"^[A-Za-z0-9._-]+$")
                    self.assertTrue((ROOT / f"Tests/Scenarios/{name}.scenario").is_file(), name)

    def test_mcp_code_runs_the_mcp_suites(self):
        for path in ("Sources/Cra/Services/MCPServer.swift", "Sources/Cra/Services/MCPPage.swift",
                     "Packages/CraCore/Sources/CraCore/MCPPeerCache.swift", "Sources/CraCLI/main.c", "Tests/mcp_cli.py",
                     # An agent's header rules: #2778 merged without mcp_agent's browser_headers checks (26 Dec).
                     "Sources/Cra/Services/BrowserHeadersService.swift",
                     "Sources/Cra/Services/ChromiumFilterLists+HeaderBridge.swift",
                     "Packages/CraCore/Sources/CraCore/BrowserHeadersDNR.swift"):
            with self.subTest(path=path):
                self.assertEqual(outputs(path)["mcp"], "true")
        self.assertEqual(outputs("Sources/Cra/UI/PaneToolbarView.swift")["mcp"], "false")

    def test_the_build_job_runs_them_on_pull_requests_without_blocking(self):
        ci = (ROOT / ".github/workflows/ci.yml").read_text()
        for name, gate in (("Changed scenarios", "needs.changes.outputs.scenarios != ''"),
                           ("MCP suites", "needs.changes.outputs.mcp == 'true'")):
            with self.subTest(step=name):
                text = step(ci, name)
                self.assertIsNotNone(text, f"ci.yml has no {name} step")
                self.assertIn("github.event_name == 'pull_request'", text)
                self.assertIn(gate, text)
                # Not blocking until steady on GitHub's runners; the reviewer reads the step summary.
                self.assertIn("continue-on-error: true", text)
                self.assertIn("GITHUB_STEP_SUMMARY", text)
        self.assertIn("scenarios: ${{ steps.diff.outputs.scenarios }}", ci)
        self.assertIn("mcp: ${{ steps.diff.outputs.mcp }}", ci)


def pull_request_base(expression, stale_base):
    """What a ci.yml `${{ … }}` base expression gives on a pull_request run. `github.event.pull_request.base.sha` is
    main's tip when the PR was opened or last pushed (`stale_base`); a `github.event_name == 'pull_request' && '<ref>'`
    branch gives that ref."""
    first = expression.split("||")[0]
    if "github.event.pull_request.base.sha" in first:
        return stale_base
    match = re.search(r"github\.event_name == 'pull_request' && '([^']+)'", first)
    return match.group(1) if match else None


class PullRequestBaseTests(unittest.TestCase):
    """CI checks out the PR merged into main as main is now. Measured from `pull_request.base.sha`, main's own commits
    since the PR was opened counted as the PR's: #2112 (19 Dec 2026) ran home-page-site-hover, changed on main by
    32ac86b78 after the PR's base, and the coverage gate measured main's lines as the PR's."""

    def git(self, repo, *args):
        return subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True, check=True).stdout

    def test_a_pull_requests_changes_are_its_own_against_the_main_it_is_merged_into(self):
        import tempfile
        ci = (ROOT / ".github/workflows/ci.yml").read_text()
        expressions = re.findall(r"BASE: \$\{\{ (.*?) \}\}", ci) + re.findall(r'coverage\.py --base "\$\{\{ (.*?) \}\}"', ci)
        self.assertEqual(len(expressions), 2, "ci.yml's Files changed BASE and the coverage --base")
        with tempfile.TemporaryDirectory() as repo:
            env = ["-c", "user.name=t", "-c", "user.email=t@example.com"]
            self.git(repo, "init", "-q", "-b", "main")
            def commit(path, message):
                Path(repo, path).parent.mkdir(parents=True, exist_ok=True)
                Path(repo, path).write_text(message)
                self.git(repo, "add", path)
                self.git(repo, *env, "commit", "-q", "-m", message)
            commit("README", "start")
            opened = self.git(repo, "rev-parse", "HEAD").strip()
            self.git(repo, "checkout", "-q", "-b", "pr")
            commit("Tests/Scenarios/space-creation.scenario", "the PR's change")
            self.git(repo, "checkout", "-q", "main")
            commit("Tests/Scenarios/home-page-site-hover.scenario", "main moves on")
            # actions/checkout on a pull_request checks out refs/pull/<n>/merge: the PR merged into main as it is now.
            self.git(repo, *env, "merge", "-q", "--no-ff", "-m", "merge", "pr")
            for expression in expressions:
                base = pull_request_base(expression, opened)
                self.assertIsNotNone(base, expression)
                changed = self.git(repo, "diff", "--name-only", base, "HEAD").split()
                self.assertEqual(changed, ["Tests/Scenarios/space-creation.scenario"], expression)


class ReleaseDSYMTests(unittest.TestCase):
    """Release builds extract and verify dSYMs before stripping, and release packaging + CI preserve them."""

    def test_build_strips_release_binaries_after_extracting_dsyms_and_before_signing(self):
        build = (ROOT / "scripts/build.sh").read_text()
        strip_script = (ROOT / "scripts/strip-release-binaries.sh").read_text()
        self.assertIn('scripts/strip-release-binaries.sh "$STAGE/dSYMs"', build)
        self.assertLess(build.index("scripts/strip-release-binaries.sh"), build.index("scripts/check-load-paths.sh"))
        self.assertLess(build.index("scripts/check-load-paths.sh"), build.index("codesign --force"))
        self.assertIn('FINAL_DSYMS="$(dirname "$FINAL_APP")/dSYMs"', build)
        self.assertNotIn("2>/dev/null || true", strip_script)
        self.assertIn('"$STRIP" -x "$bin"', strip_script)

    def test_release_packaging_and_workflows_preserve_dsym_archives(self):
        release_sh = (ROOT / "scripts/release.sh").read_text()
        keep_pending = (ROOT / "scripts/keep-pending.sh").read_text()
        release_yml = (ROOT / ".github/workflows/release.yml").read_text()
        nightly_yml = (ROOT / ".github/workflows/nightly.yml").read_text()

        self.assertIn('ditto -c -k --keepParent "$DSYMS" "build/dist/Cra$SUFFIX-dSYMs.zip"', release_sh)
        self.assertIn('for dsym_bin in Cra CraPluginHost CraPinchHelper CraDockTile; do', release_sh)
        self.assertIn('Cra$SUFFIX-dSYMs.zip', keep_pending)
        self.assertIn('cp "$RESUME/$ARCH/Cra$SUFFIX-dSYMs.zip" "build/dist/Cra$SUFFIX-dSYMs.zip"', release_sh)

        checksums = step(release_yml, "Checksums for both CPUs")
        self.assertIsNotNone(checksums)
        self.assertIn("Cra-dSYMs.zip", checksums)
        self.assertIn("Cra-Intel-dSYMs.zip", checksums)
        self.assertIn("sha256sum Cra*.zip Cra*.dmg Cra*.delta > SHA256SUMS.txt", checksums)

        self.assertIn("name: cra-release-dsyms", nightly_yml)
        self.assertIn("build/Cra-dSYMs.zip", nightly_yml)


class NightlyShardTests(unittest.TestCase):
    def test_every_scenario_is_in_one_of_the_nightlys_jobs(self):
        # The job list and the n of k/n are written apart: a list of 4 with k/6 would leave a third of them out, unseen.
        nightly = (ROOT / ".github/workflows/nightly.yml").read_text()
        shards = re.search(r"\|\| '(\[1, [\d, ]+\])'\)", nightly)
        self.assertIsNotNone(shards, "nightly.yml has no list of scenario jobs")
        jobs = [int(n) for n in re.findall(r"\d+", shards.group(1))]
        self.assertEqual(jobs, list(range(1, len(jobs) + 1)))
        self.assertEqual(re.findall(r"CRA_SCENARIO_SHARD: \$\{\{ matrix\.shard \}\}/(\d+)", nightly), [str(len(jobs))])
        self.assertEqual(set(re.findall(r"matrix\.shard \}\}/(\d+)", nightly)), {str(len(jobs))}, "a job's name or summary says another count")
        # At night they may all run at once: both backdrops' jobs.
        self.assertEqual(max(int(n) for n in re.findall(r'echo "scenarios=(\d+)"', nightly)), 2 * len(jobs))


if __name__ == "__main__":
    unittest.main()
