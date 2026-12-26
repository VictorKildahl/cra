#!/usr/bin/env python3
"""scripts/discord-release.py ios: every Cra for iPhone App Store release announces itself. No network.

5 Dec 2026: Victor asked that iPhone releases post themselves to the Discord server's
#announcements like the Mac ones do. The App Store has no release event to hook, so a scheduled
workflow asks Apple's public lookup for the live version and the Cra bot posts a version the
channel hasn't announced, with its What's New. TestFlight builds are not in the lookup and post
nothing.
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
REAL_REQUEST = dr.request  # FakeWorld swaps dr.request; RequestTests need the real one

LOOKUP = json.loads((ROOT / "Tests/Fixtures/DiscordRelease/ios-lookup-0.1.5.json").read_text())
EXPECTED = (
    "**Cra for iPhone 0.1.5 is out**\n"
    "• Sites no longer take Cra for an app's built-in browser: Sign in with Google and Apple work on "
    "pages that turned them off, and x.com stays in Cra.\n"
    "• The new tab drawer shows every pinned site, not only four, and a swipe left removes one.\n"
    "• A private tab's downloads are listed only while the app runs and are never saved to the downloads list.\n"
    "• The private browsing toggle holds still as it switches.\n"
    "\n"
    "https://apps.apple.com/us/app/cra-browser/id6834101298\n"
    "Your iPhone updates it by itself, or open the App Store ▸ Updates."
)


def tagged(role):
    """The expected post with its role tagged on the last line, and nobody else allowed a ping."""
    return {"content": f"{EXPECTED}\n<@&{role}>", "allowed_mentions": {"parse": [], "roles": [role]}}


class FakeWorld:
    """Discord and Apple's lookup, recorded."""

    def __init__(self, lookup=(200, LOOKUP), channel=()):
        self.lookup = lookup
        self.channel = list(channel)
        self.posts = []
        self.published = []
        self.platform = []
        self.muted = set()  # channels where the bot may not mention roles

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
        assert url == dr.IOS_LOOKUP, url
        return self.lookup

    def run(self, *argv):
        dr.request = self.request
        os.environ["DISCORD_BOT_TOKEN"] = "token"
        for name in ("DISCORD_ANNOUNCE_CHANNEL_ID", "DISCORD_MACOS_CHANNEL_ID", "DISCORD_IOS_CHANNEL_ID"):
            os.environ.pop(name, None)
        with redirect_stdout(io.StringIO()) as out:
            result = dr.run(list(argv))
        self.output = out.getvalue()
        return result


class MessageTests(unittest.TestCase):
    def test_whats_new_and_the_app_store_link(self):
        app = LOOKUP["results"][0]
        self.assertEqual(dr.ios_message(app)["content"], EXPECTED)

    def test_long_whats_new_keeps_the_first_lines(self):
        app = dict(LOOKUP["results"][0], releaseNotes="\n".join(f"• Change number {n} " + "x" * 300 for n in range(20)))
        content = dr.ios_message(app)["content"]
        self.assertLess(len(content), 2000)
        self.assertIn("• Change number 0", content)
        self.assertNotIn("• Change number 5", content)
        self.assertTrue(content.endswith(dr.IOS_UPDATE_LINE))

    def test_versions_compare_as_numbers(self):
        self.assertGreater(dr.version_key("0.1.10"), dr.version_key("0.1.9"))
        self.assertIsNone(dr.version_key("beta"))


class RequestTests(unittest.TestCase):
    """The lookup really answers with Content-Type text/javascript; the first dry run read it as no JSON."""

    def answer(self, body, content_type):
        class Response(io.BytesIO):
            status = 200
            headers = {"Content-Type": content_type}

            def __enter__(self):
                return self

            def __exit__(self, *exc):
                return False

        real = dr.urllib.request.urlopen
        dr.urllib.request.urlopen = lambda req, timeout: Response(body)
        try:
            return REAL_REQUEST("GET", dr.IOS_LOOKUP)
        finally:
            dr.urllib.request.urlopen = real

    def test_reads_json_sent_as_javascript(self):
        status, data = self.answer(json.dumps(LOOKUP).encode(), "text/javascript; charset=utf-8")
        self.assertEqual((status, data["results"][0]["version"]), (200, "0.1.5"))

    def test_html_is_no_json(self):
        self.assertEqual(self.answer(b"<!DOCTYPE html><title>Cra</title>", "text/html"), (200, None))


class PostTests(unittest.TestCase):
    def test_posts_the_live_version(self):
        world = FakeWorld()
        world.run("ios")
        self.assertEqual(world.posts, [tagged(dr.RELEASE_ALERTS)])

    def test_publishes_the_post_to_servers_that_follow_announcements(self):
        world = FakeWorld()
        world.run("ios")
        self.assertEqual(world.published, ["m1"])

    def test_posts_once(self):
        world = FakeWorld()
        world.run("ios")
        world.run("ios")
        self.assertEqual(len(world.posts), 1)

    def test_the_same_post_goes_to_the_ios_channel(self):
        # Victor, 21 Dec 2026: an iPhone release goes out in 📱・ios too, after #announcements, unpublished (a chat channel).
        world = FakeWorld()
        world.run("ios")
        self.assertEqual(world.platform, [(dr.IOS, tagged(dr.IOS_ROLE))])
        self.assertEqual(world.published, ["m1"])

    def test_the_ios_channel_gets_it_once(self):
        # Its chat soon pushes the post past the 50 messages the bot reads, so #announcements decides, every 30 minutes.
        world = FakeWorld()
        world.run("ios")
        world.run("ios")
        self.assertEqual(len(world.platform), 1)

    def test_older_or_same_version_than_announced_posts_nothing(self):
        world = FakeWorld(channel=["**Cra for iPhone 0.1.6 is out**\n• Something"])
        world.run("ios")
        self.assertEqual(world.posts, [])

    def test_a_mac_post_of_the_same_number_is_not_an_iphone_post(self):
        world = FakeWorld(channel=["**Cra 0.1.5 is out**: Mac things", "**Cra 0.1.64 is out**: Websites as apps"])
        world.run("ios")
        self.assertEqual(len(world.posts), 1)

    def test_lookup_trouble_posts_nothing_quietly(self):
        for lookup in [(0, None), (503, None), (200, {"resultCount": 0, "results": []}), (200, {"results": [{"version": ""}]})]:
            world = FakeWorld(lookup=lookup)
            self.assertIsNone(world.run("ios"))
            self.assertEqual(world.posts, [])

    def test_dry_run_posts_nothing(self):
        world = FakeWorld()
        payload = world.run("ios", "--dry-run")
        self.assertEqual(world.posts, [])
        self.assertEqual(payload["content"], EXPECTED)
        self.assertEqual(world.platform, [])
        self.assertIn(f"<@&{dr.RELEASE_ALERTS}>", world.output)
        self.assertIn(f"<@&{dr.IOS_ROLE}>", world.output)


if __name__ == "__main__":
    unittest.main()
