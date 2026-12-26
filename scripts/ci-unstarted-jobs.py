#!/usr/bin/env python3
"""Whether a finished CI run is worth running again because GitHub never started some of its jobs.

This repository's macOS runners are scarce: a job that waits too long is cancelled with "The job was not acquired by
Runner of type hosted even after multiple attempts", before any step runs (7 Dec 2026: most red CI runs were only
that). Such a run is retried when every job that did not pass is one of those, and nothing failed or was cancelled
while running. Reads the run attempt's jobs as GitHub's API lists them (a file, or `-` for stdin); exits 0 to retry,
1 not to, and says why.

`--docs-only <file>` answers another question: GitHub's comparison of the run's commit with main's newest. Exits 0 when
main has only gained changes that start no CI run, so nothing newer covers the run's commit; 1 otherwise.
"""
import json
import sys

DOCS = ("**.md", "docs/**", "LICENSE")  # ci.yml's paths-ignore; the test holds them equal
COMPARE_LIMIT = 300  # GitHub lists no more files than this in a comparison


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


def is_docs(path):
    """Whether ci.yml's paths-ignore leaves this path out."""
    return path.endswith(".md") or path.startswith("docs/") or path == "LICENSE"


def docs_only(comparison):
    """(yes, reason) for GitHub's comparison of a run's commit (base) with main (head)."""
    if comparison.get("status") != "ahead":
        return False, "not retried, its commit is no longer behind main in a straight line"
    files = comparison.get("files") or []
    if len(files) >= COMPARE_LIMIT:
        return False, "not retried, main has moved on by too many files to tell"
    # A file moved out of the code into docs/ changed the code too.
    paths = [p for f in files for p in (f["filename"], f.get("previous_filename")) if p]
    code = [p for p in paths if not is_docs(p)]
    if code:
        return False, "not retried, main has moved on (its own run covers it): " + ", ".join(code[:3])
    return True, "main has only gained docs, which start no run"


def main(argv):
    if argv[1] == "--docs-only":
        yes, reason = docs_only(json.load(open(argv[2])))
        print(reason)
        return 0 if yes else 1
    text = sys.stdin.read() if argv[1] == "-" else open(argv[1]).read()
    data = json.loads(text)
    retry, reason = decide(data["jobs"] if isinstance(data, dict) else data)
    print(reason)
    return 0 if retry else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
