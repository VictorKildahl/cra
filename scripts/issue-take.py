#!/usr/bin/env python3
"""Let anyone take an issue to work on, so others (and the maintainer) can see who is on it.

    /take   (or /assign, /assign me)   as the first line of a comment: assigns you
    /drop   (or /unassign)                                        : unassigns you

GitHub lets only collaborators assign people, but it accepts an issue's commenters as
assignees, so the workflow (.github/workflows/issue-take.yml) assigns whoever comments the
command. A take gets a thumbs-up on the comment; anything it refuses (the issue is closed or
already someone's) gets a short reply instead. The maintainer can still assign or unassign
anyone by hand.

Reads the issue_comment event from GITHUB_EVENT_PATH and calls the REST API through gh
(GH_TOKEN). Not `gh issue edit --add-assignee`: it refuses anyone who isn't a collaborator.
"""
import json
import os
import subprocess
import sys

TAKE = {"/take", "/assign", "/assign me"}
DROP = {"/drop", "/unassign", "/unassign me"}


def command(body):
    """`take`, `drop` or None, from the comment's first non-empty line only."""
    lines = [line.strip() for line in (body or "").splitlines() if line.strip()]
    if not lines:
        return None
    first = lines[0].lower()
    if first in TAKE:
        return "take"
    if first in DROP:
        return "drop"
    return None


def decide(cmd, login, issue):
    """(action, reply): action is `assign`, `unassign` or None; reply is a comment to post or None."""
    if issue.get("pull_request") or login.endswith("[bot]"):
        return None, None
    assignees = [a["login"] for a in issue.get("assignees") or []]
    if cmd == "take":
        if issue.get("state") != "open":
            return None, f"@{login} this issue is closed, so there's nothing to take. Pick an open one."
        if login in assignees:
            return None, f"@{login} you're already assigned to this one."
        if assignees:
            names = ", ".join(f"@{name}" for name in assignees)
            return None, (f"@{login} {names} already took this one. Pick another issue, or ask here whether "
                          f"they're still on it: they can comment `/drop` to free it.")
        return "assign", None
    if cmd == "drop":
        if login not in assignees:
            return None, f"@{login} you're not assigned to this issue, so there's nothing to drop."
        return "unassign", None
    return None, None


def run(event, api):
    comment = event["comment"]
    cmd = command(comment.get("body"))
    if not cmd:
        return
    login = comment["user"]["login"]
    if comment["user"].get("type") == "Bot":
        return
    issue = event["issue"]
    repo = event["repository"]["full_name"]
    base = f"repos/{repo}/issues"
    action, reply = decide(cmd, login, issue)
    if action == "assign":
        # GitHub drops an assignee it can't assign without failing: check the answer.
        answer = api("POST", f"{base}/{issue['number']}/assignees", {"assignees": [login]})
        if login not in [a["login"] for a in answer.get("assignees") or []]:
            reply = (f"@{login} GitHub couldn't assign you to this issue. Say here that you're working on it, "
                     f"and the maintainer will assign you.")
        else:
            api("POST", f"{base}/comments/{comment['id']}/reactions", {"content": "+1"})
    elif action == "unassign":
        api("DELETE", f"{base}/{issue['number']}/assignees", {"assignees": [login]})
        api("POST", f"{base}/comments/{comment['id']}/reactions", {"content": "+1"})
    if reply:
        api("POST", f"{base}/{issue['number']}/comments", {"body": reply})


def gh_api(method, path, payload=None):
    args = ["gh", "api", "-X", method, path]
    if payload is not None:
        args += ["--input", "-"]
    out = subprocess.run(args, input=json.dumps(payload) if payload is not None else None,
                         check=True, capture_output=True, text=True).stdout
    return json.loads(out) if out.strip() else {}


def main():
    with open(os.environ["GITHUB_EVENT_PATH"]) as f:
        run(json.load(f), gh_api)


if __name__ == "__main__":
    sys.exit(main())
