# Promises

Tests that pin what a closed issue or a crash fix shipped (`scripts/promises.py`), one file per issue or crash ID.
Each line: issue or crash ID, test, hash of its code. Change a test here only when the promise changes on purpose:
name the issue or crash and why in the commit, and tell the issue's reporter. Regenerate with
`scripts/promises.py --update`.
