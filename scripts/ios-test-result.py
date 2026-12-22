#!/usr/bin/env python3
"""Says what an iPhone UI test run did, from `xcresulttool get test-results summary` on stdin.

Exits 1 when a test failed, and when none ran: a class name nothing matches ("BrowserTests" is a file, not a class)
makes xcodebuild say TEST SUCCEEDED after 0 tests.
"""
import json
import sys


def verdict(summary):
    passed, failed = summary.get("passedTests", 0), summary.get("failedTests", 0)
    skipped = summary.get("skippedTests", 0)
    lines = [f"iPhone UI tests: {passed} passed, {failed} failed, {skipped} skipped"]
    for failure in summary.get("testFailures", []):
        lines.append(f"  ✗ {failure.get('testIdentifierString', '?')}: {failure.get('failureText', '')}")
    if passed + failed + skipped == 0:
        lines.append("  ✗ no test ran: name classes as CraUITests/<Class>, not the file they are in")
    # An app or a runner that never started fails the run without a failed test.
    ok = failed == 0 and passed + skipped > 0 and summary.get("result") != "Failed"
    return ok, "\n".join(lines)


if __name__ == "__main__":
    try:
        summary = json.load(sys.stdin)
    except ValueError:
        sys.exit("iPhone UI tests: no result to read (did the build fail?)")
    ok, text = verdict(summary)
    print(text)
    sys.exit(0 if ok else 1)
