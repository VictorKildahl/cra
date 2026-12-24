# Contributing to Cra

Thanks for helping. Bug reports with steps to repeat them are the most useful thing
you can send. Code is welcome too, within the few rules below.

## What fits

- **Arc parity by default.** Where Arc had a feature, Cra matches it: the same layout,
  shortcuts, animations and hover states. When you change one, compare it with Arc and
  include a screenshot or clip of both. Arc isn't the only source of truth, though: if
  Arc's way is unintuitive or worse than it could be, open an issue that makes the case,
  and we'll decide it on its merits.
- **New ideas go to Discussions.** A feature Arc never had goes in
  [Ideas](https://github.com/crabrowser/cra/discussions/categories/ideas), where others
  can upvote it. Issues are for bugs and for Arc features Cra is missing; an idea opened as
  an issue is labelled `not now` and closed, and may be moved there. An idea that shipped
  is labelled `shipped` and closed once it's 14 days old, and so is one still under 4 upvotes
  by then (`scripts/ideas-housekeeping.py`, weekly). One with more upvotes stays until it
  ships or is declined, and one labelled `planned` until it ships. What makes a good one is
  under [Features Arc never had](#features-arc-never-had).
- **No cloud AI.** Arc Max-style cloud features (anything that needs an
  API key or sends pages away) are out of scope. The exception is features powered by the device's
  own on-device Apple Intelligence model, which never send anything off it. On the Mac: Ask on
  Page, Tidy Tabs, Tidy Tab Titles, Tidy Downloads, Notify Me, 5-Second Previews and Instant Links (whose
  search queries go to the search engine as a normal search would), shown only when Apple
  Intelligence is turned on. On the iPhone: Browse for Me and Summarize, shown on every iPhone
  that can run Apple Intelligence and asking to turn it on when it's off.
- **Translations by their own maintainers.** Cra's own text follows the system language once a
  language is 90 % translated, each language kept by a volunteer (see
  [Translating Cra](#translating-cra)). Web pages and Chromium's own dialogs already follow the
  system language.
- **No account, and nothing shared without asking.** Everything stays on the user's Mac. The
  one exception is opt-in: anonymous usage stats and crash reports, off until the user turns
  them on ([docs/sharing.md](docs/sharing.md)). A feature doesn't add to what they send.
- **Native first.** The app is AppKit and SwiftUI; web content is Chromium, Chrome's own framework with a thin layer of Cra's.

For anything bigger than a bug fix, open an issue or a
[discussion](https://github.com/crabrowser/cra/discussions) first, so we can agree on
the shape before you spend the time.

### Features Arc never had

Parity comes first: Arc is sunset on 22 December 2026, so the first job is that everything
Arc did works in Cra, the way Arc did it. Arc is the reference, not the ceiling, though, and a
new feature fits when:

- **It solves a real problem.** Start from what gets in your way, not from a feature another
  browser has.
- **It builds on what's there.** Tabs, folders, spaces, splits and the command bar cover a
  lot. A new behaviour for one of those beats a new concept, and a new concept has to earn
  its place.
- **It looks like Arc could have shipped it.** It's built from Arc's own parts: its rows,
  pills, menus, spacing and motion. If it needs its own visual language, it probably doesn't
  fit.
- **Nothing leaves the Mac.** No account, server or cloud AI, and no new kind of data in the
  opt-in usage stats or the daily check-in that counts users (docs/sharing.md). Its switch is
  reported like every other one, so how many people use it shows. On-device Apple Intelligence is fine, and the feature stays hidden when it's
  off, like Tidy Tabs.
- **It stays out of the way.** People who never use it don't see new settings, badges or
  prompts.
- **One person can keep it working.** Cra has one maintainer and a UI that changes most
  days, which counts against anything that needs constant upkeep from that one person.

What feels out of place: anything that needs a sign-in or a server, AI that sends pages
away, a second design language, or a feature that's mostly settings.

Where Cra already differs from Arc, it's one decision at a time with a reason: favorites
belong to each space, and a collapsed space header keeps the space's icon.

To propose one, post it in
[Ideas](https://github.com/crabrowser/cra/discussions/categories/ideas): the problem,
which part of Cra it extends, and roughly how it would look. This list grows as original
features ship and there are real examples to point at
([#284](https://github.com/crabrowser/cra/discussions/284) is where it started).

## Getting set up

    git clone https://github.com/crabrowser/cra.git
    cd cra
    scripts/build.sh          # fetches the engine on first run, builds build/Cra.app
    scripts/build.sh debug    # debug build
    scripts/dev.sh            # dev loop: debug CraDev.app, rebuilds + relaunches on save

You need macOS 14+ on Apple silicon and Xcode 16+. With
[just](https://just.systems) (`brew install just`), `just` lists every script with what it
does, and `just build debug` runs `scripts/build.sh debug`.
[docs/development.md](docs/development.md) has the code layout, the `cra://` scripting
hooks and how to run a test instance next to your daily Cra.

The iPhone app needs no Chromium, only Xcode 26 with the iOS platform
(`xcodebuild -downloadPlatform iOS`):

    scripts/ios.sh build                          # builds into build/ios
    scripts/ios.sh run -CraOpenURL https://example.com
    scripts/ios.sh test CraUITests/PageMenuTests  # one UI test class

It matches Arc Search where the Mac app matches Arc; [docs/ios.md](docs/ios.md) has its layout
and [docs/ios-parity.md](docs/ios-parity.md) what's done and what's missing. Bugs and requests
for either app use the same issue forms, which ask which app it is.

## Taking an issue

Comment `/take` on an open issue to have it assigned to you, so everyone, the maintainer
included, can see you're on it and leaves it to you. Comment `/drop` if you stop, so someone
else can take it. An issue that already has someone assigned is theirs: pick another, or ask
on it whether they're still working on it. Issues labelled
[`good first issue`](https://github.com/crabrowser/cra/issues?q=is%3Aopen+label%3A%22good+first+issue%22+no%3Aassignee)
are a good place to start.

## Sending a change

1. Fork, branch from `main`, keep the change to one thing.
2. Match the code around you: naming and structure. Make the code explain itself first.
   Comment only what it can't say, keep it short, and link to the issue (#123) for the
   backstory. Older comments are often longer; don't copy that. Doc comments say *why*, not
   what. A value taken from Arc always says which Arc version it came from, and how it was
   measured if that isn't obvious.
3. Run it, `scripts/test.sh` and `scripts/coverage.py`. CI builds and signs Cra and runs those
   tests, but none of that sees the screen: say in the PR how you tested it, and add a
   screenshot or a short clip for anything visible. A fix for a bug that a test could
   have caught comes with that test ([docs/development.md](docs/development.md#tests)).
   `scripts/coverage.py` is CI's gate: of the lines you added or changed in files a test
   compiles, at least 70 % must run under a test. Run it before you push; on GitHub it
   fails only after the pull request has waited its turn for a runner.
   Not finished yet? Open it as a draft. A draft runs no tests or builds on GitHub, since there
   are few Macs there to run them; they start when you mark it ready for review.
   A draft that has been quiet for 3 days is closed (`scripts/draft-housekeeping.py`, daily),
   unless you asked something there and we haven't answered. Reply on it and we reopen it.
4. Don't touch the release pipeline, signing or the engine pin unless that's the point of
   the PR. Releases are cut by the maintainer.
5. A speed-up says how much: the number before and after, on the same data, and how it was
   measured. Without one a review can't weigh it against what it changes.
6. Link the issue as "For #123". An issue stays open until the release that ships its fix,
   and the maintainer closes it then, so "Fixes #123" gets edited out before merging.
7. Sign the [CLA](CLA.md) once: the bot asks on your first PR. Post its sentence alone in a
   comment of its own; a comment with anything else in it doesn't count.

[docs/reviewing.md](docs/reviewing.md) lists what a review checks, so you can check it first.

A Boost for the gallery on crabrowser.app/boosts needs no Swift: one `boost.json` in
[boosts/](boosts/README.md), which says what a gallery Boost may do and how to send one.

The website, crabrowser.app, is open too: [crabrowser/cra-website](https://github.com/crabrowser/cra-website)
takes fixes to help pages, copy and layout under the same rules (`/take`, the CLA, CI before merging). Its
[CONTRIBUTING.md](https://github.com/crabrowser/cra-website/blob/main/CONTRIBUTING.md) has the details.

## Translating Cra

Cra shows its own text (menus, the command bar, Settings, dialogs, the sidebar, the iPhone app) in the Mac's or
iPhone's first language, once that language is translated well enough, and in English until then. On the Mac,
Settings ▸ General ▸ Language picks another of Cra's languages. Websites keep their own language.

- **One maintainer per language.** Say on [Discussion #240](https://github.com/crabrowser/cra/discussions/240)
  which language you take. That person keeps the language's file and reviews other people's changes to it.
- **Your own words.** Translate by hand. Machine translation, filled in and sent as finished work, doesn't ship
  under anyone's name.
- **90 % to ship.** A language joins `resources/l10n/shipped.txt` once it translates 90 % of Cra's text on that
  platform ("ru" for both apps, "ru mac" or "ru ios" for one). After that, new text shows in English until it is
  translated, and the language stays.
- **Credit.** The release notes of the release that ships a language, and of every release that brings its
  translations further, name its translators.

How:

1. `scripts/l10n.py update <code>` (for example `ru`, `zh-Hans`, `pt-BR`) makes or fills
   `resources/l10n/<code>.lproj/Localizable.strings`: every string still to translate, commented out, with the file
   it comes from. Translate a line by writing the value and removing the `//`:

   ```
   "Close Tab" = "Закрыть вкладку";
   "Switch to %@" = "Перейти в %@";
   "%@ in %@" = "%2$@ в %1$@";
   ```

   English is the key. `%@` is a value Cra fills in (a name, a number); keep each one, and number them (`%1$@`,
   `%2$@`) to change their order. `"trigger.<command id>" = "words";` adds words the command bar finds that command
   by, as Arc's "little arc" finds Little Arc.
   The live folders' texts and macOS's and iOS's permission prompts ("Cra would like to access the camera") are in the same file.
2. Counted text ("1 tab", "5 tabs") goes in `Localizable.stringsdict`, with your language's forms (one, few, many,
   other). Copy an entry from `resources/l10n/en.lproj/Localizable.stringsdict` and translate its forms.
3. See it in Cra before it ships: every Cra carries the languages that don't ship yet too.
   `defaults write dk.kildahl.cra CraPreviewLanguage <code>` and a restart show yours (`defaults delete
   dk.kildahl.cra CraPreviewLanguage` goes back); a Cra you built (`scripts/build.sh`) shows your latest file, or
   run it with `CRA_L10N_LANGUAGE=<code>` for one run.
   `CRA_PSEUDO_L10N=1` shows every translated string accented, longer and in [brackets]: text cut short or left
   in plain English shows up at a glance.
4. `scripts/l10n.py check` (part of `scripts/test.sh`) catches a value that drops a `%@` or a broken file, and
   `scripts/l10n.py status <code>` says how far the language is on the Mac and the iPhone. Send it as a pull request.

For code: text a person reads goes through `L10n.tr("…")` (CraCore's `L10n`), counted text through
`L10n.plural("%lld …", n)` with its English forms in `resources/l10n/en.lproj/Localizable.stringsdict`. Settings rows
written with the Settings kit are found and translated by themselves.

## Chromium

The engine is Chrome's own framework, built from a Chrome stable tag with Cra's layer
(`engine/chromium/cra`), H.264/AAC and the patches in `engine/chromium/patches`
([docs/chromium-engine.md](docs/chromium-engine.md)). Its version is pinned in
`scripts/fetch-engine.sh`, which downloads the build from this repository's releases, so you
never need to build Chromium yourself. If your fix needs a change inside the engine, say so in
the issue first: the maintainer rebuilds the engine for it, and every patch has to be carried
through each Chrome update.

## Conduct and governance

Everyone in Cra's spaces follows the [Code of Conduct](CODE_OF_CONDUCT.md).
[GOVERNANCE.md](GOVERNANCE.md) says who decides what, and how.

## Security

Please don't open public issues for vulnerabilities. See [SECURITY.md](SECURITY.md).

## Licence

Cra is published under the [MIT licence](LICENSE). Before your first pull request lands, you
sign the [Contributor License Agreement](CLA.md): a bot asks on the pull request, and you sign
by commenting the sentence it gives. It transfers the copyright in your contribution to Cra's
owner, so all of Cra has one owner, and licenses it back to you so you can keep using your own
work however you like. You sign once, and it covers everything you've sent, before and after.
