#!/usr/bin/env python3
"""Which Ideas discussions scripts/ideas-housekeeping.py closes."""
from pathlib import Path
import datetime as dt
import importlib.util
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("ideas_housekeeping", ROOT / "scripts/ideas-housekeeping.py")
ideas = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ideas)

NOW = dt.datetime(2026, 12, 22, 12, tzinfo=dt.timezone.utc)


def why(days, votes, *labels):
    created = (NOW - dt.timedelta(days=days)).strftime("%Y-%m-%dT%H:%M:%SZ")
    return ideas.reason({"createdAt": created, "upvoteCount": votes, "labels": {"nodes": [{"name": n} for n in labels]}}, NOW)


def closes(days, votes, *labels):
    return why(days, votes, *labels) is not None


class IdeasHousekeepingTests(unittest.TestCase):
    def test_two_weeks_with_three_votes_or_fewer_close_an_idea(self):
        self.assertEqual(why(14, 3), "OUTDATED")
        self.assertTrue(closes(40, 1))
        self.assertFalse(closes(13.9, 1))

    def test_an_idea_with_more_than_three_votes_stays_until_it_ships(self):
        # Victor, 22 Dec 2026.
        self.assertFalse(closes(14, 4))
        self.assertFalse(closes(400, 4))

    def test_a_planned_idea_stays(self):
        self.assertFalse(closes(400, 1, "area: sidebar", "planned"))

    def test_a_shipped_idea_closes_after_two_weeks_whatever_its_votes(self):
        # Victor, 22 Dec 2026.
        self.assertEqual(why(14, 30, "shipped"), "RESOLVED")
        self.assertEqual(why(14, 1, "shipped", "planned"), "RESOLVED")
        self.assertFalse(closes(13.9, 30, "shipped"))

    def test_people_are_told_the_limits_it_uses(self):
        limit = f"open for {ideas.DAYS} days with fewer than {ideas.VOTES} upvotes"
        self.assertIn(limit, ideas.COMMENT)
        self.assertIn(limit, (ROOT / ".github/DISCUSSION_TEMPLATE/ideas.yml").read_text())
        contributing = " ".join((ROOT / "CONTRIBUTING.md").read_text().split())
        self.assertIn(f"closed once it's {ideas.DAYS} days old, and so is one still under {ideas.VOTES} upvotes by then", contributing)


if __name__ == "__main__":
    unittest.main()
