#!/usr/bin/env python3
"""Which draft pull requests scripts/draft-housekeeping.py closes."""
from pathlib import Path
import datetime as dt
import importlib.util
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("draft_housekeeping", ROOT / "scripts/draft-housekeeping.py")
drafts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(drafts)

NOW = dt.datetime(2026, 12, 22, 12, tzinfo=dt.timezone.utc)


def ago(days):
    return (NOW - dt.timedelta(days=days)).strftime("%Y-%m-%dT%H:%M:%SZ")


def said(days, body="Thanks", by="sam", role="CONTRIBUTOR", kind="User"):
    return {"createdAt": ago(days), "body": body, "authorAssociation": role, "author": {"__typename": kind, "login": by}}


def draft(opened=10, pushed=10, comments=(), reviews=(), made_draft=None, is_draft=True):
    return {
        "number": 1, "title": "A draft", "isDraft": is_draft, "createdAt": ago(opened), "author": {"login": "sam"},
        "commits": {"nodes": [{"commit": {"checkSuites": {"nodes": [{"createdAt": ago(pushed)}]}}}]},
        "comments": {"nodes": list(comments)}, "reviews": {"nodes": list(reviews)},
        "timelineItems": {"nodes": [] if made_draft is None else [{"createdAt": ago(made_draft)}]},
    }


class DraftHousekeepingTests(unittest.TestCase):
    def closes(self, **pr):
        return drafts.due(draft(**pr), NOW)

    def test_three_quiet_days_close_a_draft(self):
        self.assertTrue(self.closes(opened=3, pushed=3))
        self.assertFalse(self.closes(opened=2.9, pushed=2.9))

    def test_a_pull_request_ready_for_review_is_never_closed(self):
        self.assertFalse(self.closes(is_draft=False))

    def test_a_push_a_comment_a_review_or_becoming_a_draft_restarts_the_days(self):
        self.assertFalse(self.closes(pushed=1))
        self.assertFalse(self.closes(comments=[said(1)]))
        self.assertFalse(self.closes(reviews=[said(1, by="victor", role="MEMBER")]))
        self.assertFalse(self.closes(made_draft=1))

    def test_a_bots_comment_does_not(self):
        self.assertTrue(self.closes(comments=[said(1, by="github-actions", role="NONE", kind="Bot")]))

    def test_a_question_we_have_not_answered_keeps_it_open(self):
        question = said(8, "Would this fit Cra?")
        self.assertFalse(self.closes(comments=[question]))
        self.assertFalse(self.closes(comments=[said(9, by="victor", role="MEMBER"), question]))
        # Someone else's reply isn't our answer.
        self.assertFalse(self.closes(comments=[question, said(7, by="kim")]))

    def test_our_answer_starts_the_days_again(self):
        question = said(8, "Would this fit Cra?")
        self.assertFalse(self.closes(comments=[question, said(1, by="victor", role="MEMBER")]))
        self.assertTrue(self.closes(comments=[question, said(4, by="victor", role="MEMBER")]))
        self.assertTrue(self.closes(comments=[question], reviews=[said(4, by="victor", role="OWNER")]))

    def test_only_the_authors_own_question_counts(self):
        self.assertTrue(self.closes(comments=[said(5, "Any news?", by="kim")]))
        for body in ("See https://example.com/?q=1", "Fixed `a ? b : c`", "```\na ? b : c\n```", "> Does it work?\n\nYes."):
            self.assertTrue(self.closes(comments=[said(5, body)]), body)

    def test_a_deleted_account_is_no_reason_to_stop(self):
        gone = dict(said(5, "Is this fine?"), author=None)
        pr = dict(draft(comments=[gone]), author=None)
        self.assertTrue(drafts.due(pr, NOW))

    def test_contributors_are_told_the_same_number_of_days(self):
        self.assertEqual(drafts.DAYS, 3)
        self.assertIn("for 3 days", drafts.COMMENT)
        self.assertIn("scripts/draft-housekeeping.py", (ROOT / "CONTRIBUTING.md").read_text())
        self.assertIn("quiet for 3 days", (ROOT / "CONTRIBUTING.md").read_text())

    def test_it_runs_daily_and_takes_no_mac(self):
        workflow = (ROOT / ".github/workflows/draft-housekeeping.yml").read_text()
        self.assertRegex(workflow, r'cron: "\d+ \d+ \* \* \*"')
        self.assertEqual(workflow.count("runs-on:"), 1)
        self.assertIn("runs-on: ubuntu-latest", workflow)


if __name__ == "__main__":
    unittest.main()
