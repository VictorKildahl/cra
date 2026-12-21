# Cra for Windows (preview)

Cra's sidebar on Windows: spaces, pinned tabs that remember where they started, favorites,
Today tabs that archive themselves, the command bar, split view, Little Windows, private
windows and Arc's keyboard shortcuts, with your Arc sidebar imported in one go.

The Mac app is Swift on Chrome's own framework and can't run on Windows. This preview is a
separate app in this folder: Electron (Chromium) for the engine, plain HTML and JavaScript
for the sidebar, and the same decisions as the Mac app where it made sense to port them:
the Arc import reads `StorableSidebar.json` the way `ArcImporter.plan` does, and the space
themes are the Mac presets.

## Try it

Download `Cra-<version>-portable.exe` (runs without installing) or `Cra-<version>-Setup.exe`
from the release. It isn't signed yet, so SmartScreen asks first: More info ▸ Run anyway.

Setup asks whether Cra is for you or for everyone on the PC (you alone needs no administrator),
and where to put it. Settings ▸ Default browser opens Windows' own page for Cra, where you choose
it. Uninstalling asks before it deletes your data, and keeps it unless you say yes.

## Build

```sh
cd windows
npm install
npm start          # run it on the machine you're on
npm test           # the decisions (src/ modules without Electron), under plain Node
npm run test:app   # the real app, on its own data folder and a web server on this PC
npm run dist       # Cra-…-portable.exe and Cra-…-Setup.exe in dist/
npm run dist:test  # a Setup.exe to try, which doesn't update itself
```

From Linux or a Mac, build the Windows files with electron-builder's Wine image:

```sh
docker run --rm -v "$PWD":/project -w /project electronuserland/builder:wine \
  npx electron-builder --win portable nsis --x64 --publish never
```

## Layout

| File | What it does |
|---|---|
| `src/store.js` | The sidebar model, no Electron: spaces, pinning, moving, archiving, history, what the command bar suggests |
| `src/arc-import.js` | Arc's sidebar (Arc for Windows' own, or a copy from a Mac) as Cra spaces |
| `src/main.js` | The window, one `WebContentsView` per open tab, the command bar overlay, Little and private windows, permissions and downloads |
| `src/shortcuts.js` | Arc's keys, matched before a page sees them. A letter goes by what the key types, so they work on AZERTY and QWERTZ |
| `src/datafile.js` | Reads and writes `sidebar.json`, with the copy it falls back to |
| `src/permissions.js`, `src/links.js` | What a site may do, and where a link may go |
| `src/filter-lists.js` | Which block lists each level uses, no Electron |
| `src/adblock.js`, `src/adblock-build.js` | Downloads the lists, builds the engine off the main thread, blocks requests |
| `ui/` | The sidebar, the command bar and the Little Window bar |
| `installer/` | What Cra adds to electron-builder's installer |

Your data is `%APPDATA%\Cra\sidebar.json`. `sidebar.backup.json` beside it is the copy from the
last launch: Cra opens that one if the first is damaged, and keeps the damaged file.

## Keys

| Keys | Action |
|---|---|
| Ctrl T | Command bar (new tab) |
| Ctrl L | Edit the address |
| Ctrl W | Close tab (a pinned tab unloads and goes back to its pinned address) |
| Ctrl Shift T | Reopen the last closed tab |
| Ctrl S | Show or hide the sidebar |
| Ctrl D | Pin or unpin |
| Ctrl Shift C | Copy the address |
| Ctrl Shift = | Split view |
| Ctrl 1–9 | Spaces |
| Alt 1–9 | Favorites |
| Ctrl Alt ← → | Previous or next space |
| Ctrl Alt ↑ ↓, Ctrl Tab | Previous or next tab |
| Ctrl Alt N | Little Window |
| Ctrl Shift N | Private window |
| Ctrl F | Find on page |
| Ctrl , | Settings |
| Ctrl Shift L | Library (archive) |

## Ad blocking

On by default, with the Mac app's three levels (Settings ▸ Block ads and trackers): Standard,
Strict and Off. Right-click a page to pause it on that site. Standard is the two host lists in
`resources/blocklist` and uBlock Origin's rules for YouTube; Strict adds EasyList, EasyPrivacy and
all of uBlock Origin's and AdGuard's. Downloaded lists are fetched again after a day. The engine is
[@ghostery/adblocker](https://github.com/ghostery/adblocker) (MPL-2.0). Everything is decided on
this PC: the only requests are the downloads of the lists themselves.

## Extensions, Boosts, Easels, Peek, updates

- **Chrome Web Store**: open it from Settings (or the command bar) and use “Add to Cra”.
  Extension buttons sit at the bottom of the sidebar. Built on electron-chrome-web-store and
  electron-chrome-extensions (both MIT). Electron doesn't run every Chrome API: extensions
  built on `declarativeNetRequest` (uBlock Origin Lite and other MV3 ad blockers) install but
  don't block.
- **Boosts** (Ctrl+Shift+B, or ⚡ in the address pill): colours, dark mode for any site, font,
  text size and case, Zap to hide an element, your own CSS and JavaScript. Same fields as the
  Mac's `Boost` where they translate to CSS.
- **Easels** (Ctrl+Shift+E): a board in a tab (`cra://easel/<id>`) for captures, pictures,
  links and notes. Ctrl+Shift+2 pins what the page shows to the last easel. Library ▸ Easels.
- **Peek**: Shift-click a link, or follow a link from a pinned tab or a favorite to another site.
  Esc closes it, Ctrl+O keeps it as a tab.
- **Updates**: the installed app (Setup.exe) checks every 4 hours, downloads in the background
  and asks to restart. The feed is `build.publish` in package.json: a release tagged
  `windows-latest` holding `latest.yml`, the Setup.exe and its blockmap. The portable exe can't
  update itself.

## Not there yet

- Safe Browsing: Electron doesn't have Google's warnings about dangerous sites.
- Ad-hiding rules that need more than CSS (uBlock's `:has-text()` and the like) are skipped.
- Live folders, Air Traffic Control, profiles per space, password import.
- A signed installer.
