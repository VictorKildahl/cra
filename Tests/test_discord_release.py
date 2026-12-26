#!/usr/bin/env python3
"""scripts/discord-release.py: every Cra release announces itself on Discord. No network.

5 Dec 2026: 0.1.59 to 0.1.64 shipped without a word in the Discord server's #announcements,
because the post waited for a person. Victor asked that a release always posts there when it
goes out, so the Cra bot does it from the release workflow, with the words of the GitHub notes.
"""
import importlib.util
import io
import json
import os
from contextlib import redirect_stdout
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("discord_release", ROOT / "scripts/discord-release.py")
dr = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dr)

RELEASE = json.loads((ROOT / "Tests/Fixtures/DiscordRelease/v0.1.64.json").read_text())
NOTES = "https://crabrowser.app/release-notes/0-1-64-websites-as-apps-agents-in-the-sidebar"
EXPECTED = (
    "**Cra 0.1.64 is out**: Websites as apps, agents in the sidebar\n"
    "Install any website as an app with its own window and Dock icon, see agents at work in the sidebar, "
    "follow downloads on Arc’s blue ring, and pick any SF Symbol for a space.\n"
    "\n"
    "• Websites as apps\n"
    "• Agents in the sidebar\n"
    "• Arc’s download ring\n"
    "\n"
    f"{NOTES}\n"
    "Cra updates by itself, or Cra ▸ Check for Updates…"
)


def tagged(role):
    """The expected post with its role tagged on the last line, and nobody else allowed a ping."""
    return {"content": f"{EXPECTED}\n<@&{role}>", "allowed_mentions": {"parse": [], "roles": [role]}}


class FakeWorld:
    """Discord, the website and GitHub, recorded."""

    def __init__(self, release=RELEASE, channel=(), page=(200,)):
        self.release = release
        self.channel = list(channel)
        self.page = list(page)
        self.posts = []
        self.published = []
        self.platform = []
        self.muted = set()  # channels where the bot may not mention roles
        self.sleeps = 0
        self.now = 0.0

    def pinged(self, channel, body):
        """Discord's mention_roles: the roles a post pinged, none where the bot lacks the permission."""
        return [] if channel in self.muted else body["allowed_mentions"]["roles"]

    def request(self, method, url, body=None, headers=None):
        if url.startswith(dr.API):
            assert headers == {"Authorization": "Bot token"}, headers
            channel = url.split("/channels/")[1].split("/")[0]
            if channel != dr.ANNOUNCEMENTS:
                # A platform channel is only posted to: never read, never published.
                assert method == "POST" and url.endswith("/messages"), url
                self.platform.append((channel, body))
                return 200, {"id": f"p{len(self.platform)}", "mention_roles": self.pinged(channel, body)}
            if method == "GET":
                return 200, [{"content": c} for c in self.channel]
            if url.endswith("/crosspost"):
                self.published.append(url.split("/messages/")[1].split("/")[0])
                return 200, {}
            self.posts.append(body)
            self.channel.append(body["content"])
            return 200, {"id": f"m{len(self.posts)}", "mention_roles": self.pinged(channel, body)}
        status = self.page.pop(0) if len(self.page) > 1 else self.page[0]
        return status, None

    def sleep(self, seconds):
        self.sleeps += 1
        self.now += seconds

    def clock(self):
        return self.now

    def run(self, *argv):
        dr.request = self.request
        dr.gh_release = lambda tag: dict(self.release, tag_name=tag)
        os.environ["DISCORD_BOT_TOKEN"] = "token"
        for name in ("DISCORD_ANNOUNCE_CHANNEL_ID", "DISCORD_MACOS_CHANNEL_ID", "DISCORD_IOS_CHANNEL_ID"):
            os.environ.pop(name, None)
        with redirect_stdout(io.StringIO()) as out:
            result = dr.run(list(argv), sleep=self.sleep, clock=self.clock)
        self.output = out.getvalue()
        return result


class ParseTests(unittest.TestCase):
    def test_reads_title_lede_highlights_and_link_of_real_notes(self):
        parts = dr.parse(RELEASE["body"])
        self.assertEqual(parts["title"], "Websites as apps, agents in the sidebar")
        self.assertTrue(parts["lede"].startswith("Install any website as an app"))
        self.assertEqual(parts["highlights"], ["Websites as apps", "Agents in the sidebar", "Arc’s download ring"])
        self.assertEqual(parts["notes"], NOTES)

    def test_ci_notes_without_title_still_announce(self):
        body = "Cra 0.1.65 for macOS 14 and later, on Apple silicon and Intel.\n\nDownload `Cra.dmg` below."
        payload = dr.message("0.1.65", dr.parse(body), dr.NOTES_INDEX)
        self.assertEqual(payload["content"], f"**Cra 0.1.65 is out**\n\n{dr.NOTES_INDEX}\n{dr.UPDATE_LINE}")

    def test_tags(self):
        self.assertEqual(dr.tag_for("0.1.65"), "v0.1.65")
        self.assertEqual(dr.tag_for("v0.1.65"), "v0.1.65")
        self.assertIsNone(dr.tag_for("engine-159.0.8154.74-10"))
        self.assertIsNone(dr.tag_for("v0.1.65-beta"))


class PostTests(unittest.TestCase):
    def test_posts_the_release_once_its_page_is_up(self):
        world = FakeWorld()
        world.run("0.1.64")
        self.assertEqual(world.posts, [tagged(dr.RELEASE_ALERTS)])

    def test_publishes_the_post_to_servers_that_follow_announcements(self):
        # #announcements became an announcement channel with Community mode (5 Dec 2026); a post
        # reaches the servers that follow it only once it is published.
        world = FakeWorld()
        world.run("0.1.64")
        self.assertEqual(world.published, ["m1"])

    def test_each_post_pings_only_its_own_role(self):
        # NIK, 22 Dec 2026: people pick "All releases", "macOS" or "iOS" when they join, and no post ever tagged
        # them. One role a post: whoever picked one answer gets one ping, not one in each channel.
        world = FakeWorld()
        world.run("0.1.64")
        self.assertEqual(world.posts[0]["allowed_mentions"], {"parse": [], "roles": [dr.RELEASE_ALERTS]})
        self.assertEqual(world.platform[0][1]["allowed_mentions"], {"parse": [], "roles": [dr.MACOS_ROLE]})
        for body in (world.posts[0], world.platform[0][1]):
            self.assertEqual(body["content"].count("<@"), 1)
            self.assertNotIn("@gtrufitt", body["content"])

    def test_a_tag_that_pings_nobody_fails_the_run(self):
        # NIK, 23 Dec 2026: 1.0.4 showed @Release Alerts and notified nobody, as the bot wasn't allowed to mention
        # roles. Discord accepts such a post, so the run was green. Both posts still go out, then the run fails.
        for muted in ({dr.ANNOUNCEMENTS}, {dr.MACOS}, {dr.ANNOUNCEMENTS, dr.MACOS}):
            world = FakeWorld()
            world.muted = muted
            with self.assertRaises(SystemExit) as failure:
                world.run("0.1.64")
            self.assertEqual((len(world.posts), len(world.platform), world.published), (1, 1, ["m1"]))
            for channel in (dr.ANNOUNCEMENTS, dr.MACOS):
                self.assertEqual(channel in str(failure.exception), channel in muted)

    def test_words_in_the_notes_never_ping(self):
        world = FakeWorld(release=dict(RELEASE, body="## Hello @everyone\n\nThanks <@&1> and @gtrufitt."))
        world.run("0.1.64")
        self.assertEqual(world.posts[0]["allowed_mentions"], {"parse": [], "roles": [dr.RELEASE_ALERTS]})

    def test_long_notes_leave_room_for_the_tag(self):
        # Discord refuses a post over 2,000 characters, the tag included.
        for length in range(1800, 2000):
            parts = {"title": None, "lede": "x" * length, "highlights": [], "notes": None}
            payload = dr.message("0.1.64", parts, dr.NOTES_INDEX)
            self.assertLessEqual(len(dr.tagged(payload, dr.RELEASE_ALERTS)["content"]), 2000)

    def test_waits_for_the_release_notes_page(self):
        world = FakeWorld(page=(404, 404, 200))
        world.run("0.1.64")
        self.assertEqual(world.sleeps, 2)
        self.assertIn(NOTES, world.posts[0]["content"])

    def test_links_the_index_when_the_page_never_comes(self):
        world = FakeWorld(page=(404,))
        world.run("0.1.64")
        self.assertEqual(len(world.posts), 1)
        self.assertNotIn(NOTES, world.posts[0]["content"])
        self.assertIn(f"\n{dr.NOTES_INDEX}\n", world.posts[0]["content"])
        self.assertLessEqual(world.now, dr.WAIT_SECONDS)

    def test_already_announced_posts_nothing(self):
        world = FakeWorld(channel=["**Cra 0.1.64 is out**: Websites as apps"])
        world.run("0.1.64")
        self.assertEqual(world.posts, [])
        world = FakeWorld(channel=["**Cra 0.1.63 is out**: Gmail"])
        world.run("0.1.64")
        self.assertEqual(len(world.posts), 1)

    def test_the_same_post_goes_to_the_macos_channel(self):
        # Victor, 21 Dec 2026: a Mac release goes out in 💻・macos too, after #announcements, unpublished (a chat channel).
        world = FakeWorld()
        world.run("0.1.64")
        self.assertEqual(world.platform, [(dr.MACOS, tagged(dr.MACOS_ROLE))])
        self.assertEqual(world.published, ["m1"])

    def test_already_announced_posts_nowhere(self):
        # #announcements is the record: an announced release goes to neither channel again.
        world = FakeWorld(channel=["**Cra 0.1.64 is out**: Websites as apps"])
        world.run("0.1.64")
        self.assertEqual((world.posts, world.platform), ([], []))

    def test_prerelease_and_engine_tags_post_nothing(self):
        world = FakeWorld(release=dict(RELEASE, prerelease=True))
        world.run("0.1.64")
        self.assertEqual(world.posts, [])
        world = FakeWorld()
        world.run("engine-159.0.8154.74-10")
        self.assertEqual(world.posts, [])

    def test_dry_run_posts_nothing(self):
        world = FakeWorld()
        payload = world.run("v0.1.64", "--dry-run")
        self.assertEqual(world.posts, [])
        self.assertEqual(payload["content"], EXPECTED)
        self.assertEqual(world.platform, [])
        self.assertIn(f"<@&{dr.RELEASE_ALERTS}>", world.output)
        self.assertIn(f"<@&{dr.MACOS_ROLE}>", world.output)


if __name__ == "__main__":
    unittest.main()
