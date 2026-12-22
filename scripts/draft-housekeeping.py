#!/usr/bin/env python3
"""Close draft pull requests nobody is working on, so the list only holds live ones.

    scripts/draft-housekeeping.py            close what's due
    scripts/draft-housekeeping.py --dry-run  only list it

A draft is closed, with a comment saying why, when nothing has happened on it for DAYS: no
push, no comment or review from a person, and no change to a draft. It stays open while its
author waits for us: they asked something in a comment and no maintainer has answered since.

Runs daily from .github/workflows/draft-housekeeping.yml. Needs a token that can write pull
requests (GH_TOKEN, as for gh). Tested by Tests/test_draft_housekeeping.py.
"""
import datetime as dt
import json
import re
import subprocess
import sys

REPO = "crabrowser/cra"
DAYS = 3
MAINTAINERS = {"OWNER", "MEMBER", "COLLABORATOR"}

COMMENT = f"""Closing this draft: nothing has happened on it for {DAYS} days, and we keep the list to what's being worked on.

Your work isn't lost. When you want to pick it up again, reply here and we'll reopen it. If it was already finished, \
say so, and mark it ready for review once it's open again."""

QUERY = """
query($owner: String!, $name: String!, $after: String) {
  repository(owner: $owner, name: $name) {
    pullRequests(first: 50, after: $after, states: OPEN) {
      pageInfo { hasNextPage endCursor }
      nodes {
        number title isDraft createdAt author { login }
        commits(last: 1) { nodes { commit { checkSuites(first: 50) { nodes { createdAt } } } } }
        comments(last: 50) { nodes { createdAt body authorAssociation author { __typename login } } }
        reviews(last: 50) { nodes { createdAt body authorAssociation author { __typename login } } }
        timelineItems(last: 1, itemTypes: [CONVERT_TO_DRAFT_EVENT]) {
          nodes { ... on ConvertToDraftEvent { createdAt } }
        }
      }
    }
  }
}"""


def open_drafts():
    owner, name = REPO.split("/")
    after = None
    while True:
        args = ["gh", "api", "graphql", "-f", f"query={QUERY}", "-f", f"owner={owner}", "-f", f"name={name}"]
        if after:
            args += ["-f", f"after={after}"]
        out = subprocess.run(args, check=True, stdout=subprocess.PIPE, text=True).stdout
        found = json.loads(out)["data"]["repository"]["pullRequests"]
        yield from (pr for pr in found["nodes"] if pr["isDraft"])
        if not found["pageInfo"]["hasNextPage"]:
            return
        after = found["pageInfo"]["endCursor"]


def time(node):
    return dt.datetime.fromisoformat(node["createdAt"].replace("Z", "+00:00"))


def login(node):
    # A deleted account has no author.
    return (node["author"] or {}).get("login")


def said(pr):
    """What people wrote on it. The CLA bot's comments aren't activity."""
    return [c for c in pr["comments"]["nodes"] + pr["reviews"]["nodes"]
            if (c["author"] or {}).get("__typename") != "Bot"]


def last_activity(pr):
    # A push is dated by the check suites GitHub makes for it: a commit's own date is when it was written, which can be
    # long before it was pushed.
    pushes = [suite for c in pr["commits"]["nodes"] for suite in c["commit"]["checkSuites"]["nodes"]]
    return max(time(node) for node in [pr, *pushes, *said(pr), *pr["timelineItems"]["nodes"]])


def asks(body):
    """Whether a comment asks something: a question mark outside code, quoted lines and links."""
    body = re.sub(r"```.*?```|`[^`\n]*`", "", body, flags=re.S)
    body = re.sub(r"^\s*>.*$", "", body, flags=re.M)
    return "?" in re.sub(r"https?://[^\s)]+", "", body)


def waits_for_us(pr):
    author = login(pr)
    asked = [time(c) for c in said(pr) if author and login(c) == author and asks(c["body"])]
    answered = [time(c) for c in said(pr) if login(c) != author and c["authorAssociation"] in MAINTAINERS]
    return bool(asked) and (not answered or max(answered) < max(asked))


def due(pr, now):
    return pr["isDraft"] and now - last_activity(pr) >= dt.timedelta(days=DAYS) and not waits_for_us(pr)


def main():
    dry_run = "--dry-run" in sys.argv[1:]
    now = dt.datetime.now(dt.timezone.utc)
    for pr in open_drafts():
        closing = due(pr, now)
        state = ("would close" if dry_run else "closing") if closing else "waits for us" if waits_for_us(pr) else "keeping"
        print(f"{state} #{pr['number']} (last activity {last_activity(pr):%Y-%m-%d %H:%M} UTC): {pr['title']}", flush=True)
        if closing and not dry_run:
            subprocess.run(["gh", "pr", "close", str(pr["number"]), "--repo", REPO, "--comment", COMMENT], check=True)


if __name__ == "__main__":
    main()
