#!/usr/bin/env python3
"""Post a Cra for Mac release to the Discord server's #announcements, as the Cra bot.

    scripts/discord-release.py 0.1.65              wait for the release notes page, then post
    scripts/discord-release.py v0.1.65 --dry-run   print what it would post, post nothing

Run by .github/workflows/discord-release.yml when a release is published (and dispatched by
release.yml's publish job, whose GITHUB_TOKEN release fires no release event).

The words come from the GitHub release's notes: the "## " title, the paragraph under it, the
first three bold names under **Highlights**, and the "Release notes:" link, whose page card is
the post's picture. The website goes up after the GitHub release, so the post waits until that
page answers (every minute, three hours at most, then it links the release notes index), or
Discord would keep the 404's card. Nothing is posted twice: a "Cra <version> is out" already in
the channel's last 50 messages ends it. Pre-releases and tags other than v<version> post nothing.

Environment: DISCORD_BOT_TOKEN; DISCORD_ANNOUNCE_CHANNEL_ID (default #announcements); GH_TOKEN for `gh api`.
"""
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

REPO = "VictorKildahl/cra"
API = "https://discord.com/api/v10"
NOTES_INDEX = "https://crabrowser.app/release-notes"
ANNOUNCEMENTS = "1574814965100060774"  # the Cra server's #announcements
USER_AGENT = "DiscordBot (https://github.com/VictorKildahl/cra, 1.0)"
WAIT_SECONDS = 3 * 60 * 60
POLL_SECONDS = 60
UPDATE_LINE = "Cra updates by itself, or Cra ▸ Check for Updates…"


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
    """The post: Discord's content, no mentions of anyone."""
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
    if len(content) > 2000:
        content = "\n".join([head, "", notes_url, UPDATE_LINE])
    return {"content": content, "allowed_mentions": {"parse": []}}


def request(method, url, body=None, headers=None):
    """(status, decoded JSON or None). Network errors count as status 0."""
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={"User-Agent": USER_AGENT, **(headers or {})})
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            raw = response.read()
            return response.status, (json.loads(raw) if raw and "json" in response.headers.get("Content-Type", "") else None)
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


def already_posted(version, channel, auth):
    status, messages = request("GET", f"{API}/channels/{channel}/messages?limit=50", headers=auth)
    if status != 200 or not isinstance(messages, list):
        sys.exit(f"discord-release: can't read the channel ({status})")
    needle = f"Cra {version} is out"
    return any(needle in (m.get("content") or "") for m in messages)


def run(argv, sleep=time.sleep, clock=time.monotonic):
    dry = "--dry-run" in argv
    args = [a for a in argv if a != "--dry-run"]
    if len(args) != 1:
        sys.exit(__doc__)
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
        print(json.dumps(payload, ensure_ascii=False, indent=2))
        return payload
    token = os.environ.get("DISCORD_BOT_TOKEN")
    channel = os.environ.get("DISCORD_ANNOUNCE_CHANNEL_ID") or ANNOUNCEMENTS
    if not token:
        sys.exit("discord-release: DISCORD_BOT_TOKEN is needed")
    auth = {"Authorization": f"Bot {token}"}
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
    status, _ = request("POST", f"{API}/channels/{channel}/messages", payload, auth)
    if status not in (200, 201):
        sys.exit(f"discord-release: Discord refused the post ({status})")
    print(f"discord-release: announced Cra {version}")
    return payload


if __name__ == "__main__":
    run(sys.argv[1:])
