# Releasing Cra

Goal: a build that installs like any other Mac app. Download the DMG, drag Cra to
Applications, open it. No right-click, no warnings. That needs three things on top of
the plain build: a Developer ID signature with the hardened runtime, Apple's
notarization ticket stapled to the app and the DMG, and a packaged download.
Everything is scripted; the only manual part is obtaining the certificate once.

## One-time setup

1. **Apple Developer Program** membership for the account that will sign.
1. **Xcode 27**, on the Mac that builds a release and on the runners (`runs-on: xcode-27`). Cra's icon
   (`resources/AppIcon.icon`, Gilad's Icon Composer icon) uses macOS 27 features only Xcode 27's actool and
   ictool read; `scripts/compile-app-icon.sh` stops a release (`CRA_RELEASE=1`) on an older Xcode. Day-to-day
   builds on Xcode 26 still work, with the icon flattened and a warning.
2. **Developer ID Application certificate.** In Xcode → Settings → Accounts → Manage
   Certificates, add "Developer ID Application". Export it from Keychain Access as a
   `.p12` with a password. Note the identity string, for example
   `Developer ID Application: Victor Kildahl (ABCDE12345)`:
   `security find-identity -v -p codesigning`.
3. **Notarization credentials.** Create an app-specific password at appleid.apple.com.
   Locally you can store it once: `xcrun notarytool store-credentials cra --apple-id
   you@example.com --team-id ABCDE12345` and then set `NOTARY_KEYCHAIN_PROFILE=cra`.
4. **GitHub secrets** on `crabrowser/cra` (Settings → Secrets and variables → Actions):

   | Secret | Value |
   |---|---|
   | `MACOS_CERTIFICATE_P12` | `base64 -i DeveloperID.p12 \| pbcopy` |
   | `MACOS_CERTIFICATE_PASSWORD` | the `.p12` password |
   | `MACOS_SIGN_IDENTITY` | the identity string from step 2 |
   | `APPLE_ID` | the Apple ID email |
   | `APPLE_TEAM_ID` | the 10-character team id |
   | `APPLE_APP_PASSWORD` | the app-specific password |
   | `MACOS_PROVISIONING_PROFILE` | optional, for passkeys (see [Passkeys](#passkeys)) |
   | `CRA_GOOGLE_API_KEY` | optional, for Safe Browsing (see [Safe Browsing](#safe-browsing)) |

Until these exist the Release workflow still runs: it publishes an ad-hoc build as a
regular release (pre-releases are invisible to `releases/latest`) with the install
steps in `.github/release-notes-unsigned.md`.

## Installing unsigned builds

Gatekeeper only checks files carrying the quarantine flag, which browsers set and curl
does not. So the friction-free path for an ad-hoc build is `scripts/install.sh`, run as

```sh
curl -fsSL https://raw.githubusercontent.com/crabrowser/cra/main/scripts/install.sh | bash
```

It downloads `releases/latest/download/Cra.zip`, replaces the app in `/Applications`
(or `~/Applications`), quitting a running Cra first, and opens it. Rerunning it updates.

The DMG path needs one manual approval: open Cra, click Done on the "could not verify"
dialog, then System Settings → Privacy & Security → Open Anyway. Right-click → Open no
longer bypasses Gatekeeper since macOS 15. The README, release notes and the website's
download page all carry both paths; keep them in step.

## Cutting a release

Run the manual checks in [release-checklist.md](release-checklist.md) for every area the
release touched first.

```sh
# 1. Tag and push first. The Release workflow builds, signs, notarizes, packages and publishes.
git tag v0.1.0
git push origin v0.1.0
# 2. While it runs (Apple's notary queue is the slow part): record the clips and write the
#    release's entry in the website's src/content/releases.ts.
# 3. Once the release is live: push the website, set the GitHub notes, close the issues, and check
#    that check-ins from it reach Phantom's "Cra installs" site (release-checklist.md, "Install count").
```

While Apple notarizes, `release.sh` runs the web features (`scripts/scenario.sh web-features`: file pickers,
print, dialogs, prompts, choosers) on the release's own build, and stops the release when one fails
([web-features.md](web-features.md)). The result goes into the release as `web-features-arm64.txt`;
`scripts/promote.sh` makes only a release whose file says `result: passed` Stable.

Clips come after the tag, not before: the build and Apple's check run while they're recorded. The
clip hook checks the website push, not the tag (see "Clips in the release notes").

### Notarization

Each CPU is notarized twice (`scripts/notarize-dist.sh`): `release.sh` packages the signed app into its DMG,
`scripts/notarize.sh` submits that DMG, whose ticket covers the app inside, and staples the app; then `package.sh`
packs the DMG again with the stapled app, and that DMG is submitted and stapled in turn. So the app inside the
DMG carries its own ticket and opens offline on its first launch (GitHub #720: until 0.1.54 only the DMG and the
update zip had one). `release.sh` stops unless the DMG and the app in it are both stapled, then zips the stapled
app. Apple usually answers in minutes; on 17 Nov 2026 it took 52, so each wait is up to 2 hours.

A run that stops while Apple is still checking keeps its work. `notarize.sh` writes the
submission id next to the DMG (`Cra.dmg.submission`) as soon as Apple has it (a stapled app in the kept files means
it is the second DMG's); when a build job
fails or is cancelled, the workflow uploads the signed app, the DMG and the id
(`scripts/keep-pending.sh`, artifact `pending-<version>-<arch>`). Rerun the failed job
(`gh run rerun <id> --failed`): it downloads them and only waits for that submission, then
staples and publishes. Locally the same: `scripts/keep-pending.sh <dir>`, then
`CRA_RESUME=<dir> scripts/release.sh`.

Credentials, the first that is set: `NOTARY_KEYCHAIN_PROFILE`; an App Store Connect API key
(`NOTARY_API_KEY_PATH`, `NOTARY_API_KEY_ID`, `NOTARY_API_ISSUER`; in CI the secrets
`APPLE_API_KEY_P8`, `APPLE_API_KEY_ID`, `APPLE_API_ISSUER`); or the Apple ID with an
app-specific password. Prefer the API key, with the Developer role only: an app-specific
password can be revoked and an Apple ID locked, which stopped 0.1.47's rerun with HTTP 401.

### Discord

The Cra bot announces every release in the Discord server's #announcements (📢・news) by itself,
and posts the same words in the platform's channel right after: a Mac release in 💻・macos, an iPhone
one in 📱・ios. #announcements alone decides what is already announced (the platform channels are chat,
where the post soon scrolls away), so a release reaches its platform channel only together with it:
`.github/workflows/discord-release.yml` runs `scripts/discord-release.py` when a release is
published (release.yml's own publish job dispatches it). The post takes the GitHub notes' `## `
title, the paragraph under it and the first three **Highlights**, and links the release notes
page, which the post waits for (three hours at most), so the website can go up after the GitHub
release as usual. A version the channel already announced is skipped, and pre-releases and
`engine-*` tags post nothing. It needs the repository secret `DISCORD_BOT_TOKEN` (and optionally
the variable `DISCORD_ANNOUNCE_CHANNEL_ID`); without it the workflow does nothing. To post one by
hand: `gh workflow run discord-release.yml -f version=0.1.65`, or try the words with
`scripts/discord-release.py 0.1.65 --dry-run`.

Cra for iPhone's App Store releases announce themselves too: `.github/workflows/discord-release-ios.yml`
runs `scripts/discord-release.py ios` every 30 minutes, which asks Apple's public lookup for the
live version and posts "Cra for iPhone <version> is out" with its What's New and the App Store
link, once, for a version newer than every one the channel announced. TestFlight builds post
nothing. Try the words with `scripts/discord-release.py ios --dry-run`, or
`gh workflow run discord-release-ios.yml -f dry_run=true`.

Each post tags one role on its last line, the ones people pick for release alerts when they join:
#announcements tags Release Alerts ("All releases"), 💻・macos tags macOS and 📱・ios tags iOS. The
role ids are in `scripts/discord-release.py`. Members can't mention those roles, so the tag pings
only while the Cra bot's role has "Mention @everyone, @here and All Roles" in the three channels
(allowed on each channel since 25 Dec 2026). Without it Discord takes the post and pings nobody, so
the run then fails and names the channel; the posts are out, and running it again posts nothing.

### Sponsors in the release notes

Before writing the notes, run `scripts/sponsors.py`. It reads the GitHub Sponsors tiers and
lists who the tiers promise a name in these notes (one-time sponsors since the last tag,
monthly sponsors as often as their tier says: $3 once when they join, $5 once a year, $15 twice a year, $30 every
quarter, $60 every release, and again after a sponsor raises their monthly amount), and
which companies need their logo on /support. Private sponsors are counted, never named. It
needs the VictorKildahl `gh` login with the `user` scope.

Sponsors are thanked first, at the top of the notes, on their own: list the public sponsors
in the release's `sponsors` field (`login` and `name`), which opens the release's page with
"Thank you, A and B, for sponsoring Cra." and their avatars, and is what next year's run
reads to see a monthly sponsor was thanked. In the GitHub release the same line, with each
`@login`, goes right after the opening paragraph. The thank-you at the bottom is for work
only (pull requests, reports): a sponsor who also did work is thanked there again, for the
work, without "also for sponsoring".

A run of fixes or small changes goes in a highlight's `items`, one fix per item with its
issue and who reported it, never as a paragraph of sentences. A contributor thanked for the
first time also goes in the website's `src/content/people.ts` (credited name → GitHub login),
so the release page shows their avatar next to the thank-you.

### Clips in the release notes

When a release changes something you can see (UI, animations, dragging), give its
highlight a short clip. `scripts/clips/` records one from a test copy of Cra (CraClip, own
data folder, the website's demo profile) at 120 fps with a pointer that glides like a hand;
the `release-clips` skill in `.claude/skills/` has the steps. Then encode it from the
website repo:

```sh
FPS=120 scripts/release-clip.sh 0.1.14 reorder-spaces ../cra/build/clips/rec/dock.mov 0.9 5.9
```

It writes `public/releases/<version>/<name>.mp4` (H.264, silent, ≤1520 px) and a poster
`.jpg`, and prints a `media: {…}` entry to paste into that highlight in `releases.ts` (fill
in `alt`). A `.png` works too, for still changes. The release notes page loops clips muted
while they're on screen. Keep them under ~8 s and ~2 MB.

Every clip is the whole clip window (1100 x 700 pt, encoded 1520 x 967): the release page
shows clips on an 11:7 stage of that shape, and a sidebar crop or a strip shrinks to a sliver
on it. The encoder refuses other shapes (landscape 1.5-1.65:1, at least 1400 px wide,
density 2), the website build fails on them for releases after 0.1.37
(`src/content/release-media-rules.ts`), and the hook below blocks the tag.

A Claude Code hook (`.claude/settings.json` → `scripts/clips/check-release-media.sh`) blocks
pushing the website when its newest release changed `Sources/Cra/UI` since the previous tag and
the release's entry has no `media`. If there is nothing to film, add `// no clip: <reason>` to
the entry. The tag isn't held up: record the clips while the Release workflow runs.

Every release ships both CPUs. The workflow builds Apple silicon and Intel in two parallel
jobs on the same Apple silicon runner (Intel is cross-compiled) and a third job publishes:

| Apple silicon | Intel |
|---|---|
| `Cra.dmg` | `Cra-Intel.dmg` |
| `Cra.zip` | `Cra-Intel.zip` |
| `Cra-dSYMs.zip` | `Cra-Intel-dSYMs.zip` |
| `appcast.xml` | `appcast-intel.xml` |

plus one `SHA256SUMS.txt` for all four archives. The names carry no version so
`releases/latest/download/Cra.dmg` always resolves; the website's download buttons and
`scripts/install.sh` (which picks the zip by CPU) rely on that.

## Locally

```sh
CRA_VERSION=0.1.0 \
CRA_SIGN_IDENTITY="Developer ID Application: Victor Kildahl (ABCDE12345)" \
NOTARY_KEYCHAIN_PROFILE=cra \
scripts/release.sh
```

`scripts/release.sh` does this once per CPU (`CRA_ARCHS`, default `arm64 x86_64`): it runs
`build.sh` (sign, innermost first, with the helper entitlements), runs `package.sh` (zip, DMG with an
Applications link, checksums), notarizes the DMG and staples the app, packs the DMG again with the stapled
app and notarizes and staples that (`notarize-dist.sh`), checks both tickets and `spctl` and writes that CPU's
appcast. Both CPUs share one
build number. Without `CRA_SIGN_IDENTITY` it produces an ad-hoc build and skips notarization.

`CRA_ARCH=x86_64 scripts/build.sh` builds the other CPU on its own: the host CPU keeps
`vendor/engine` and `build/Cra.app`, the other one gets `vendor/engine-<arch>` (that CPU's
engine from `scripts/fetch-engine.sh`, read by `Package.swift` through
`CRA_ENGINE_FRAMEWORKS`), `build/swiftpm-engine-<arch>` and `build/<arch>/Cra.app`. `build.sh` stops if any executable in the bundle lacks that CPU's
code. An Intel build runs on Apple silicon under Rosetta, which is enough for a launch
check; Intel-only problems still need a real Intel Mac.

## The DMG window

Opening `Cra.dmg` shows a drag-to-install window modelled on Dia's installer (decoded from
its `.DS_Store`): 800×400 pt, no toolbar or sidebar, 212 pt icons with Cra at (190, 180)
and Applications at (610, 180), and a background with the install line and a chevron
between them. `scripts/package.sh` builds it with [dmgbuild](https://github.com/dmgbuild/dmgbuild),
which writes the Finder layout directly, so it needs no Finder scripting and runs on CI.
It installs a pinned dmgbuild into `build/dmgbuild-venv` on first use.

- `resources/dmg/settings.py`: window, icon size and positions, volume icon.
- `resources/dmg/background.png`: 1600×800 px at 144 dpi. Regenerate it with
  `swift scripts/make-dmg-background.swift` after changing the brand colours or the layout.

## What the signing covers

Order matters because each signature seals what is inside it:

1. the engine's helpers inside `Cra Framework.framework/Versions/Current/Helpers`: each helper
   app (pages, GPU, utilities, alerts, and the Aperitif ones that link the framework at launch)
   with the file `scripts/helper-entitlements.sh` names for it, then `chrome_crashpad_handler`,
   `app_mode_loader` and `web_app_shortcut_copier`
2. the framework itself
3. Sparkle's `Autoupdate` and `Updater.app`, then `Sparkle.framework` (its XPC services are
   removed: they are only for sandboxed apps)
4. `Cra.app` with `resources/Cra.entitlements`

The hardened-runtime exceptions are Chrome's own (`chrome/installer/mac/signing/parts.py`, #1793):
JIT for the Renderer and GPU helpers and their Aperitif twins (`resources/CraHelperJIT.entitlements`),
library validation off for the plain and Aperitif helpers, which load the Widevine CDM Google signs,
as Arc and Dia sign theirs (`resources/CraHelperPlugin.entitlements`), and none for the app or the
Alerts helpers. `resources/Cra.entitlements` carries camera, microphone, location and Apple events,
so sites and scripts can ask for them. Until 1.0.1 every part carried CEF's cefclient set (JIT,
unsigned executable memory, library validation off, DYLD environment variables); a build signed with
an identity now stops at `scripts/check-hardened-runtime.sh` if any of that comes back.

The helpers are Chrome's own and run in Chrome's macOS sandbox (seatbelt), as in Chrome:
renderer, GPU, network, storage and audio processes are sandboxed, video capture is not.

## Passkeys

Security keys and phones (the QR code in Chrome's "Passkeys & Security Keys" dialog)
work in every build. Passkeys kept on the Mac need entitlements macOS only honours
with a provisioning profile, the way Chrome, Arc and Dia ship:

| Entitlement | Turns on |
|---|---|
| `keychain-access-groups` = `<team>.dk.kildahl.cra.webauthn` | Chromium's Touch ID passkeys, stored in Cra's keychain group. `engine/chromium/patches/webauthn-keychain-access-group.patch` derives the group from the app's `application-identifier` (Chromium's branding has no team ID). |
| `com.apple.developer.web-browser.public-key-credential` | iCloud Keychain passkeys (Passwords app), through Chromium's own iCloud Keychain code. Managed: Apple must approve it. |

One-time setup, as the Account Holder:

1. Request the entitlement for `dk.kildahl.cra` at
   https://developer.apple.com/contact/request/macos-browsers-passkeys/ (Account Holder
   only). Apple reviews it and adds it as a managed capability, which then shows under
   the App ID's Additional Capabilities. The Touch ID group needs no approval.
2. Create a **Developer ID** provisioning profile for the explicit App ID
   `dk.kildahl.cra` and download it. Once the entitlement is approved, regenerate it and
   check that it is included: `security cms -D -i Cra.provisionprofile | grep -A1 public-key`.
3. Locally: `CRA_PROVISIONING_PROFILE=Cra.provisionprofile` next to `CRA_SIGN_IDENTITY`.
   In CI: the `MACOS_PROVISIONING_PROFILE` secret, `base64 -i Cra.provisionprofile | pbcopy`.

Apple approved the entitlement for `dk.kildahl.cra` on 8 Dec 2026 (request H543AX456N): ticked under
the App ID's Capabilities, and the "Cra Developer ID" profile regenerated the same day.

`build.sh` embeds the profile as `Contents/embedded.provisionprofile` and adds to
`Cra.entitlements` only what the profile grants (application and team identifier,
the keychain group, iCloud Keychain), because macOS refuses to launch an
app that claims an entitlement its profile lacks. Ad-hoc builds never get them.
`release.sh` then runs `scripts/check-entitlements.sh`, which stops a signed release that lacks
any of them (Touch ID and iCloud Keychain passkeys, the iCloud container, CloudKit and push for Sync
through CloudKit) or whose profile expires within 30 days; `CRA_SKIP_ENTITLEMENTS="<why>"` releases
anyway (and skips `build.sh`'s CloudKit check too).

## iCloud sync

Settings ▸ General ▸ Sync keeps the sidebar, the settings and the shortcuts the same on the
user's Macs through Cra's iCloud Documents container (no server of Cra's own; a folder in
Dropbox or a similar service is the other option and needs nothing here). Apple grants iCloud
Documents to Developer ID apps through the provisioning profile (Supported capabilities,
macOS). One-time setup, as the Account Holder:

1. Identifiers → `dk.kildahl.cra` → Capabilities → tick **iCloud**, keep **Include CloudKit
   support** (the portal's default; Cra still claims only CloudDocuments), Configure → tick
   container `iCloud.dk.kildahl.cra` (register it under Identifiers → iCloud Containers first if
   the list is empty). Save. Done 9 Nov 2026.
2. Profiles → the Developer ID profile for `dk.kildahl.cra` → Edit → Save, so it carries the
   iCloud entitlements, then download it. Check:
   `security cms -D -i Cra.provisionprofile | grep -A3 ubiquity`.
3. Replace the `MACOS_PROVISIONING_PROFILE` secret (`base64 -i Cra.provisionprofile | pbcopy`).

`build.sh` copies the container identifiers the profile grants into `Cra.entitlements`
(`ubiquity-container-identifiers`, `icloud-container-identifiers`, `icloud-services` =
CloudDocuments, `icloud-container-environment` = Production as Xcode's Developer ID export
claims it) and names the first in Info.plist (`NSUbiquitousContainers`), as app data that iCloud
Drive doesn't show (`NSUbiquitousContainerIsDocumentScopePublic` false, #1368; System Settings ▸
iCloud ▸ Manage lists it as Cra). Without them the switch in Settings is off with a note.

To try it before the release profile has the entitlement, with an Apple Developer account of
your own: register an App ID in your namespace (say `io.example.cra.sync`) with iCloud
Documents and a container, make a Development profile for your Mac, and build with
`CRA_BUNDLE_ID=io.example.cra.sync CRA_SIGN_IDENTITY="Apple Development: …"
CRA_PROVISIONING_PROFILE=<path> scripts/build.sh`. Run it with `CRA_DATA_DIR`, since another
bundle identifier still uses Cra's data folder. Two such instances on one Mac share the
account's iCloud and sync within seconds; two Macs on one Apple ID is the full test.
`CRA_SYNC_ICLOUD_DIR=<folder>` makes any build treat a folder as the container, for the
store test and a check without an entitlement.

Sync through CloudKit records, which works on Macs whose iCloud Drive is off (#1670), is Settings ▸
Sync ▸ Sync through CloudKit, per Mac and off by default. It needs CloudKit and Push Notifications on
the App ID, in the profile (`icloud-services` `*` and `aps-environment`, the profile since 16 Dec
2026) and the record types deployed to Production. Every signed release checks the profile and the
signed app for CloudKit and push (`scripts/build.sh`, `scripts/check-entitlements.sh`), since any Mac
can turn the switch on: [sync-cloudkit.md](sync-cloudkit.md) has the design, the rollout and the
portal steps.

## Safe Browsing

Chromium's phishing and malware lists come from Google's Safe Browsing API, which
needs an API key. Without one the lists never download and dangerous pages load
without a warning.

1. In the Google Cloud console, create a project, enable the **Safe Browsing API** and
   create an API key. Restrict it to that API: it ships inside the app, so anyone can
   read it.
2. Locally: `CRA_GOOGLE_API_KEY=<key>` next to `CRA_SIGN_IDENTITY`. In CI: the
   `CRA_GOOGLE_API_KEY` secret. Never commit it.

`build.sh` writes it to Info.plist as `CraGoogleAPIKey`, and the engine's bridge sets
`GOOGLE_API_KEY` from it before Chrome starts.

The key lives in the Google Cloud project `cra-browser`, restricted to the Safe Browsing
API. Every install shares its quota: 10,000 list updates and 10,000 lookups a day. A
running Cra fetches list updates once a day
(`engine/chromium/patches/safe-browsing-update-interval.patch`; Chrome uses Google's ~30
minutes), plus a full-hash lookup when a URL matches a list. A launch fetches 1–5 minutes
in only when the lists are a day old; otherwise its first update waits until a day after
the last one (`safe-browsing-launch-update.patch`, #1444: the time is kept as the
modification time of `CraListsUpdated` in the Chromium folder's `Safe Browsing`), so an
install costs about one update a day however often Cra restarts. An alert policy in the
project emails at 7,000 a day; ask for more on the API's Quotas page in the Cloud console
(the Cloud Quotas API can't). Once the quota allows it, shorten the interval in the
patches. A client over quota backs off (up to 24 hours) and its lists go stale until an
update succeeds.

The Safe Browsing API is for non-commercial use. Google's commercial service, Web Risk,
is not a drop-in: it has its own endpoints and request format, so Chromium would need
a patch to its update and full-hash protocol.

## Updates

Cra updates itself the way Arc does, with [Sparkle 2](https://sparkle-project.org)
(`scripts/fetch-sparkle.sh` puts a pinned, checksummed release in `vendor/sparkle`). Every
8 hours it reads `releases/latest/download/appcast.xml`, downloads a newer `Cra.zip` in
the background, installs it when Cra quits, or restarts into it by itself once the user
is away. Cra menu ▸ Check for Updates… and Settings ▸ Advanced ▸ "Automatically update Cra"
are the controls. Details and Arc's original are in `docs/arc-reverse-engineering.md`
("Software updates").

- **Signing key.** Updates are accepted only when `Cra.zip` carries an EdDSA signature
  matching `SUPublicEDKey` in `resources/Info.plist`. The private key is in the login
  keychain of the Mac that made it (`vendor/sparkle/bin/generate_keys --account cra`,
  made 26 Oct 2026) and in the `SPARKLE_PRIVATE_KEY` secret. Back it up
  (`generate_keys --account cra -x <file>`): without it, installed copies can never be
  updated again.
- **Appcast.** `scripts/release.sh` ends with `scripts/appcast.sh`, which signs the final
  `Cra.zip` and writes `build/dist/appcast.xml`; the workflow uploads it with the other
  assets. Each archive holds one CPU's app, so Intel copies have their own feed:
  `build.sh` points their `SUFeedURL` at `appcast-intel.xml`, which signs `Cra-Intel.zip`. `CRA_RELEASE_NOTES=<file.html>` adds release notes to the update window.
- **Version numbers.** Sparkle compares `CFBundleVersion`, the build number `build.sh`
  takes from the clock, so every release is newer than the last.
- **Dev builds** have no feed (`build.sh` drops `SUFeedURL` unless `CRA_RELEASE=1`), so they
  never replace themselves with a release. To test, run a copy with
  `CRA_UPDATE_FEED=http://127.0.0.1:8889/appcast.xml` (and `CRA_UPDATE_IDLE_SECONDS=0` for
  the automatic restart) against a local appcast made with `CRA_UPDATE_URL=… scripts/appcast.sh`.
- Copies from before the updater (0.1.0, 0.1.1) update once by hand: rerun the install line.
- **Deltas.** For each CPU, `release.sh` downloads the previous New and pinned Stable ZIPs once per
  distinct version and checks their Sparkle signatures before extracting them. `appcast.sh` applies
  each patch locally and signs only successful patches smaller than the full ZIP. The full ZIP
  stays available for other builds and failed patches. Publish the `Cra*.delta` files alongside
  the ZIPs and feeds (the workflow uploads `dist/*` and includes patches in `SHA256SUMS.txt`).
  Set `CRA_DELTAS=0` to skip automatic downloads or supply `CRA_DELTA_PREV_APPS` with local app
  paths, one per line. Test with `scripts/test-appcast-deltas.sh`.
- **Fetching Sparkle** takes a kernel lock (`lockf` on `vendor/.sparkle.lock`), so the test suites `scripts/test.sh`
  runs side by side don't replace the folder under each other, and a killed fetch leaves no lock behind
  (`scripts/test-fetch-sparkle.sh`).

### Channels: New and Stable

Since GitHub #476 (17 Nov 2026) a release reaches New the day it ships and Stable once Victor promotes it, so a
release that breaks something can be left behind. Settings ▸ Advanced ▸ "Update channel" picks one per Mac (user
default `updateChannel`, CraCore `UpdateChannel`); a Mac starts on New. Stable is `scripts/stable-version`.

- **Feeds.** Every release carries, per CPU, `appcast.xml` (what every Cra reads, and New: the newest release, then
  the Stable one) and `appcast-stable.xml` (Stable alone; `-intel` names for Intel). `scripts/appcast-feeds.py` writes
  both; `scripts/release.sh` fetches the Stable release's own appcast so its signed item is copied unchanged.
- **CEF and the engine.** The newest release in `appcast.xml` carries
  `<sparkle:minimumUpdateVersion>202611161309</…>` (Cra 0.1.44, the first on Chrome's engine). Every Cra since 0.1.2
  ships Sparkle 2.10, which skips such an item below that build, so a Cra on CEF updates only to Stable, and 0.1.44
  and 0.1.45, which have no channel switch, still update to the newest.
- **Promote** with `scripts/promote.sh <version>` (`--dry-run` first): it rewrites both feeds on the latest release
  from the two releases' own appcasts, sets `scripts/stable-version` and commits it with `scripts/feed-counts.tsv`
  (those two files only); push main before the next release, which reads it. The site's download links
  and Homebrew (its cask and Cra's tap) still follow the latest release.
- **Feed counts.** Each download of a feed is one update check, which is how daily users are estimated. Uploading over
  a feed starts its GitHub download count over, so `scripts/promote.sh` first appends the latest release's feed counts
  to `scripts/feed-counts.tsv` (`scripts/feed-counts.sh <tag>`), committed with `stable-version`. The promotions of
  17 Nov (onto 0.1.45) and 18 Nov (onto 0.1.49) ran before this and lost theirs.
- **Going back.** Sparkle never installs an older version: a Mac switched to Stable stays where it is until Stable
  passes it, and Settings offers Stable's disk image (`Cra.dmg` beside its `Cra.zip`) to install it now. An engine
  profile opens on Cra 0.1.43 (CEF) with its cookies and tab history (Migration scenarios run in reverse, 17 Nov).
  An update a Mac already downloaded from New still installs when it quits.
- **Tests.** `scripts/test-update-channels.sh` (in `scripts/test.sh`) serves the fixture feeds and asks the vendored
  Sparkle what each build is offered; scenario `update-channel-stable` covers Settings. `scripts/test-feed-counts.sh` runs
  `promote.sh` with a stand-in `gh` in a git copy and checks the counts are kept before the upload and
  committed with `stable-version`, and nothing else.

## The Chromium engine

Cra runs on Chrome's own framework with Cra's layer, patches and branding built in: the engine
([chromium-engine.md](chromium-engine.md)). `scripts/build-chromium.sh` builds it from a Chrome stable tag
(`CHROMIUM_TAG`, `CRA_ARCH=arm64|x64`; ~45 GB for the checkout, 2–4 h a CPU on the M2 Max, official build with
ThinLTO and PGO, H.264/AAC), after `engine/chromium/apply.sh` puts the layer, the hooks, Cra's patches,
ungoogled-chromium's and the branding in the tree. Publish both CPUs into one pre-release:

    scripts/publish-engine.sh                      # Apple silicon asset (engine-<version>-<n>)
    ENGINE_CPU=x64 scripts/publish-engine.sh       # Intel asset, same release

`scripts/fetch-engine.sh` pins `ENGINE_VERSION` and `ENGINE_RELEASE`; bump the `-<n>` suffix to publish a changed
build of the same Chrome version.

**A release ships an engine with every Chrome security fix.** Pushing a `vX.Y.Z` tag from Claude Code runs
`scripts/check-engine-release-hook.sh`, which stops the push when `ENGINE_VERSION` lacks a security
fix Chrome stable has shipped or the stable Mac build Google serves is newer, or when the pinned release lacks the
arm64 or the Intel archive. The check reads each CVE in the Chrome Releases posts and looks for its bug in
Chromium's commits, so an engine on a newer Beta branch is checked too (on 159.0.8154.13 Beta, the old number
check missed 158's critical CVE-2026-134401). `.github/workflows/engine-updates.yml` runs it hourly and opens an
issue naming the CVEs and the build to move to; `release.sh` checks again (`scripts/check-engine-update.sh --check`). `CRA_ALLOW_OLD_ENGINE=1`
ships the pinned engine anyway, for an urgent fix while the new one builds; in CI that's the repository variable
`CRA_ALLOW_OLD_ENGINE` = `1`, deleted after the release.

To move to a new Chrome stable: `CHROMIUM_TAG=<version> scripts/build-chromium.sh sync`, then `apply`; a patch
that no longer applies is rebased in `engine/chromium/patches` (`apply.sh` names it), then `gen` and `build` for
each CPU, the scenarios on the new build (`scripts/scenario.sh web-features` first), `publish-engine.sh` and the new
pin. `build-chromium.sh apply` and `publish-engine.sh` stop when the new Chrome has a page hook
(`WebContentsDelegate` method) that `Tests/web-features.tsv` doesn't map ([web-features.md](web-features.md)).

## Homebrew

```sh
brew install --cask cra
```

The cask is Homebrew's own, `Casks/c/cra.rb` in
[Homebrew/homebrew-cask](https://github.com/Homebrew/homebrew-cask), merged 5 December 2026
([#308358](https://github.com/Homebrew/homebrew-cask/pull/308358)). It installs `Cra.dmg` or
`Cra-Intel.dmg` from the tagged release, so it depends on the asset names in
[Cutting a release](#cutting-a-release). Its `livecheck` reads the repository's version tags
(`v0.1.64`), and Homebrew's autobump moves the cask to a new tag: a release needs nothing extra.
The cask says `auto_updates true`, so `brew upgrade` leaves installed copies to Sparkle. A change
to the cask itself is a pull request to Homebrew/homebrew-cask, which a maintainer reviews.

Someone who installed from the DMG first gets "there is already an App at
'/Applications/Cra.app'"; `--adopt` takes that copy over when it's the same version.

**Cra's own tap.** Before the cask was merged, Cra came from its own tap, now
[crabrowser/homebrew-tap](https://github.com/crabrowser/homebrew-tap) (`brew install --cask crabrowser/tap/cra`;
the older `victorkildahl/tap/cra` still works, GitHub redirects it). Its `bump-cra.yml` runs
every hour and, when `releases/latest` has a newer tag, rewrites the version and both checksums
from that release's `SHA256SUMS.txt`; `gh workflow run bump-cra.yml -R crabrowser/homebrew-tap`
runs it at once. Check a tap edit with `brew style` and
`brew audit --cask --strict --online crabrowser/tap/cra`.
