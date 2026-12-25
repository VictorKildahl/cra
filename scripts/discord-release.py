#!/usr/bin/env python3
"""Post a Cra release to the Discord server's #announcements (📢・news), as the Cra bot, and the same post
to its platform's channel: a Mac release to 💻・macos, an iPhone one to 📱・ios.

    scripts/discord-release.py 0.1.65              wait for the release notes page, then post
    scripts/discord-release.py v0.1.65 --dry-run   print what it would post, post nothing
    scripts/discord-release.py ios [--dry-run]     post the App Store's live Cra for iPhone, if new

iPhone (`ios`, run every 30 minutes by .github/workflows/discord-release-ios.yml): the App Store
has no release event, so Apple's public lookup says which version is live. A version the channel
hasn't announced ("Cra for iPhone <version> is out", newer than every one it has) is posted with
its What's New and the App Store link, whose card is the picture. TestFlight builds aren't in the
lookup and post nothing; a lookup that fails or comes back empty posts nothing either.

Run by .github/workflows/discord-release.yml when a release is published (and dispatched by
release.yml's publish job, whose GITHUB_TOKEN release fires no release event).

The words come from the GitHub release's notes: the "## " title, the paragraph under it, the
first three bold names under **Highlights**, and the "Release notes:" link, whose page card is
the post's picture. The website goes up after the GitHub release, so the post waits until that
page answers (every minute, three hours at most, then it links the release notes index), or
Discord would keep the 404's card. Nothing is posted twice: a "Cra <version> is out" already in
the channel's last 50 messages ends it. Pre-releases and tags other than v<version> post nothing.

#announcements is the record of what was announced: the platform channel (Victor, 21 Dec 2026) gets
the post right after it, and only then. Those are chat channels, where a post is soon more than 50
messages back, so asking them would announce the same version again.

Each post tags one role on its last line, the ones people pick for release alerts when they join (NIK, 22 Dec
2026): #announcements tags Release Alerts ("All releases"), the platform channel tags macOS or iOS. One each, so
one answer means one ping a release. The roles aren't mentionable by everyone, so the tag only pings when the Cra bot
has "Mention @everyone, @here and All Roles" in those channels; allowed_mentions keeps it to that one role. Without
it Discord takes the post and pings nobody (1.0.4), so a post that didn't ping its role fails the run.

Environment: DISCORD_BOT_TOKEN; DISCORD_ANNOUNCE_CHANNEL_ID (default #announcements); DISCORD_MACOS_CHANNEL_ID
and DISCORD_IOS_CHANNEL_ID (default 💻・macos and 📱・ios); GH_TOKEN for `gh api`.
"""
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

REPO = "crabrowser/cra"
API = "https://discord.com/api/v10"
NOTES_INDEX = "https://crabrowser.app/release-notes"
ANNOUNCEMENTS = "1574814965100060774"  # the Cra server's #announcements (📢・news)
MACOS = "1583639823434911806"  # 💻・macos
IOS = "1583639854816825417"  # 📱・ios
RELEASE_ALERTS = "1583633685972914327"  # the role behind "All releases" in Onboarding
MACOS_ROLE = "1584646501358112949"  # "macOS"
IOS_ROLE = "1584646711454859354"  # "iOS"
CONTENT_LIMIT = 2000  # Discord's, the tag included
USER_AGENT = "DiscordBot (https://github.com/crabrowser/cra, 1.0)"
WAIT_SECONDS = 3 * 60 * 60
POLL_SECONDS = 60
UPDATE_LINE = "Cra updates by itself, or Cra ▸ Check for Updates…"
IOS_LOOKUP = "https://itunes.apple.com/lookup?id=6834101298&country=us"  # "Cra Browser" on the App Store
IOS_UPDATE_LINE = "Your iPhone updates it by itself, or open the App Store ▸ Updates."
IOS_LINES = 5  # What's New lines in the post
IOS_LINE_CHARS = 280


def tag_for(version):
    """v0.1.65 for "0.1.65" or "v0.1.65"; None for anything that isn't a Cra release tag."""
    version = version.strip()
    if re.fullmatch(r"\d+\.\d+\.\d+", version):
        version = "v" + version
    return version if re.fullmatch(r"v\d+\.\d+\.\d+", version) else None


def parse(body):
    """Title, lede, the first three highlight names and the release notes link of a release's notes."""
    lines = body.replace("\r\n", "\n").split("\n")
    title, lede, notes, highlights = None, None, None, []
    in_highlights = False
    for i, line in enumerate(lines):
        if title is None and line.startswith("## "):
            title = line[3:].strip()
            paragraph = []
            for following in lines[i + 1:]:
                if following.strip():
                    paragraph.append(following.strip())
                elif paragraph:
                    break
            if paragraph and not paragraph[0].startswith(("Thank you", "Release notes:", "Downloads:", "**")):
                lede = " ".join(paragraph)
        match = re.match(r"Release notes:\s*(https://\S+)", line.strip())
        if match and notes is None:
            notes = match.group(1)
        if line.strip() == "**Highlights**":
            in_highlights = True
            continue
        if in_highlights:
            if line.startswith("**") and not line.startswith("- "):
                in_highlights = False
                continue
            match = re.match(r"- \*\*(.+?)\*\*", line)
            if match and len(highlights) < 3:
                highlights.append(match.group(1))
    return {"title": title, "lede": lede, "highlights": highlights, "notes": notes}


def message(version, parts, notes_url):
    """The post: Discord's content, no mentions of anyone (tagged() adds the channel's role)."""
    head = f"**Cra {version} is out**"
    if parts["title"]:
        head += f": {parts['title']}"
    lines = [head]
    if parts["lede"]:
        lines.append(parts["lede"])
    if parts["highlights"]:
        lines.append("")
        lines += [f"• {name}" for name in parts["highlights"]]
    lines += ["", notes_url, UPDATE_LINE]
    content = "\n".join(lines)
    payload = {"content": content, "allowed_mentions": {"parse": []}}
    if len(tagged(payload, RELEASE_ALERTS)["content"]) > CONTENT_LIMIT:
        payload["content"] = "\n".join([head, "", notes_url, UPDATE_LINE])
    return payload


def tagged(payload, role):
    """The post with role tagged on its last line, so a notification still opens with the version. Only that role can
    be pinged, whatever the notes say."""
    return {"content": f"{payload['content']}\n<@&{role}>", "allowed_mentions": {"parse": [], "roles": [role]}}


def request(method, url, body=None, headers=None):
    """(status, decoded JSON or None). Network errors count as status 0."""
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={"User-Agent": USER_AGENT, **(headers or {})})
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            raw = response.read()
            # Apple's lookup sends its JSON as text/javascript, so try any body, not only "json" types.
            try:
                return response.status, (json.loads(raw) if raw else None)
            except ValueError:
                return response.status, None
    except urllib.error.HTTPError as error:
        return error.code, None
    except (urllib.error.URLError, TimeoutError, OSError):
        return 0, None


def gh_release(tag):
    out = subprocess.run(["gh", "api", f"repos/{REPO}/releases/tags/{tag}"], capture_output=True, text=True)
    if out.returncode != 0:
        sys.exit(f"discord-release: no GitHub release {tag}: {out.stderr.strip()}")
    return json.loads(out.stdout)


def wait_for(url, sleep=time.sleep, clock=time.monotonic):
    """True once url answers 200, False after WAIT_SECONDS."""
    deadline = clock() + WAIT_SECONDS
    while True:
        status, _ = request("GET", url)
        if status == 200:
            return True
        if clock() + POLL_SECONDS > deadline:
            return False
        print(f"discord-release: {url} answers {status}, asking again in {POLL_SECONDS} s", flush=True)
        sleep(POLL_SECONDS)


def recent_posts(channel, auth):
    """The text of the channel's last 50 messages."""
    status, messages = request("GET", f"{API}/channels/{channel}/messages?limit=50", headers=auth)
    if status != 200 or not isinstance(messages, list):
        sys.exit(f"discord-release: can't read the channel ({status})")
    return [m.get("content") or "" for m in messages]


def already_posted(version, channel, auth):
    needle = f"Cra {version} is out"
    return any(needle in text for text in recent_posts(channel, auth))


def post(payload, channel, auth, publish=True):
    """Posts, then publishes the post so servers that follow #announcements (an announcement
    channel since 5 Dec 2026) get it too. A failed publish leaves the post in place and says so.
    A platform channel isn't an announcement channel: publish=False.
    True when the post pinged its role: Discord's mention_roles leaves out one the bot may not mention."""
    status, message = request("POST", f"{API}/channels/{channel}/messages", payload, auth)
    if status not in (200, 201):
        sys.exit(f"discord-release: Discord refused the post ({status})")
    pinged = set(payload["allowed_mentions"]["roles"]) <= set((message or {}).get("mention_roles") or [])
    if not publish:
        return pinged
    message_id = (message or {}).get("id")
    if not message_id:
        print("discord-release: posted, but Discord sent no message id to publish", flush=True)
        return pinged
    status, _ = request("POST", f"{API}/channels/{channel}/messages/{message_id}/crosspost", headers=auth)
    if status not in (200, 201):
        print(f"discord-release: posted, but publishing to following servers failed ({status})", flush=True)
    return pinged


def discord():
    """(channel, auth headers) from the environment."""
    token = os.environ.get("DISCORD_BOT_TOKEN")
    if not token:
        sys.exit("discord-release: DISCORD_BOT_TOKEN is needed")
    return os.environ.get("DISCORD_ANNOUNCE_CHANNEL_ID") or ANNOUNCEMENTS, {"Authorization": f"Bot {token}"}


def platform_channel(ios):
    """The platform's own channel: 📱・ios for an iPhone release, 💻・macos for a Mac one."""
    if ios:
        return os.environ.get("DISCORD_IOS_CHANNEL_ID") or IOS
    return os.environ.get("DISCORD_MACOS_CHANNEL_ID") or MACOS


def both_posts(payload, ios):
    """(#announcements' post, the platform channel's): the same words, each tagging its own role."""
    return tagged(payload, RELEASE_ALERTS), tagged(payload, IOS_ROLE if ios else MACOS_ROLE)


def announce(payload, channel, auth, ios):
    """#announcements first (the record of what was announced), then the platform's channel. A refused platform post
    leaves the announcement in place and fails the run, so the workflow shows it. So does a tag that pinged nobody,
    once both posts are out."""
    announcement, platform_post = both_posts(payload, ios)
    silent = [] if post(announcement, channel, auth) else [channel]
    platform = platform_channel(ios)
    if platform != channel and not post(platform_post, platform, auth, publish=False):
        silent.append(platform)
    if silent:
        sys.exit(f"discord-release: posted, but the role tag pinged nobody in {', '.join(silent)}: allow the Cra bot's role "
                 '"Mention @everyone, @here and All Roles" there')


def version_key(version):
    """(0, 1, 10) for "0.1.10", so versions compare as numbers; None for anything else."""
    return tuple(int(n) for n in version.split(".")) if re.fullmatch(r"\d+(\.\d+)*", version or "") else None


def ios_message(app):
    """The iPhone post: the first lines of What's New and the App Store link, no mentions (tagged() adds the role)."""
    head = f"**Cra for iPhone {app['version']} is out**"
    notes = [line.strip() for line in (app.get("releaseNotes") or "").replace("\r\n", "\n").split("\n") if line.strip()]
    notes = [line if len(line) <= IOS_LINE_CHARS else line[:IOS_LINE_CHARS - 1].rstrip() + "…" for line in notes[:IOS_LINES]]
    link = (app.get("trackViewUrl") or "https://apps.apple.com/app/id6834101298").split("?")[0]
    content = "\n".join([head, *notes, "", link, IOS_UPDATE_LINE])
    return {"content": content, "allowed_mentions": {"parse": []}}


def run_ios(dry):
    status, data = request("GET", IOS_LOOKUP)
    results = (data or {}).get("results") if status == 200 and isinstance(data, dict) else None
    app = results[0] if results else None
    if not app or version_key(app.get("version")) is None:
        print(f"discord-release: the App Store lookup gave no version ({status}), nothing to post")
        return None
    payload = ios_message(app)
    if dry:
        print(json.dumps(both_posts(payload, ios=True), ensure_ascii=False, indent=2))
        return payload
    channel, auth = discord()
    announced = [version_key(v) for v in re.findall(r"Cra for iPhone (\d+(?:\.\d+)*) is out", "\n".join(recent_posts(channel, auth)))]
    if announced and max(announced) >= version_key(app["version"]):
        print(f"discord-release: Cra for iPhone {app['version']} is already announced")
        return None
    announce(payload, channel, auth, ios=True)
    print(f"discord-release: announced Cra for iPhone {app['version']}")
    return payload


def run(argv, sleep=time.sleep, clock=time.monotonic):
    dry = "--dry-run" in argv
    args = [a for a in argv if a != "--dry-run"]
    if len(args) != 1:
        sys.exit(__doc__)
    if args[0] == "ios":
        return run_ios(dry)
    tag = tag_for(args[0])
    if tag is None:
        print(f"discord-release: {args[0]} isn't a Cra release tag, nothing to post")
        return None
    release = gh_release(tag)
    if release.get("prerelease") or release.get("draft"):
        print(f"discord-release: {tag} is a pre-release or draft, nothing to post")
        return None
    version = tag[1:]
    parts = parse(release.get("body") or "")
    notes_url = parts["notes"] or NOTES_INDEX
    if dry:
        payload = message(version, parts, notes_url)
        print(json.dumps(both_posts(payload, ios=False), ensure_ascii=False, indent=2))
        return payload
    channel, auth = discord()
    if already_posted(version, channel, auth):
        print(f"discord-release: Cra {version} is already announced")
        return None
    if notes_url != NOTES_INDEX and not wait_for(notes_url, sleep, clock):
        print(f"discord-release: {notes_url} never answered, linking {NOTES_INDEX}")
        notes_url = NOTES_INDEX
    # Another run may have posted while this one waited.
    if already_posted(version, channel, auth):
        print(f"discord-release: Cra {version} is already announced")
        return None
    payload = message(version, parts, notes_url)
    announce(payload, channel, auth, ios=False)
    print(f"discord-release: announced Cra {version}")
    return payload


if __name__ == "__main__":
    run(sys.argv[1:])
