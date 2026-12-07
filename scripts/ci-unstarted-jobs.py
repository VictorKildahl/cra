#!/usr/bin/env python3
"""Whether a finished CI run is worth running again because GitHub never started some of its jobs.

This repository's macOS runners are scarce: a job that waits too long is cancelled with "The job was not acquired by
Runner of type hosted even after multiple attempts", before any step runs (7 Dec 2026: most red CI runs were only
that). Such a run is retried when every job that did not pass is one of those, and nothing failed or was cancelled
while running. Reads the run attempt's jobs as GitHub's API lists them (a file, or `-` for stdin); exits 0 to retry,
1 not to, and says why.
"""
import json
import sys


def started(job):
    """A job any step of which ran (a job no runner took has no steps, or only steps that never ran)."""
    return any(step.get("conclusion") not in (None, "skipped") for step in job.get("steps") or [])


def decide(jobs):
    """(retry, reason) for one run attempt's jobs."""
    unstarted = [j["name"] for j in jobs if j.get("conclusion") == "cancelled" and not started(j)]
    broken = [j["name"] for j in jobs if j.get("conclusion") in ("failure", "timed_out", "startup_failure")
              or (j.get("conclusion") == "cancelled" and started(j))]
    if broken:
        return False, "not retried, these did not pass on their own: " + ", ".join(broken)
    if not unstarted:
        return False, "not retried, no job was left without a runner"
    return True, "retrying, no runner took: " + ", ".join(unstarted)


def main(argv):
    text = sys.stdin.read() if argv[1] == "-" else open(argv[1]).read()
    data = json.loads(text)
    retry, reason = decide(data["jobs"] if isinstance(data, dict) else data)
    print(reason)
    return 0 if retry else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
