#!/usr/bin/env python3
"""What `/take` and `/drop` on an issue do (scripts/issue-take.py, .github/workflows/issue-take.yml)."""
from pathlib import Path
import importlib.util
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("issue_take", ROOT / "scripts/issue-take.py")
take = importlib.util.module_from_spec(spec)
spec.loader.exec_module(take)


def issue(*assignees, state="open", pull_request=False):
    data = {"number": 7, "state": state, "assignees": [{"login": login} for login in assignees]}
    if pull_request:
        data["pull_request"] = {"url": "https://api.github.com/repos/crabrowser/cra/pulls/7"}
    return data


class CommandTests(unittest.TestCase):
    def test_the_command_is_the_comments_first_line(self):
        self.assertEqual(take.command("/take"), "take")
        self.assertEqual(take.command("  /TAKE  \r\nI'll start tonight."), "take")
        self.assertEqual(take.command("/assign me"), "take")
        self.assertEqual(take.command("/drop"), "drop")
        self.assertEqual(take.command("/unassign"), "drop")

    def test_a_comment_that_only_mentions_it_is_no_command(self):
        for body in ("Can I /take this?", "/takeover", "I'd like to take this", "", "> /take", "Hi!\n/take"):
            self.assertIsNone(take.command(body), body)
        self.assertEqual(take.command("\n\n/take"), "take")


class DecisionTests(unittest.TestCase):
    def test_take_assigns_an_open_issue_nobody_has(self):
        self.assertEqual(take.decide("take", "kevin", issue()), ("assign", None))

    def test_take_on_an_issue_someone_has_names_them(self):
        action, reply = take.decide("take", "kevin", issue("0xJeu"))
        self.assertIsNone(action)
        self.assertIn("@0xJeu", reply)
        self.assertIn("/drop", reply)

    def test_victors_own_assignment_counts_too(self):
        action, reply = take.decide("take", "kevin", issue("VictorKildahl"))
        self.assertIsNone(action)
        self.assertIn("@VictorKildahl", reply)

    def test_taking_it_twice_says_so_and_changes_nothing(self):
        action, reply = take.decide("take", "kevin", issue("kevin"))
        self.assertIsNone(action)
        self.assertIn("already", reply)

    def test_a_closed_issue_cant_be_taken(self):
        action, reply = take.decide("take", "kevin", issue(state="closed"))
        self.assertIsNone(action)
        self.assertIn("closed", reply)

    def test_drop_unassigns_only_yourself(self):
        self.assertEqual(take.decide("drop", "kevin", issue("kevin")), ("unassign", None))
        action, reply = take.decide("drop", "kevin", issue("0xJeu"))
        self.assertIsNone(action)
        self.assertIn("not assigned", reply)

    def test_pull_requests_and_bots_are_left_alone(self):
        self.assertEqual(take.decide("take", "kevin", issue(pull_request=True)), (None, None))
        self.assertEqual(take.decide("take", "dependabot[bot]", issue()), (None, None))


class RunTests(unittest.TestCase):
    """run() against a fake GitHub: what it calls and what it says back."""

    def fake(self, assignees_after):
        calls = []

        def api(method, path, payload=None):
            calls.append((method, path, payload))
            if path.endswith("/assignees"):
                return {"assignees": [{"login": login} for login in assignees_after]}
            return {}

        return calls, api

    def event(self, body, login="kevin", data=None):
        return {"repository": {"full_name": "crabrowser/cra"}, "issue": data or issue(),
                "comment": {"id": 99, "body": body, "user": {"login": login, "type": "User"}}}

    def test_a_take_assigns_and_thumbs_up_the_comment(self):
        calls, api = self.fake(["kevin"])
        take.run(self.event("/take"), api)
        self.assertEqual(calls[0], ("POST", "repos/crabrowser/cra/issues/7/assignees", {"assignees": ["kevin"]}))
        self.assertEqual(calls[1], ("POST", "repos/crabrowser/cra/issues/comments/99/reactions", {"content": "+1"}))
        self.assertEqual(len(calls), 2)

    def test_when_github_wont_assign_them_the_comment_says_so(self):
        # GitHub drops an assignee it can't assign without an error; only the answer's list shows it.
        calls, api = self.fake([])
        take.run(self.event("/take"), api)
        method, path, payload = calls[-1]
        self.assertEqual((method, path), ("POST", "repos/crabrowser/cra/issues/7/comments"))
        self.assertIn("couldn't assign", payload["body"])

    def test_a_drop_unassigns(self):
        calls, api = self.fake([])
        take.run(self.event("/drop", data=issue("kevin")), api)
        self.assertEqual(calls[0], ("DELETE", "repos/crabrowser/cra/issues/7/assignees", {"assignees": ["kevin"]}))

    def test_a_refusal_is_a_reply_and_nothing_else(self):
        calls, api = self.fake([])
        take.run(self.event("/take", data=issue("0xJeu")), api)
        self.assertEqual([c[:2] for c in calls], [("POST", "repos/crabrowser/cra/issues/7/comments")])
        self.assertIn("@kevin", calls[0][2]["body"])

    def test_any_other_comment_does_nothing(self):
        calls, api = self.fake([])
        take.run(self.event("Thanks, this works now!"), api)
        self.assertEqual(calls, [])


class WorkflowTests(unittest.TestCase):
    def test_the_workflow_runs_the_script_on_new_issue_comments_only(self):
        workflow = (ROOT / ".github/workflows/issue-take.yml").read_text()
        self.assertRegex(workflow, r"issue_comment:\s*\n\s*types: \[created\]")
        self.assertIn("issues: write", workflow)
        self.assertIn("!github.event.issue.pull_request", workflow)
        self.assertIn("scripts/issue-take.py", workflow)

    def test_the_comment_never_reaches_a_shell(self):
        # Anyone can comment: the script reads the event file, so no comment text is pasted into a run: line.
        workflow = (ROOT / ".github/workflows/issue-take.yml").read_text()
        for run in re.findall(r"run: \|?\n?(.*?)(?=\n\s*- |\Z)", workflow, re.S):
            self.assertNotIn("github.event.comment", run)

    def test_contributing_tells_people_how(self):
        contributing = (ROOT / "CONTRIBUTING.md").read_text()
        self.assertIn("/take", contributing)
        self.assertIn("/drop", contributing)


if __name__ == "__main__":
    unittest.main()
