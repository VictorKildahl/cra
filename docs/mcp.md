# Agents in Cra (MCP)

Cra can let the agents you already run, like Claude Code or Cursor, use the browser as it is:
your tabs, spaces and signed-in sessions, through the
[Model Context Protocol](https://modelcontextprotocol.io). Cra runs no model and calls no AI
service itself. The agent you connect reads what it opens, under that agent's own data rules.

Open **Settings ▸ AI ▸ Agents** (or **Cra ▸ Connect an Agent…**, also in the command bar) and click
your agent under **Connect an agent**. Cra writes itself into that agent's own MCP settings,
the way the agent's `mcp add` command would, and turns on **Allow local agents to control Cra**,
which is off until then:

| Tile | File (in your home folder) |
| --- | --- |
| Claude Code (desktop app or terminal) | `.claude.json`, `mcpServers` with `"type": "stdio"` |
| Claude Cowork (the Claude app's chats and Cowork) | `Library/Application Support/Claude/claude_desktop_config.json`; quit and reopen Claude |
| Codex (desktop app or CLI) | `.codex/config.toml`, a `[mcp_servers.cra]` table |
| Cursor | `.cursor/mcp.json` |
| T3 Code, Conductor | they run Claude Code and Codex, so Cra goes in those files (Codex's only when `~/.codex` exists) |
| Other Agent: VS Code, Windsurf, Gemini CLI, LM Studio | `Library/Application Support/Code/User/mcp.json` (`servers`), `.codeium/windsurf/mcp_config.json`, `.gemini/settings.json`, `.lmstudio/mcp.json` |

Only Cra's own entry changes: the rest of the file, other servers and the entry's other keys
(an `env`, a timeout) stay, and the file keeps its permissions (a link stays a link). A file Cra
can't edit safely (JSON with comments, a Codex server written inline) is left alone, and the
tile says so. A tile says **Added** when the entry runs this Cra, **Update** when it points at
another copy or an older location (click to fix), and is dimmed when the agent isn't on this Mac.
Right-click a tile to remove Cra again or show the file. CraDev adds itself as `cra-dev`.
`MCPAgentSetup` in CraCore decides every edit; `CRA_AGENT_CONFIG_HOME` points a test copy at a
made-up home folder.

For any other agent, **Copy MCP Configuration** and add the entry by hand. For Claude Code by hand:

    claude mcp add cra -- "/Applications/Cra.app/Contents/MacOS/Cra" --mcp "$HOME/Library/Application Support/Cra/mcp.sock"

The same setting lets Claude Code reach Cra through the Claude in Chrome extension: only while it
is on does Cra write that extension's native messaging host for Claude Code, or link the one
Claude Code installed in a browser you imported from, and turning it off also ends the connection
the extension already has. A host file you put in Cra's own NativeMessagingHosts folder yourself
stays.

### Profiles agents can access

**Settings ▸ AI ▸ Agents ▸ Profiles agents can access** keeps agents to some of your profiles, say Work
and not your personal one (Discussion #1183). It is the **Profiles** line in the **Agents can use
Cra** card, a menu with **All Profiles** and one item per profile. **All Profiles** is checked by
default and covers profiles you add later. Uncheck it, or uncheck one profile, and only the checked
profiles count: the others stay checked, and a profile made after that starts unchecked. Checking
**All Profiles** again keeps your selection for the next time you uncheck it. It is saved in
`mcp.json` (`profiles`, absent for All profiles).

A locked space (Discussion #929) is closed to agents while it is locked, whatever its profile: its tabs aren't in
`tabs_list` or `tabs_search`, a tab ID from it is refused like a closed tab's, and naming it, or opening a tab with it in
front and no space named, answers that the user can unlock it in Cra. `history_search` still returns pages visited there.

An agent sees nothing of an unchecked profile: its tabs aren't in `tabs_list` or `tabs_search`,
its spaces can't be named (a wrong name lists only the spaces it may use), and a tab ID from it is
refused like a closed tab's, in a batch too. Tabs can't be moved into its spaces or gathered from
them. With no space named, a tab or windowless page opens in the space in front if the agent may
use it, else the first space it may. `history_search` returns only pages visited in checked
profiles (history saved before Cra kept profiles only under All profiles), and `site_notes` uses
the profile's own notes (below). Unchecking a profile takes effect at once: calls in flight in
its tabs stop, its windowless pages close (with their downloads) and its pages stop reporting to
the agent.

Claude in Chrome reaches Cra through one native messaging helper that serves the extension in
every profile it is in, and Cra can't tell which profile a call came from. So while only some
profiles are checked, Cra pauses it as if **Allow local agents to control Cra** were off (the
connection it has ends too). Agents connected to Cra itself keep working, and **All profiles**
brings Claude in Chrome back.

Cra doesn't have to be open. When an agent starts and no Cra is listening, its bridge answers the
agent's handshake (initialize, ping and the tool list, without the tools turned off in that Cra's
settings) by itself, so an agent session that never uses Cra doesn't open it: Claude Code starts
every MCP server with each session (`MCPOnDemand`, #1570). On the agent's first tool call the bridge
opens Cra in the background with its windows hidden, and the call goes through once Cra is ready (up
to 45 seconds); if Cra can't be reached, that call fails with the reason and the next one tries again.

The bridge lasts as long as its agent, not as long as Cra (#2567), so agents that never start an ended
server again, like Claude's desktop app, keep Cra's tools when Cra restarts into an update. When Cra
closes, a call it hadn't answered fails with "Cra closed before it answered": it isn't sent again, since
it may have run. The next call connects to the new Cra after the session's handshake is replayed to it.
For the first 20 seconds the bridge waits for Cra to come back by itself (`MCPAgentLaunch.returnWait`);
after that it opens Cra hidden, as it does for an agent that starts without one. When Cra itself goes on
and only closes the agent's connection (**Take Over**, **Forget**), the bridge ends too, so a stopped agent
can't come back by its next call (`MCPAgentLaunch.closedOnPurpose`).

**Quiet agents make room for others.** When 24 of the 32 places are taken, Cra asks the agents that have had no
answer for 15 minutes to give theirs back, the longest quiet first and only as many as it takes to be under 24 again
(`MCPIdleRelease`, #459). It looks once a minute and whenever another agent connects. The agent's session goes on: its
bridge answers pings and tool discovery itself and connects again at the next tool call. A `ping` doesn't count as work.

An agent keeps its place while it is at work or would lose something: a windowless tab or a pane it opened, a mock, a
header rule, a clean profile, script state, or a named `cra` session. A tab it only read doesn't count. Cra asks with
`notifications/cra/idle`; the bridge lets go only when no request is unanswered, so a call already on its way goes
through. Older bridges, and clients connected to the socket without one, can ignore it and stay connected.

A Cra that an agent opened quits by itself 15 seconds after the last agent disconnects (90 seconds if no agent ever
connected, so you have time to allow a new one), without asking, unless you have clicked or typed
in one of its windows or taken over from an agent, in which case it stays like any Cra you opened.
Coming to the front alone doesn't count, since macOS can hand the front to a hidden app when
another one quits. A download or an open dialog holds the quit back. A Cra that is already running
on that data folder isn't opened again: an agent that starts while another agent's Cra is still
starting waits for that one. A copy on another data folder (`CRA_DATA_DIR`) doesn't count: the
bridge opens its own beside it. **Allow local agents to control Cra** still decides: with it off, the bridge opens
nothing and fails at once with "Agents are turned off in Cra ▸ Settings ▸ AI ▸ Agents"
(`MCPAgentLaunch`, `MCPAutoQuit`). A Cra opened that way doesn't bring itself to the front when it has
started (`MCPAgentLaunch.activatesAtLaunch`). After moving the app or changing data folders, the tiles
say **Update**.
CraDev has its own data folder and socket.

The first time an agent connects, Cra asks: **Let "Claude Code" use Cra?** with the app it runs
in. Until you answer, its calls are refused with a message to wait. Cra remembers the answer per
agent (its name and the code-signing team of the program that started it, so an update doesn't
ask again) in `mcp.json` in the data folder. Settings ▸ AI ▸ Agents lists the agents you answered along with each launcher's path or signing identity (hover for the full path, or right-click to copy or show it in Finder);
**Forget** clears the saved answer and closes the agent's open connections; the agent asks again
next time, or connects right away while auto-approval is on.

If you run unsigned local tools or version-managed runtimes whose path changes on every update,
**Settings ▸ AI ▸ Agents ▸ Approve local agents without asking** (`approvesAgents` in `mcp.json`, off by
default) lets any agent you haven't answered connect without the prompt. An agent you refused is
still refused under the same name and launcher, but a program chooses the name it sends, so with
this on, any program on the Mac can use Cra.

While an agent acts in a page, a dark pill at the bottom of the window it works in shows the
agent's face and what it does ("Claude Code is clicking “Sign in”"; each new step slides in), with
**Take Over** (or ⌘.): that agent's session disconnects and its calls stop. MCP stays on, so other
agents keep working and the stopped one can connect again; only Settings turns it off. The pill
stays while the agent works and goes after its last action; reading, organizing tabs and notes
never show it. While the agent acts in a tab you aren't looking at, the pill is only the agent's
face, still, where the pill would be: no words and no motion over the page you read. A click on
the face opens the whole pill, and ⌘. takes over either way. The pill follows the tab in front as
soon as you switch, not at the agent's next step: whole on the agent's tab, the face on any other,
also after a click on the face. When an agent works in two tabs, or two agents work in one window,
the tab in front decides, not the last step: on an agent's tab the pill stays whole with that
agent's words about that tab and its Take Over, and a step in a tab you aren't looking at changes
nothing over it. A tab counts as the agent's until its last step there is as old as the time the
pill stays (below). On hover the whole pill shows a ×,
which puts it away until that agent's session ends without stopping the agent; ⌘. still takes
over while it acts in the window.

Settings ▸ AI ▸ Agents has three more choices from Discussion #1123, each off until you turn it on:

- **Show the pill only on pages the agent works in.** Each tab an agent works in has a pill of its
  own, with that tab's last step, drawn only while that tab is on screen (in a split, over the
  agent's pane alone). A page the agent doesn't work in shows nothing, no pill, no face and no Take
  Over, and ⌘. there stops that page loading. Go back to the agent's tab while its pill lasts and the
  pill is there again with its own words.
- **Agent card in the sidebar.** A card at the bottom of the sidebar, in the player's stack, for each
  tab an agent works in while that tab isn't on screen: the agent's face, what it last did there and a
  small turning ring (still with Reduce Motion). A click on it opens that page.
- **Mark in the sidebar.** Besides the face on the row: a soft glow in Dia's gradient round the row and
  a favorite's tile, slowly pulsing (Glow around the row, which replaced Ring around the icon; a saved ring
  loads as the glow), a tint of it over the row and a gradient rim on a favorite (Tinted row), or a face on
  the icon of each space an agent works in, its tip naming the agent and its tabs (Face on the space).
  With Reduce Motion the glow's pulse and the row's shimmer stay still.

The same face sits at the end of the sidebar row of every tab an agent works in, reading too.
The pill, the row's face and the cursor stay 10 seconds after the agent's last step, so they don't
come and go while it thinks; Settings ▸ AI ▸ Agents ▸ Keep an agent on screen for picks 5,
10 or 30 seconds or a minute (`lingerSeconds` in `mcp.json`). When you are looking at the tab the agent acts in,
the face is its cursor: it glides to what the agent points at, slowly enough to follow, rests on it
for a moment and squishes when it clicks, so a page never changes without you seeing what was
clicked. When the agent acts on something out of view, the page scrolls to it smoothly while the
cursor looks that way, and its wheel scrolls are paced under the cursor, so the page never jumps
somewhere you didn't see it go. Steps a few milliseconds apart change the pill's words at most once
every 0.7 s, the latest winning. On a tab you aren't looking at there is no cursor and the agent
works at full speed.

Settings ▸ AI ▸ Agents ▸ Glow on the page an agent controls (off until you turn it on, `pageGlow` in
`mcp.json`) adds a soft glow from the edges of that page, in Dia's theme gradient, while the pill is up
over it. It brightens a little at each step and stays still between steps (one strength throughout
with Reduce Motion on), goes when another tab comes to the front and comes back with the agent's
tab, and goes at once on Take Over. It is drawn above the page, so pages can't see it and
`page_screenshot` never captures it.

Settings ▸ AI ▸ Agents ▸ **Show what agents do** (off until you turn it on, `showsWork` in
`mcp.json`) opens pages an agent creates with `tab_open` as selected sidebar tabs in front of you,
overriding `windowless=true` and `select=false` (except `windowless=true` with `clean=true`, which
has no sidebar profile and stays windowless). With **Open them ▸ In the background** under it
(`showsWorkBehind`), they are tabs behind the one you are on instead: `select=true` and
`activate=true` don't move you, `splitWith` a tab on screen is refused, and a tab opened by a page an
agent works in out of your sight (a `target=_blank` link, `window.open`) opens behind too. `tab_show`
still shows a tab. When the setting changes how a page opens, the `tab_open` reply includes
`shownToUser` explaining why.

## How an agent works in Cra

An agent works next to you, not on your screen. Every tool works on hidden tabs, in covered
or minimised windows and with Cra in the background:

- `tab_open` opens a tab like a ⌘-clicked link: in the today list of the current space (or the
  space named by `space`), loading, unread and not selected. Cra doesn't come forward.
  `select=true` also shows it in its window; `activate=true` brings Cra to the front. Pass
  `splitWith` a tab ID from `tabs_list` to open the new page beside that tab, creating or extending
  its split. The new pane inherits the target's space; the response includes `splitId` and
  `paneTabIds`. For a target currently visible in a window, pass `select=true` or the request is
  refused. `select=true` focuses the new pane. Use the pane `tabId` with page tools. Pass
  `captureNetwork=true` to start `page_network` capture before the initial load (unavailable on
  sites that open in Safari's engine). With **Show what agents do** on, `tab_open` opens as a
  sidebar tab instead, selected or behind as set there (except `windowless=true` with `clean=true`) and returns
  `shownToUser`.
- The first time a client works in a page, Cra turns on DevTools focus emulation for it, so the
  page runs as a focused, visible page: input lands, animations run, and screenshots work.
  If you switch away from a call using the camera or microphone and automatic Picture in Picture
  is allowed for that switch and site, the call sees its actual visibility so it can open its PiP
  window. Focus emulation resumes when you return to the tab, the call stops capturing, or
  Chromium declines the request.
  When the last client disconnects and no `cra` session is kept (or MCP is turned off) those pages go back to normal.
- A sleeping tab wakes in the background when a tool needs it, and a tab an agent works in
  counts as used, so tab sleeping and freezing wait as they would after you looked at it.
- `tabs_list` lists your tabs in sidebar order with their space, section (favorites, pinned,
  today), folder, and split membership (`splitId`, `splitPaneIndex`, `splitPaneCount`). `owned`
  marks tabs opened by this session: both windowless pages (which close when the session ends) and
  sidebar tabs or split panes opened via `tab_open` (which stay open after the session ends, and
  remain protected from `tab_close` if pinned; a handoff tab promoted to a regular sidebar tab becomes
  `owned: false`). Pass `ownedOnly=true` to return only this session's `owned: true` tabs (omitting
  `openerTabId` when the opener is not in the returned list). `active`
  marks the tab on screen in the window you used last; `selected` marks each window's shown tab.
  A link or popup tab can include `openerTabId`, the `id` of the tab it came from. Both
  must appear in this list, in the same profile, with their original page instances still
  live. Cra omits it for windowless pages, restored tabs and openings where the new page
  was unavailable at creation. This records a tab relationship. It does not attribute
  the opening to a particular click or imply that scripts can access `window.opener`. Tabs with an
  open JavaScript dialog include `dialog`, and tabs with a native browser prompt or blocked
  external-app link include a read-only `blocker` (`kind`: `permission`, `external_app` or
  `bubble`; `state`: `waiting`, `blocked`, `denied`, `ignored` or `cancelled`, plus `origin`,
  `scheme` or `detail` when applicable; see **Prompts only the user answers** below).
- `tab_close` closes today tabs, as ⌘W does, and split panes this connection opened. Pinned tabs,
  favorites and split panes this connection did not open stay.
- `tabs_search` finds open tabs when every query word appears in the title or URL. Optional `space`,
  `folder`, and `section` filters match exactly, ignoring case. Results keep sidebar order, return
  up to 50 by default (200 maximum), and report the match count and whether results were truncated.
- `tab_move`, `tab_update`, `folder_create`, `folder_rename` and `folder_delete` organize the sidebar
  as a drag or a menu does: move a tab to another space, to its favorites, pinned or today section,
  into a folder or after another tab; rename, mute, put to sleep or wake it; make a folder in a
  space's pinned section, rename it, or delete it. `folder_delete` refuses a folder that still holds
  tabs unless `moveTabsToToday=true`, which moves them to Today first, so an agent never archives
  them; ⇧⌘T brings a deleted folder back. Live folders are changed only in Cra.

Private tabs and Little Windows are never listed or reachable, even with a known ID. Agents
work only in web pages (http and https): Chrome's settings and password pages, extension pages,
DevTools and local files are listed (`webPage: false`) but refused, and clicks or typing into an
extension's frame inside a page (a password manager's menu) are refused too.

## Tools

| Tool | What it does |
| --- | --- |
| `tabs_list` | Your tabs in sidebar order, plus this connection's windowless pages (`ownedOnly=true` returns only tabs opened by this session) |
| `tabs_search` | Search open tabs by title and URL; optionally filter by space, folder and section |
| `tab_open` | Open an HTTP(S) page in the background, optionally beside a tab in Split View (`space`, `splitWith`, `select`, `activate`, `windowless`, `handoffCapable`, `captureNetwork`); a windowless page can be sized (`width`, `height`, `deviceScaleFactor`, `mobile`), set its colour scheme (`colorScheme`), open in an empty profile (`clean`), or opt into `handoffCapable=true` |
| `page_viewport` | Change a windowless page's size or colour scheme (`colorScheme`), or `reset=true` back to 1280×800 and the browser's appearance |
| `tab_show` | Select a tab in its window; `activate=true` also brings Cra forward |
| `tab_close` | Close a today tab or this connection's own split pane |
| `page_read` | Visible text in pages of up to 20,000 UTF-16 units, and up to 50 links; optional `selector` scopes to one renderable HTML container; with `ref`, only text added since first touching a field |
| `page_snapshot` | Accessibility tree with stable refs, including same-site iframes and open shadow roots; `rootRef` or `selector`, `viewport`, `interactive` and `query` narrow it, `maxElements` caps elements per page (1–600), `offset`/`nextOffset` paginate matching elements, and `since` diffs against a returned `snapshotId` |
| `page_screenshot` | Screenshot of any tab, hidden ones included: viewport JPEG (at most 1280 px, with its size for x/y) by default, or `fullPage`, `ref`/`selector`, `format` (`jpeg`/`png`), opt-in `nativeResolution=true` (unscaled backing pixels, PNG by default, bounded by 16,384 px / 16 MP), and opt-in `saveToFile=true` (writes a private file in `mcp-exports` up to 32 MiB, bypassing the inline payload limit for full-viewport Retina PNG visual QA); without `saveToFile=true`, nothing is written to disk |
| `page_navigate`, `page_history`, `page_wait` | Navigate (optionally starting `captureNetwork`), back/forward/reload, wait for an `event` (console, response, dialog, download, closed) or for an exact URL or `urlPrefix`, title, text (or its absence) or element state |
| `page_click` | Click a ref, selector or x/y; `button` left/right/middle, `clickCount` 1–3, `modifiers` |
| `page_hover`, `page_scroll` | Pointer moves and wheel scrolling at a ref, selector or x/y |
| `page_type` | Type text, into a target or wherever focus is (rich editors, iframes) |
| `page_fill` | Replace a field's or editor's content |
| `page_press` | A named key or any one character with modifiers, so ⌘K, ⌘A, ⇧Tab |
| `page_select` | Choose an option by value or label: a `<select>`, a typeahead combobox, or a button that opens a listbox |
| `page_batch` | Up to 50 page tool calls on one tab in one request; the first failure stops the rest |
| `page_network` | Requests since capture started: method, redacted URL, type, status; pass `id` for redacted headers, redirects, timing and initiator, and `body=true` for bounded redacted text bodies (`body=true` requires **Let agents run JavaScript in pages**) |
| `site_notes` | Plain-text notes the agent keeps per site, shown at the top of that site's snapshots |
| `history_search` | Your history, newest first, only with **Let agents read your history** on (off by default) |
| `tab_move`, `tab_update`, `folder_create`, `folder_rename`, `folder_delete` | Organize the sidebar (see above) |
| `page_dialog` | Accept or dismiss an alert, confirm, prompt or Leave Site? |
| `page_console` | Console messages, uncaught exceptions and browser messages with one-level object previews; optional `sinceId` returns only newer retained entries; pass `id` for full text, stack trace and deeper object details |
| `page_styles` | Computed styles, matched CSS cascade rules and optional `box` model geometry for an element (`ref` or `selector`) without running JavaScript in the page |
| `page_drag`, `page_upload` | Native HTML or pointer drags from a main-document `ref`/`selector` to `targetRef`/`targetSelector`, or a stroke through screenshot points (`path`: a canvas, slider or map); choose files for a file input, or the file chooser a button opens |
| `page_pdf` | Print to a new private PDF in the data folder's `mcp-exports` folder |
| `page_download`, `download_status`, `download_cancel` | Signed-in downloads in a windowless tab |
| `page_evaluate` | JavaScript, only with **Let agents run JavaScript in pages** on (off by default) |
| `page_mock` | Mock or fail matching HTTP(S) requests on a loopback tab without hitting the network, only with **Let agents run JavaScript in pages** on (off by default) |
| `tab_handoff` | Hand a `handoffCapable` windowless page to the user in a non-focus-stealing Little Window (`start`), poll read-only state (`status`), wait up to `timeoutMs` (`wait`, 1,000–120,000 ms, default 30,000 ms), consume explicit user return once (`resume`), or cancel and destroy it (`cancel`); requires a persistent MCP connection |
| `browser_headers` | Inject, override, or remove HTTP request and/or response headers on the calling session's attached tabs via in-memory session rules (clears on session end, Take Over, or Abort), only with **Let agents run JavaScript in pages** on (off by default) |
| `browser_repl` | Run bounded async JavaScript in a sandboxed `CraPluginHost` helper to orchestrate allowed Cra tools via `cra.<tool>(args)`, `cra.sleep`, `cra.help([tool])`, `args`, and per-session in-memory `state`, only with **Let agents automate multiple browser actions** on (off by default) |

Arguments are checked before anything happens, and a refused call says why (`page_click needs
a target: ref, selector or x/y.`).

### Finding things

`page_snapshot` returns the page's elements with refs. A ref points at one node and never moves
to another: if the page replaces the node, the ref is stale and the tool says so; take a new
snapshot. Big pages are cut off at 600 elements (or `maxElements`, 1–600) or 120,000 serialized bytes
(`truncated: true` with `truncatedBy: "elements"` or `"bytes"`, `totalMatched`, optional
`omittedRoles` capped at 10 keys with the tail folded into `"other"`, and a matching `hint`;
non-truncated responses omit `totalMatched` and `omittedRoles`).
`viewport=true` (default `false`) includes only rows whose layout box has a positive-area
intersection with the current viewport (including same-site iframe viewport bounds), without
scrolling, changing focus, or reading cross-site frame internals. Viewport filtering runs before
`offset` and truncation limits, while refs remain stable across full and viewport snapshots of the
same document. Layout-box intersection does not guarantee an element is visible, unoccluded, or
clickable: nested ancestor `overflow` clipping, `clip-path`, `mask`, `opacity: 0`, `z-index`
overlays, and CSS transforms on iframes are not evaluated. `interactive=true` keeps only controls and headings, and `query` keeps elements whose name has
those words (or whose role is that word). `compact=true` keeps the same elements, stable refs,
states (including `false`), notes, pagination and budgets, returning top-level `columns`
(`["role", "name", "ref", "attrs"]`) and `[role, name, ref, attrs?]` rows (with `attrs` omitted
when empty).

If the result has `nextOffset`, pass that number as `offset` with the same filters to resume at
the first omitted match. Offsets count matching elements from zero. Each call reads the live page,
so inserts and removals can shift the results. An offset past the end returns an empty `elements`
list and a hint to restart. If even the first match cannot fit, there is no `nextOffset`.
Refs work for nodes in open shadow roots and in iframes from the same site as the page.

Every `page_snapshot` response returns a monotonic `snapshotId` (`s-<prefix>-<seq>`). Pass it back
as `since` on a later call for the same tab and scope (excluding `compact`, so default and
`compact=true` share the same cursor and identical snapshots reuse the same `snapshotId`):

- If nothing changed, the reply returns `unchanged: true` and keeps the same `snapshotId`, omitting
  `elements` and `notes`.
- If a small part changed, the reply returns a delta with `added`, `changed` (each row includes a
  `previous` map of only the changed fields, with `null` for newly added attributes), `removed`, and
  `reordered: true` when surviving elements changed order, omitting `elements` and `notes`.
- Otherwise, the reply falls back to a full snapshot with `diffFallback` set to `navigated`,
  `expired` (unknown, cross-tab, or evicted from the 6-entry / 256 KiB per-tab LRU ring buffer),
  `scope_mismatch`, `truncated`, or `changed_too_much` (more than 40% changed units, a pure reorder,
  or delta bytes at least 50% of the full snapshot).

```sh
cra page_snapshot tabId=<id> since=s-a1b2c3d4-1
```

Pass `rootRef` to restrict `page_snapshot` to a known node and its descendants before applying
`interactive`, `query`, `offset`, and the element/byte budget (same-site iframes, open shadow roots,
and editable-value suppression keep their usual rules). A stale, removed, hidden, cross-page, or
wrong-tab `rootRef` fails rather than falling back to the whole page, and taking a scoped
snapshot leaves other live refs on the page valid.

`selector` does the same from a CSS selector that matches exactly one HTML element in the main document
(not with `rootRef`). Unlike `rootRef` it may name a plain container (a `div` with no role of its own);
a target hidden from the accessibility tree or inside an editable field fails.

Anything else (a cross-site iframe, a canvas, a custom widget without a name) is reached by
position: take an inline viewport `page_screenshot`, then pass `x`/`y` in pixels of that image to
`page_click`, `page_hover` or `page_scroll`. One image pixel is one CSS pixel unless the viewport
is wider than 1280 or `nativeResolution=true` captures Retina backing pixels; the screenshot's text part says the scale. Full-page (`fullPage=true`)
and element (`ref` or `selector`) screenshots leave the tab's `x`/`y`
scale unchanged and aren't for coordinate input. A click by position reports what was
there (`target`) and the main document's trusted events; events inside a cross-site frame
can't be seen, so the result says to check with a screenshot.

Editable values and their accessibility children are left out of snapshots, and point
descriptions never include a field's value. Labels and other page text can still hold
personal data. Everything a page returns is marked untrusted.

For shorter responses, pass `links=false` or `maxChars` (2–20,000 UTF-16 units) to `page_read` without a field ref.
With `page_batch(compact=true)`, intermediate successes are omitted unless changes were explicitly requested. Failures and the last result are kept.
Clients offering `capabilities.experimental["cra.payload"]` at initialization receive a `features` list there for enabled tools (`page_read.links`, `page_read.maxChars`, `page_batch.compact`).
Paginated `page_read` results include `document` when available. Restart from zero if it changes between slices, even at the same URL.

`page_read` with `selector` (mutually exclusive with `ref`, 1–2,048 UTF-8 bytes) scopes reading
to one uniquely matched, renderable HTML container inside the main document's `<body>`, returning
its paginated `innerText` (keeping UTF-16 `offset`, `nextOffset`, truncation, and document-change
checks) and up to 50 visible HTML links inside it (including the root element when it is an
`<a href>`). Invalid selectors, zero or multiple matches, non-HTML/non-container targets, hidden
or non-rendered roots (such as `display: none`, `display: contents`, `visibility: hidden`,
`opacity: 0`, `content-visibility: hidden`, closed `<details>`, or unslotted shadow light DOM),
editable fields, elements inside editable fields, and containers holding editable fields (`input`,
`textarea`, `select`, or `contenteditable`) are refused rather than falling back to the whole
page. Hidden links inside a matched container are skipped so `innerText` never degrades to
`textContent`.

`page_read` with `ref` reads only text added to a main-document textarea or plain-text
contenteditable field since the agent first touched it in this tab's current document
(shared by connections). A plain contenteditable has no element children except `<br>`.

- **Touches:** click or type with `ref` or `selector`. Typing moves to the end before inserting.
- **Resets:** `page_press`, `page_drag`, `page_fill`, `page_select`, x/y or untargeted click
  or type clear all touches in the tab. Read before them; touching again starts from the
  field's current text. Hover, scroll and upload neither touch nor reset.
- **Refused:** every input (including text inputs), rich editors, untouched fields and fields
  the browser can autofill (any `autocomplete` token other than `off`, or Chromium's
  autofilled state).

The original text must remain unchanged, with one contiguous insertion; deleting or replacing
it, or inserting in two separate places, is refused rather than guessed. The result is `added`
(at most 4,000 Unicode scalars, with `truncated: true` when cut) and `contentTrust: "untrusted"`,
never the baseline. A new document clears touches; same-document URL changes keep them.
`offset` cannot be combined with `ref`. For a GitHub attachment: click the comment box,
`page_upload` the file, then `page_read` with the box's ref to get the inserted Markdown link
without the user's draft.

### Waiting for a page

`page_wait` waits up to 30,000 ms (default 10,000 ms) for a pending navigation to advance,
`document.readyState` to be `complete`, then any requested exact `url` or `urlPrefix` (mutually
exclusive; `url` checks `location.href === url`, `urlPrefix` checks `location.href.startsWith`),
`title` (a substring of `document.title`), body `text`, `notText` (body text that must be gone,
such as "Loading…") and CSS selector state, in that order. When using `cra` with a custom CLI
timeout, pass `--timeout` greater than `timeoutMs` (for example `--timeout 40` with
`timeoutMs=30000`). A timeout keeps the tool error and adds `structuredContent.wait.unmet`. It names
the first unmet condition on the final poll (`navigation`, `readyState`, `url`, `title`, `text`,
`notText` or `selector`).
`unavailable` means Cra lost the inspection context during navigation. Later conditions
may not have been checked. The field contains no URL, text or selector. A timeout cannot
tell you whether a submission succeeded. Check the page before sending another input.

`event` waits for something to happen instead of polling for it. It stands alone: the conditions
above don't go with it.

| `event` | Ends the wait | The reply holds |
| --- | --- | --- |
| `console` | a console message, exception or browser message; `level` as in `page_console` | `entry`, as `page_console` lists it |
| `response` | a response that has arrived in full, or a request that failed; not one the page cancelled. An event stream counts when it begins | `response`, as `page_network` lists it; its `id` opens headers and body there |
| `dialog` | an alert, confirm, prompt or "Leave site?" open now or opening | `dialog`; `page_dialog` answers it |
| `download` | a download that completed, failed or was cancelled | `download`: in a windowless tab what `download_status` says of the last `page_download`, in a sidebar tab only the `status`, never the file's name or place |
| `closed` | the tab has left the sidebar, or the windowless page is gone | nothing more |

`match` narrows `console`, `response` and `dialog` to a case-insensitive part of the text, the
redacted URL or the message.

A tab runs one action at a time, so act first and wait second: `console`, `response` and `download`
count from the start of the agent's last action on the tab (or from opening it), not from the start
of the wait, and each is reported once. Waiting again gives the next one, so a loop of waits misses
nothing the buffers still hold. The console may be turned on by the wait itself, since Chromium
replays what it kept. Responses can't be replayed: start capture before the action with
`captureNetwork=true` or `page_network`. If the wait had to start it, a timeout says that an earlier
response wasn't seen. While a dialog is open, waiting for anything else fails at once and names it.
A timeout has `event` as `structuredContent.wait.unmet`.

    cra page_click tabId=<id> ref=e12
    cra page_wait tabId=<id> event=response match=/api/orders

### Input

For a button behind a loading overlay, use `page_wait` with a CSS `selector` and
`state: "actionable"`. Exactly one element must match in the main document. It must be
visible, enabled and reachable at the point Cra would click in the current viewport.
The wait never scrolls, focuses or clicks. An offscreen button can match `visible` but
will not match `actionable` until it comes into view. The page can change after a match,
so input still checks its target. This state says nothing about editability.

Input goes through Chromium's own input path (DevTools `Input.dispatchMouseEvent`,
`Input.dispatchKeyEvent` and `Input.insertText`), so pages see trusted events. Cra never clicks
from JavaScript or dispatches synthetic DOM events; the one value it sets directly is a date,
time, month, week, colour or range input (below). An isolated world finds targets and counts the
trusted events that arrived, waiting up to half a second for them.

Input is instant by default: the pointer jumps to the target and keys go in without pauses.
`humanize=true` paces it like a person: a short eased path (60–240 ms), a 30–70 ms press, keys
held 8–25 ms with 6–30 ms gaps.

- **Clicks**: with a ref or selector the target must be visible, enabled and uncovered (Cra
  looks through shadow roots), and it must not move while the button is down. A target is
  scrolled into view and given two frames to settle first. If the target shifts slightly (2 px or
  more) during pointer movement before the button is pressed, Cra polls for up to 300 ms for two
  consecutive samples within 2 px and realigns once before clicking (stationary targets incur no
  extra delay; retries never happen after mouse press or during `page_drag`). A right-click reaches
  the page's `contextmenu` handler, but no native menu opens over your screen.
- **Typing** up to 100 pieces goes in key by key, so search boxes and autocompletes react as they
  would to you. Longer text, up to 20,000 characters, goes in as committed text per line, like a
  paste. `\n` is the Enter key: a new line in a textarea or editor, a submit in a one-line field.
  Text into an input, textarea or plain editable element is checked against the expected value;
  into a rich editor, the editor must show the typed text; into a cross-site frame, nothing can
  be checked. A field the page replaces when it is clicked (Wikipedia's search box) is followed
  when focus lands on one of the same kind that shares its id, name, placeholder, label or title;
  the result says `retargeted`. Anything else is an error and nothing is typed.
- **Date, time, month, week, colour and range inputs** can't be typed into, so `page_fill` checks
  the value's format (2026-11-09, 14:30 or 2:30 PM, 2026-11, 2026-W45, #3b82f6, a number), focuses
  the field natively, sets the value, reads it back and fires `input` and `change`, as
  Playwright's fill does. A value in another format, or one the input refuses, changes nothing.
- **Keys** with ⌘ on the Mac run Chromium's editing commands where the Mac has one (⌘A selects
  all, ⌘Z undoes, ⌥⌫ deletes a word), and are page shortcuts otherwise (⌘K).
- **Selects**: a `<select>` uses focus and its own type-ahead, never its popup: Cra types the
  shortest unique start of the option's label, and the result says how many options the page saw
  on the way. A custom dropdown is typed into (a typeahead) or clicked open (a button), then the
  matching option clicked: only an option of the popup the control owns (`aria-controls`,
  `aria-owns`, `aria-activedescendant`), else the one list inside its component or on screen.
  Several or no matches are refused with what's showing.
- **Dialogs**: while a JavaScript dialog is open the page waits for it, so every other tool on
  that tab returns at once with the dialog's text, and `tabs_list` shows it. The click or key
  that opened one returns `dialog_opened`. Answer it with `page_dialog`.
- **Prompts only the user answers**: a permission card (camera, notifications…), an "Open <app>?"
  question or a Chrome bubble (device chooser, Save password?) on a tab is reported read-only as
  `blocker` in `tabs_list` and in both the text reply and `structuredContent.blocker` of the input
  action that raised it (kept in `page_batch(compact=true)` too). It carries `kind` (`permission`,
  `external_app`, `bubble`), `state` (`waiting` while it is up; `blocked` when refused
  automatically; or a terminal `denied`, `ignored` or `cancelled` until the tab navigates to another
  page; allowing or opening clears it) and, when applicable, `origin`, `scheme` or `detail` (for
  permissions, fixed words like `camera,microphone`; for bubbles, `toolbar_bubble`). An agent can't
  answer these: wait, or tell the user. A windowless page never hands a link to another app to
  macOS: it reports `{"kind": "external_app", "state": "blocked", "scheme": "mailto:"}`, the scheme
  alone, never the address (#1659, #1660).

An error may follow input that partly happened; the result says so ("Input may be partial").
Read the page before trying again; never replay blindly. If the page navigates during input,
the result is `navigation_observed`. A stale ref whose element the page redrew (one element with
the same role and name) is named in the error.

For `page_click`, `page_hover`, `page_scroll`, `page_type`, `page_fill`, `page_press`,
`page_select`, `page_drag` and `page_upload`, look for `structuredContent.input` alongside
`content` and `isError`. Its `status` is `completed`, `navigation_observed` or `dialog_opened`
when Cra observed that result. On failure, `not_dispatched` means Cra never started sending
input, while `unknown` means some or all of it may have reached the page. `dispatchAttempted`
counts even the first pointer move. It can be false on success, as when the requested option
was already selected. Preparation can still scroll the page. No status guarantees a site
accepted an action or that repeating it is safe. A call that ran past its time limit
(`structuredContent.error.code` is `timed_out`) may carry no `input`, and a lost connection
gives no result at all: neither says whether input reached the page, so read it before
trying again.

On tool errors, `structuredContent.error` gives a stable `code` across all tools (`tool_disabled`,
`authorization`, `tab_unavailable`, `tab_busy`, `page_unavailable`, `reference_unavailable`,
`input_failed`, `invalid_argument`, `timed_out`, `failed`), keeping `content` text, `_meta`, and
sibling fields (`input`, `wait`, `blocker`, `notices`, `steps`) unchanged. On `tool_disabled`,
optional `setting` names the `mcp.json` switch (`allowsScripts` or `allowsHistory`) that turns the
tool on; optional `reason` names `handed_off` or `handoff_terminal` for handoff refusals, or
`reclaimed_idle`, `reclaimed_memory_pressure`, or `reclaimed_runaway` when a windowless tab was
reclaimed: after 30 minutes idle, after 5 minutes idle under macOS memory pressure when Settings'
"Free memory when the Mac runs short" is set to "Running low", or when its renderer process
exclusively crossed the 8 GB runaway limit (tabs with active tool calls, `page_batch`, handoffs, or
in-flight transfers are protected). Error
payloads never echo page text, selectors, URLs, or secrets. Clients offering
`capabilities.experimental["cra.disabledTools"]` at initialization receive a snapshot of the
disabled tools with optional `setting` keys (reflecting saved `mcp.json` when answered on demand;
live `tools/call` still enforces current Settings and returns `tool_disabled`); plain `initialize`
omits `capabilities.experimental`.
`input.code` keeps the same seven input-stage values as before: `tool_disabled` and `authorization`
cover access checks, `tab_unavailable` covers both closed and inaccessible tabs, `tab_busy` means
another action holds the tab, `page_unavailable` means the page could not run the tool,
`reference_unavailable` means Cra could not resolve a ref before starting input, and `input_failed`
covers failures inside the input operation itself (while `error.code` may refine an in-flight
input failure to `timed_out` or `tab_busy`). JSON-RPC errors, including invalid arguments, are
unchanged.

A failed target check can also give `input.reason`. A selector with `no_match` or
`ambiguous_selector` has a `matchCount`. For multiple matches, `candidates` lists the
first five in document order at most, each with just a common `tag` or `other`.
No text, attribute, value or selector is included in those hints. Narrow the selector
or use a ref from `page_snapshot`. Other reasons are `disabled` (including inert),
`not_visible`, `covered`, `no_hit_area`, `not_editable`, `read_only`, `focus_changed`,
`detached` and `moved`. Checks can fail after input starts. Always check `status` and
`dispatchAttempted` before deciding what to do next.

### What an action changed

`page_click`, `page_type`, `page_fill`, `page_press`, `page_select`, `page_drag` and `page_upload`
end with `changes`, so an agent rarely needs another snapshot: the URL and title when they
changed, the interactive elements added (with refs, ready to use), changed (with what they were)
and removed, and the writes the action sent (POST, PUT, PATCH, DELETE: method, URL with
credentials and token-like values shown as `…`, status). Cra compares the interactive snapshot
from before the action with one taken after the requests it started are answered and a new page
has loaded, at most 1.5 s. A long run of one role (a menu's 48 options) is one line. A new page
lists its controls, and the site's notes when it's another site. If the before or after snapshot
couldn't be read, the action still succeeds and `changes` reports `diffUnavailable: true` with an
`error` instead of claiming nothing changed; when either interactive snapshot was truncated,
`changes` sets `diffUnavailable: true` and `truncated: true` and omits additions or removals that
could have crossed the other snapshot's cutoff. When live child tabs whose `openerTabId` is this
tab did not exist before the action and are still present in the allowed sidebar at the end of the
`changes` window, `changes` includes `observedChildTabIds` (their tab IDs in sidebar order,
omitted when none appeared). Cra does not add extra waiting or read those child pages' content,
excludes older, restored, closed, private, disallowed-profile and windowless tabs, and never
claims the action caused the opening (a delayed script on the same parent tab can also open a tab
during the window). On a regular allowed tab, if the browser first
reports a new non-failed download for that tab during the `changes` window, `changes` includes
`observedDownload: true` (presence only: no download ID, filename, path, URL or size, and without
claiming that the action caused the download or that it completed; ownerless downloads Chromium
attributes to the active tab can also be reported for that tab). Only downloads known to be
cancelled or failed before the `changes` window ends are excluded, and omitting `observedDownload`
does not prove no download occurred. Pre-existing downloads, duplicate progress updates, unrelated
tabs, windowless `page_download` transfers and `changes=false` do not set it. `changes=false` skips
`changes`.

### Batches, network, notes and history

- `page_batch` runs up to 50 page tool calls on one tab in order, each checked and run as if
  alone; the first failure stops the rest, which are reported as not run. A step that names
  another tab is refused, not run on the batch's tab.
  `structuredContent.steps` indexes the original `content` in request order. Each entry gives
  the one-based `step`, `tool`, `status`, zero-based `contentStart` and `contentCount`. A
  screenshot and its description occupy two items. A skipped step points to its “not run”
  line. The entry includes the tool's own `structuredContent` when present.
  `succeeded` and `failed` describe the tool reply. `unknown` marks a failed call interrupted
  in flight or an input error that explicitly reports an uncertain outcome. Both error
  statuses stop the batch. `not_run` marks steps skipped after a failure or cancellation.
  A failure alone says nothing about side effects. Inspect the page before repeating an
  action. The index is absent if the whole request is refused before the batch starts or
  adding it would take the response over the 1 MB message limit.
- `page_network` starts capturing on its first list call — or before navigation when you pass
  `captureNetwork=true` to `tab_open` or `page_navigate` (Cra's own DevTools session; pages can't
  see it) — and returns the last 100 of up to 1,000 requests: monotonic `id`, method, redacted
  URL, type, status or failure, and `hasMore` when details exist (headers and bodies stay off
  the list). `tab_open` with `captureNetwork=true` arms capture before the initial request leaves
  (unavailable on sites that open in Safari's engine; `captureNetwork=false`/omitted keeps zero
  overhead). `page_navigate` with `captureNetwork=true` starts capture before navigating if it is
  not already running, while omitting it or passing `false` preserves the current capture state.
  When capture was already started via `tab_open` or `page_navigate`, the first `page_network`
  list omits the "Capture started" note. The list includes only requests matching all supplied
  filters: `writesOnly`, `failedOnly`, `resourceTypes` (case-insensitive CDP `ResourceType`) and
  `urlFilter` (case-insensitive substring match against the redacted request URL, up to 512 bytes,
  with no wildcards or regex — unlike `browser_headers`'s DNR filter). `urlFilter` runs across the
  whole 1,000-entry buffer before taking the last 100 matches, and matches the entry's current
  redacted URL rather than redirect hops or stripped secrets.
  `failedOnly` matches network failures and final HTTP 4xx/5xx responses. For example, `302 → 404`
  matches and `302 → 200` does not. Pending, canceled and redirect-only requests are excluded by
  this filter. Filtering preserves the log for later `id` lookups. With `clear=true`, the response
  still contains only matching requests, but Cra then clears the entire log, including requests
  that did not match. Pass `id` alone (not with `writesOnly`, `failedOnly`, `clear`,
  `resourceTypes` or `urlFilter`) for redacted headers (sensitive and non-allowlisted
  headers keep their lowercase name with value `…`; URL-bearing headers and credentials are
  scrubbed), redirect chain, timing (`durationMs`, `ttfbMs`), and redacted initiator; opt in with
  `body=true` for bounded (16 KB), credential-redacted UTF-8 text request/response bodies, only
  while Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages is on: redaction goes by field name and
  can't know every field that holds something private, so with it off `body=true` is refused.
  Binary, XML, streaming `text/event-stream`, in-progress, `204`/`304`/`HEAD`/`WebSocket`,
  `multipart/form-data` and over-1 MiB bodies are skipped, and passing `id` before capture starts
  is refused.
- `site_notes` keeps plain text per site (`host[:port]`) in `Notes/` in the data folder (0700
  folder, 0600 files, 8 KB a site) for the agent's next visit. `page_snapshot` shows them first.
  While only some profiles are open to agents, each profile keeps its own in `Notes/<profile>/`
  and the shared ones are hidden (they can't say which profile wrote them); a profile's own notes,
  once there, are the ones used under All profiles too. Without a `tabId`, notes are the profile's
  of the space the agent would work in. A clean windowless tab (`clean=true`) has none: it holds
  nothing of the user's, so `site_notes` on it is refused and its snapshots carry no notes (#1362).
  They count as page content: a page could have talked an agent into writing them. Cra never
  reads them itself.
- `history_search` reads Cra's history (web pages only, newest first), only while **Let agents
  read your history** is on.

### Windowless pages

`tab_open` with `windowless=true` makes a 1280×800 page outside the sidebar, in the profile of
the space named by `space`, else of the space in front (HttpOnly cookies included). It belongs to its connection, closes when that connection
does (at most eight at once for each connection, so one agent's pages never refuse another's, and 24 for all
connections together) and
is needed only for `page_download`. It has no extensions, no
native browser UI and no permission prompts: new media and permission requests, external app
links and popups are refused and file pickers cancelled (use `page_upload`). A JavaScript
dialog waits for `page_dialog`, as in any tab (see **Dialogs** above). A refused permission request settles at once (the page reads `default`) and
doesn't count against the site in your own tabs. `tab_show` refuses it.

#### Sizes and colour scheme

A windowless page can lay out at another size or colour scheme, as a responsive check in a test browser does:
`tab_open` takes `width` and `height` (CSS pixels, 100–4096), `deviceScaleFactor` (1–4),
`mobile=true` (the page's meta viewport counts and scrollbars overlay the page, as on a phone), and
`colorScheme` (`"light"`, `"dark"`, or `"no-preference"` to follow the browser's appearance).
`page_viewport` changes them later:

- Omitted arguments keep their current values (`colorScheme`-only calls on an unsized page never
  send device metrics or force 1280×800@1x, keeping the display's native device pixel ratio;
  size-only calls keep the active `colorScheme`).
- `colorScheme="no-preference"` clears `colorScheme` alone back to the browser's appearance while
  keeping the active viewport size, `deviceScaleFactor` and `mobile` setting.
- `reset=true` must be given alone (without `width`, `height`, `deviceScaleFactor`, `mobile` or
  `colorScheme`) and resets both the viewport back to 1280×800 (and native pixel ratio) and
  `colorScheme` back to the browser's appearance.

Cra emulates them through DevTools (`Emulation.setDeviceMetricsOverride`, with the screen the same
size, and `Emulation.setEmulatedMedia` with `prefers-color-scheme`), so they hold across
navigations and the page's `innerWidth`, media queries and `screen.width` all agree. An emulated
page starts blank and loads its address once emulation is applied, so a layout or theme a page
picks at load sees the requested size and colour scheme. `page_viewport` answers with the viewport
and layout viewport the page now has (`layoutWidth`, `layoutHeight`, `emulated`), plus
`colorScheme` when `"light"` or `"dark"` is active, read through DevTools. Viewport screenshots
are at the new size and colour scheme (scaled to at most 1280 px, the text part says how), and a
full-page capture that fails puts the page back at its size, not 1280×800. Sidebar tabs keep their
window's size and the browser's appearance: `tab_open` without `windowless=true` and
`page_viewport` refuse them (`MCPViewport`).

#### Empty profile

`clean=true` (with `windowless=true`, and without `space`) opens the page in a Chromium profile
made for the connection: none of your cookies, storage, history, saved passwords or extensions, as
a site's first-time visitor sees it. The connection's clean pages share that profile, so a sign-in
in one carries to the next, and no other connection or tab ever uses it. It counts as open to
agents whichever profiles **Profiles agents can access** keeps, since it holds nothing of yours.
The profile is off the record and goes when the connection ends. It is made on one empty profile of
Cra's own, never on yours: an off-the-record profile reads the saved passwords, site settings and
incognito extensions of the profile it is made on. Chromium keeps that empty profile's folder
(`Agent Clean 00000000-…` in the data folder's `Chromium` folder) open until it quits, so it is
removed at the next launch, before Chromium starts (`MCPCleanProfile`, `ProfileCleanup`).

### Human handoff

A `windowless=true` tab opened with `handoffCapable=true` (and without `clean=true`) can be handed to the user and returned to the same background document without reloading (`tab_handoff`):

- `tab_handoff` requires a persistent MCP connection and refuses short-lived `_meta.craSession` CLI sessions.
- `start` adopts the live background browser into a prepared Little Window without auto-popping or stealing focus (`shownToUser: false`, `needsUserOpen: true`), pins a card in the sidebar bottom tray (**Open Handoff Window** / **Take Over (`⌘.`)**), clears active mocks, pauses and wipes network and console buffers, and blocks all page tools until the page returns to `.background`.
- `wait` parks until the handoff leaves `waiting_user` or `timeoutMs` elapses (1,000–120,000 ms, default 30,000 ms; at most one active `wait` per tab). Timeouts return `{"state": "waiting_user", "timedOut": true}` without disconnecting; calling `wait` after the tab already returned, cancelled, promoted, or revoked replies immediately with `timedOut: false`. Pass optional `handoffId` to reject stale waiters, and send `notifications/cancelled` to abort a wait while keeping the connection open.
- Opening the window shows a non-dismissible risk banner displaying the canonical live `origin` first (updated on every navigation), the sanitized agent name, the password-isolation warning, and the sanitized quoted `reason` (stripped of control and bidi directional characters). The return button reflects whether an agent is actively waiting (**Return to Agent** while a `wait` is parked, subdued **Return (Not Waiting)** when connected without an active waiter, hidden when disconnected). Actions: return (`returned_by_user`, consumed once by the original connection via `resume`), `⌘O` (**Open in Personal**, promoting the live tab to Today where it survives disconnect: from then on it is an ordinary tab, not muted, its downloads, permission prompts and app links the user's, as any tab's), and terminal close (`×`/`Esc`/`⌘W`, destroying the page without archiving to Library).
- `cancel`, `⌘.`, profile revocation, and caller disconnect immediately cancel active waiters and tear down unpromoted handoff windows and pages.

### Files

`page_upload` takes 1–8 absolute paths of regular files (not symlinks), copies them into private
staging and selects them with `DOM.setFileInputFiles`; it doesn't submit the form. The target is
the file input, or what a site shows instead of it: a label for it, an element holding exactly one
(a drop zone, a component's host), or a button in the same shadow-root component (reddit.com's
uploaders keep a hidden input in an open shadow root, where no ref or selector reaches it). Refs in
same-site iframes work too, and so does x/y from `page_screenshot`, which takes the element there
(a label's text has no ref). Plain-DOM neighbours don't count, and two inputs it can't tell apart are
refused (`MCPUploadTarget` decides). A button with no input around it, like github.com's "Paste,
drop, or click to add files", makes its input only when clicked: `page_upload` clicks it with file
choosers intercepted (`Page.setInterceptFileChooserDialog`) and gives the chooser it opens the files,
or refuses if none opens within two seconds. This chooser path is main-document only; for a ref in
a same-site iframe, pass the file input of its uploader. Only a button is clicked: a link, text,
a field, or a form's submit/reset button is refused without a click. The chooser path is confirmed by
the trusted change event just like an input. The limits are 2 GiB a file and 8 GiB a tab (`MCPUploadLimits`). A copy
is a clone, which takes no time and no room, when the file is on the same APFS disk as Cra's data. From another disk it
is written out, unless that would leave less than 1 GiB free (`MCPUploadCopy`), and stops when the request is cancelled or after
110 seconds. Copies stay until
their tab closes, its page is replaced, or MCP stops, so the page can still read its File objects;
after a crash they go the next time MCP starts.
The selection is confirmed by the trusted change event and the files the input held at that moment,
so a page that clears its input after reading it (GitHub's comment box) still reports success.

By default every `page_screenshot` (viewport, `fullPage`, or element) comes back inline scaled to at most
1280 px on its longest side; an area over 16,384 CSS px on a side or 16,777,216 CSS px in all is
refused. Pass `nativeResolution=true` to opt into full native backing pixels (defaulting `format` to
`png`, still inline under the 750 KB base64 payload limit and capped at 16,384 px on a side /
16,777,216 px total). Screenshots are never written to disk.

`page_download` fetches an HTTP(S) URL through a windowless page's session and returns a
`downloadId` to poll with `download_status`. One at a time per page, at most 64 MiB, 60 seconds
and eight a page. The site's file name never chooses the path: files go into new 0700 folders
under `mcp-transfers` as 0600 files. Cancelling or disconnecting removes partial files; finished
ones stay for you or the agent. A download still running after 60 seconds closes its page;
`download_status` then says `timed_out` and how to recover. A download that `failed` has an
`error` saying why, such as a file over the limit. If a windowless tab with a completed
download is later closed because it sat idle, under memory pressure, or for exceeding the runaway
memory limit, `download_status` returns `tab_unavailable` with the corresponding `reclaimed_*`
reason, while the downloaded file remains on disk.

### Console

`page_console` starts capturing on its first list call for a tab (it includes what Chromium kept
from before) and returns up to the last 100 of 300 kept entries: `console.*` calls, uncaught
exceptions and browser messages such as failed requests. Each entry carries a monotonic `id` and
one-level previews for object arguments, plus `hasMore: true` when full text, nested properties or
more stack frames are available. `level` narrows to warnings or errors; optional `sinceId`
(non-negative integer) returns only retained entries with `id > sinceId`, combines with `level`,
and leaves older entries in the buffer so they can still be expanded by `id`. Callers pass the
highest `id` they have already seen; `sinceId` scopes only to this tab's current 300-entry capture
buffer (not a lossless subscription: entries evicted before the next call are counted in `dropped`,
and a new capture starts ids at 1). `clear=true` empties the buffer after reading and cannot be
combined with `sinceId`.

Pass `id` (without `level`, `clear` or `sinceId`) to inspect one entry in full: text up to 20 KB, up to 25
stack frames (including uncaught exceptions, with raw URLs and 1-based line and column numbers; no
source maps are fetched or resolved), and up to 3 levels of object properties while the tab stays
on the same document. Properties are read through DevTools without running JavaScript in the page,
so this works with `page_evaluate` off and never invokes getters or `Proxy` traps; after
navigation, context destruction or live-handle eviction it falls back to the recorded preview.
Capture turns on DevTools' Runtime domain, which some pages look for, so it stays off until the
first list call (passing `id` before then is refused).

### Styles

`page_styles` inspects one element's computed styles and matched CSS cascade rules (highest
priority first), using DevTools' DOM and CSS domains without running JavaScript in the page, so it
works with `page_evaluate` off and can inspect cross-origin stylesheets that page scripts cannot
read. Give exactly one of `ref` (including open shadow roots and same-site iframes) or `selector`
(must match one element in the main document).

Optional `properties` filters to up to 50 CSS property names (including `--*` custom properties);
omitted, `computed` returns key layout, box-model, typography, colour and stacking properties plus
those declared in matched rules. Each rule includes its redacted stylesheet URL, 1-based line
number, `@layer`/`@media`/`@supports`/`@container` context, `resolved` values for `var(...)`
expressions, and `"overridden": true` on declarations beaten by higher-priority or `!important`
rules. `includeInherited`, `includeUserAgent` and `box` default to `false`; `offset` and `limit` (default
30, max 100) paginate matched rules. With `box=true`, the reply also includes `"box"` with the
element's viewport-relative border-box `x`, `y`, `width`, `height` and its `padding`, `border`,
and `margin` edge widths (`top`, `right`, `bottom`, `left` in CSS pixels; `margin` is omitted with
a `"note"` on collapsed or zero-size elements whose rotated, mirrored, or inverted quads cannot
unambiguously establish margin directions), unaffected by `properties` filtering and computed with zero JavaScript execution;
elements without a rendered
box (such as `display: none` or `display: contents`) keep their styles and return
`"boxUnavailable": true` with a `"note"` instead of `"box"`. Both domains are disabled as soon as
the call finishes, and responses stay inline under the 200 KB UTF-8 limit with
`contentTrust: "untrusted"`.

### Request mocking

`page_mock` intercepts matching HTTP(S) requests on a loopback tab (`localhost`, `127.0.0.1`, or
`[::1]`) through DevTools' `Fetch` domain without hitting the network, only while **Settings ▸
AI ▸ Agents ▸ Let agents run JavaScript in pages** is on (off by default; hidden from `tools/list` and
refused while off). Non-loopback pages, cross-origin URLs, `file://` URLs, cross-origin `Location`
redirects, and WebKit tabs are refused, and responses are inline only (no local disk reads).

- **`set`**: installs or replaces a rule keyed by `(url, method)`. `url` must be a `/path` on the
  tab's origin or a full same-origin loopback URL (`*` wildcards allowed in path or query, never in
  scheme, host, or port). Optional `method` restricts to `GET`, `POST`, `PUT`, `PATCH`, `DELETE`,
  `HEAD`, or `OPTIONS`. Fulfil with `status` (`200`–`599`, default `200`), inline UTF-8 `body` (at
  most 64 KiB; forbidden on `204`/`304`), `contentType` (at most 256 B; defaults to
  `application/json; charset=utf-8` when `body` is non-empty), and up to 16 `headers` (no
  hop-by-hop headers, `Content-Length`, or `Host`; `Location` must be `/path` or same-origin), or fail with `error` (`Failed`,
  `Aborted`, `TimedOut`, `ConnectionRefused`, or `InternetDisconnected`, mutually exclusive with
  response fields). Matching picks exact URLs over wildcards, specific `method` over any method,
  more literal characters over fewer, then newest.
- **`list`** and **`clear`**: `list` returns active rules (with long header values truncated) and
  byte totals without dumping full bodies; `clear` removes matching `(url, optional method)` rules,
  or all rules when `url` is omitted.

Rules are bounded to 32 rules and 256 KiB of response bodies per tab, persist across same-origin
navigations and reloads, and clear automatically on cross-origin navigation, tab close or sleep,
**Take Over**, turning **Allow local agents to control Cra** or **Let agents run JavaScript in
pages** off, forgetting or denying the agent, or when the client's MCP session disconnects.

### Browser HTTP header overrides

`browser_headers` injects, overrides, or removes HTTP request and response headers (such as canary/staging routing tags like `x-canary-env`) on the calling agent session's attached tabs via Chromium's `declarativeNetRequest` session rules (`updateSessionRules` with `condition.tabIds`), only while **Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages** is on:

- **Per-tab isolation & session lifecycle**: every compiled DNR rule is scoped via `condition.tabIds` to the tabs opened or attached by the calling session — user tabs the agent has not attached to, private windows, and profiles closed to agents are never touched. Rules stay strictly in memory (never written to disk or dynamic DNR storage, no Settings UI) and clear automatically when the session ends or disconnects, on **Take Over**, when **Allow local agents to control Cra** or **Let agents run JavaScript in pages** is turned off, when the user clicks **Abort** on the browser banner, or when Cra quits. `action="set"` and `action="clear"` wait asynchronously for Chromium's `declarativeNetRequest` session-rule confirmation and roll back automatically if Chromium rejects a rule. Non-paused `action="set"` and `action="list"` responses include `scopedTabCount` (the count of eligible attached Chromium tabs for the session); when `action="set"` succeeds with `scopedTabCount: 0`, it keeps `applied: true` and returns a `warning` noting that rules will apply automatically once a tab opens, attaches, or navigates.
- **Wildcards and security guardrails**: `domains` is required on `action="set"` and accepts explicit hosts (`staging.example.com`, `localhost`), subdomain wildcards (`*.example.com`), top-level domains (`*.com`), or explicit global wildcard (`["*"]`), plus an optional `urlFilter`. Transport framing headers (`Host`, `Content-Length`, `Transfer-Encoding`, `Connection`, `Keep-Alive`, `Upgrade`, `TE`), auth/session credential headers (`Cookie`, `Authorization`, `Proxy-Authorization`, `Set-Cookie`), request security headers (`Origin`, `Referer`, `Sec-*`), and response security/redirect headers (`Content-Security-Policy`, `Content-Security-Policy-Report-Only`, `Access-Control-Allow-*`, `Access-Control-Expose-Headers`, `X-Frame-Options`, `X-Content-Type-Options`, `Permissions-Policy`, `Strict-Transport-Security`, `Cross-Origin-Opener-Policy`, `Cross-Origin-Embedder-Policy`, `Cross-Origin-Resource-Policy`, `Clear-Site-Data`, `Location`, `Refresh`) are blocked.
- **User visibility and control**: while rules are active or paused, Cra displays a top banner scoped to each affected split pane or Little Window (leaving unrelated windows, sibling panes, Peeks, popups, and handoff windows untouched), showing the agent, active headers, **Abort** (immediately clears all overrides and notifies the agent on its next tool call), **Pause** / **Resume** (immediately strips Chromium DNR rules while keeping stored rules intact, switches the banner and collapsed 4 pt strip to neutral grey, persists across reloads and navigations, and proactively notifies the agent on its next tool call via `pausedByUser` / `resumedByUser`), and **Dismiss** (collapses into a zero-occlusion 4 pt top hairline strip above the page that re-expands on click).
- **Conflict detection & side-scoped inspection**: on each session's attached tabs, Cra monitors wire-level `Network.requestWillBeSentExtraInfo` (requests) and post-DNR `Network.responseReceived` (responses) headers; if an override is blocked or overwritten (for example by an installed extension or proxy), the mismatch is surfaced on the banner and reported only to the session whose tab saw it. In `page_network`, unredaction is strictly scoped to the side (request vs response) and non-credential header name that session set.

### Scripted orchestration (`browser_repl`)

`browser_repl` runs an async JavaScript body (`code`, 1–65,536 UTF-8 bytes) inside an isolated, sandboxed `CraPluginHost --mcp-repl` JavaScriptCore helper process so an agent can chain multiple Cra tool calls, loops, retries, filtering and cross-tab logic in a single MCP round trip:

- **Gate & composite permissions**: requires **Settings ▸ AI ▸ Agents ▸ Let agents automate multiple browser actions** (`allowsRepl` in `mcp.json`, off by default; hidden from `tools/list` and refused while off). For automated tests, `-mcpAllowsRepl YES` enables it for that run without persisting `allowsRepl: true` to `mcp.json`, and turning the switch off in Settings revokes it immediately. Every inner tool call still enforces Cra's live Settings gates (`allowsScripts` for `page_evaluate`, `page_mock`, `browser_headers`, and `page_network` with `body=true`; `allowsHistory` for `history_search`), **Profiles agents can access**, per-tab leases, and active dialog or handoff locks — turning REPL on never bypasses those switches. Your agent program sees one tool, though: if it asks you per tool, or you blocked single Cra tools there, allowing `browser_repl` allows all the tools below.
- **Curated allowlist & exclusions**: exposes 38 browser tools on a frozen `cra` object (`cra.<tool>(args)` and `cra.callRaw(tool, args)`) — including tabs, sidebar folders, page reads/input/network/styles, exports (`page_screenshot`, `page_pdf`, `page_download`/`download_*`), and gated tools when enabled — plus `cra.sleep(ms)` and `cra.help([tool])` (`cra.help()` returns a compact catalog; `cra.help("tool_name")` returns that tool's metadata object including its full `inputSchema`). Excludes recursive `browser_repl`, `page_batch`, `tab_handoff`, and `page_upload` (preventing silent local-file upload past per-tool client prompts). Any unknown or newly added tool is denied by default.
- **Sandboxed helper & resource bounds**: `CraPluginHost --mcp-repl` enters macOS `sandbox_init("(version 1)(deny default)")`, removes `WebAssembly`, and watches its parent PID via `kqueue`. The Seatbelt sandbox isolates the helper process itself; permitted subcalls still execute inside Cra with your signed-in session (up to 200 combined tool and `cra.sleep` calls per invocation). Each run is bounded to `args` <= 64 KiB (plain JSON object, depth <= 32), `timeoutMs` 1,000–120,000 ms (default 30,000 ms), 4 concurrent subcalls per run (16 global), 1 active run per session, 4 global helpers, and a 128 MiB sampled memory footprint. A single tool result over 1 MiB, or several waiting at once beyond 2 MiB, fails that call with `result_too_large` (the call itself ran); a script that receives more than 8 MiB in all ends with `ipc_limit_exceeded`. Inline `page_screenshot` subcalls keep raw base64 off the helper IPC channel (see **Returning screenshots** below), while `saveToFile: true` writes large captures directly to `mcp-exports`.
- **Returning screenshots**: calling `cra.page_screenshot({ tabId, ... })` without `saveToFile: true` stores the encoded image in Cra's run-scoped in-memory image store (up to 8 images and 4 MiB of base64 data per run, never written to disk or stored in `state`) and returns a lightweight handle `{ imageId, mimeType, base64Bytes, ... }` preserving screenshot metadata (`width`, `height`, `scale`, `format`, without raw base64 `data`). Simply return handles anywhere in the script's return value (for example `return await cra.page_screenshot({ tabId })` or `return { summary, shots: [a, b] }`) to attach them as native MCP `image` content blocks alongside the JSON text reply; unreferenced screenshots taken during the run are not attached. Cra traverses the returned value deterministically (arrays in index order, object properties in sorted key order), deduplicates repeated handles preserving first-seen order, attaches up to 4 unique images, and greedily fits each image within the 1 MiB MCP response envelope — keeping `isError: false` and committing `state` even when later images do not fit. Handles carry unique per-run IDs and expire when the run finishes (never reusable via `state` across runs). Any omitted handles are listed in the JSON text part under `omittedImages` (`[{ imageId, reason, message }]`, capped at 16 entries with optional `omittedImagesTotal`) with `reason` `"limit_exceeded"` (beyond 4 images), `"envelope_limit"` (would exceed the 1 MiB MCP response limit), or `"unknown_handle"` (stale handle from an earlier run or fabricated handle). Pass `saveToFile: true` inside `browser_repl` to write full-size screenshots to `mcp-exports` without creating a handle or attaching an inline `image` block.
- **In-memory `state` & CLI session sharing**: `state` is a mutable plain-JSON object (<= 256 KiB, depth <= 32) persisted in memory per MCP session (never written to disk; up to 32 live sessions). Pass `reset=true` to clear `state` before running; failed, timed-out, cancelled, or permission-revoked runs do not commit updated `state`. `cra` CLI invocations share `state` across commands in the same named kept session (`--session NAME`, `--keep S`) until the session closes, expires, or is stopped.
- **Safety notices**: every executed script reply (including errors and oversized-output fallbacks; pre-execution admission rejections return standard MCP errors) includes `structuredContent.repl` with a bounded safety summary (`sideEffects`: `none`, `dispatched`, or `unknown`; `unknownOutcomes`, `blockers`, `headerWarnings`, and `headerOverridesAborted`) and appends a plain-text safety notice whenever warnings or uncertain outcomes occurred. When a run opens or closes tabs via `tab_open`/`tab_close`, `structuredContent.repl` also includes bounded `unclosedTabs` (tabs opened by that run that remain open and owned by the session at run end, capped at 8 with `unclosedTabsTotal`/`unclosedTabsTruncated`; omitted when empty) and `closedTabs` (tabs closed via `tab_close` during that run, capped at 8 with `closedTabsTotal`/`closedTabsTruncated`; omitted when empty). On failure, timeout, cancellation, or overflow, any remaining `unclosedTabs` are also appended as a concise plain-text line (`Unclosed tab(s) opened by this run: …`) so callers can clean up tabs that were not closed before the script ended; successful runs do not emit a warning notice for intentionally kept tabs. Parameter-level mutations (`page_network`/`page_console` with `clear: true`, `page_screenshot` with `saveToFile: true`) are tracked as mutating side effects. If the user clicks **Abort** on the `browser_headers` banner mid-script, subsequent `browser_headers` `set` calls inside that invocation are refused.
- **Opt-in compact discovery (`cra.replOnly` and `--repl-only`)**: clients may pass `capabilities.experimental["cra.replOnly"] = {}` in `initialize` (matching `cra.payload` and `cra.disabledTools`), or launch the stdio bridge with `--repl-only` (`Cra --mcp --repl-only <socket>` or `Cra --mcp <socket> --repl-only`), which injects `cra.replOnly: {}` into the client's `initialize` request for MCP hosts that do not expose custom experimental capabilities. While **Settings ▸ AI ▸ Agents ▸ Let agents automate multiple browser actions** (`allowsRepl`) is on at initialization, Cra echoes `cra.replOnly: {}`, returns REPL-focused `initialize.instructions`, and `tools/list` returns only `browser_repl`. When `allowsRepl` is off (the default) — or toggled off later — Cra safely falls back to the normal enabled `tools/list` and default instructions (and on-demand cold start strips `cra.replOnly` before replaying `initialize` to Cra so the mode never switches silently mid-session). Settings ▸ AI ▸ Agents recognizes `--repl-only` entries as **Added** and preserves the flag when updating Cra's path or socket. Compact discovery affects `tools/list` and `initialize.instructions` only — direct `tools/call` for other enabled tools (including `tab_handoff` and `page_upload`, which are excluded from inside `browser_repl`) still works:

  **Claude Code**:

  ```sh
  claude mcp add cra -- "/Applications/Cra.app/Contents/MacOS/Cra" --mcp --repl-only "$HOME/Library/Application Support/Cra/mcp.sock"
  ```

  **Codex** (`~/.codex/config.toml`):

  ```toml
  [mcp_servers.cra]
  command = "/Applications/Cra.app/Contents/MacOS/Cra"
  args = ["--mcp", "--repl-only", "/Users/<you>/Library/Application Support/Cra/mcp.sock"]
  ```

  **Cursor** (`~/.cursor/mcp.json`):

  ```json
  {
    "mcpServers": {
      "cra": {
        "command": "/Applications/Cra.app/Contents/MacOS/Cra",
        "args": ["--mcp", "--repl-only", "/Users/<you>/Library/Application Support/Cra/mcp.sock"]
      }
    }
  }
  ```
- **Timeout & retry boundaries**: `browser_repl` has a per-request timeout of `timeoutMs` + 10 s (11–130 s, default 40 s for a 30,000 ms script). `notifications/cancelled`, disconnect, **Take Over**, or narrowing permissions terminates the helper and cancels in-flight subcalls. So does turning off **Approve local agents without asking**. Once the client has closed its side of the connection, as when its program crashed, input tools and `page_wait` in a running script are refused, as they are outside one. Because earlier subcalls may have mutated pages before a timeout or failure, inspect `structuredContent.repl` and page state before retrying.

```sh
printf '%s' '{"code": "return await cra.tabs_list();"}' | cra browser_repl -
cra browser_repl code='return await cra.page_screenshot({tabId: "<id>"});'
```

## From a shell (`cra`)

For an agent that runs commands but may not add MCP servers (some companies allow CLIs only), the same tools
work from a shell. Each command is one MCP session on the same socket, so everything above applies: the
**Allow local agents to control Cra** switch, the approval prompt, profiles, tools turned off in Settings.
Cra doesn't have to be open either: like the bridge, `cra` opens it hidden and it quits again when agents are done
(a kept session counts as an agent until its time is over: 30 seconds, or what `--keep` asked for).

    cra ./report.html                          # open a local file directly in Cra (no MCP needed)
    cra https://example.com                    # open a URL directly in Cra (also `cra open <target...>`)
    cra tools                                  # every tool this Cra offers
    cra tools --schema                         # live enabled tools with full JSON schemas and annotations
    cra --json tools --schema                  # same, wrapped in {"ok": true, "result": [...]}
    cra help page_read                         # one tool's arguments
    cra schema page_read                       # its full JSON schema: each argument's description, choices, limits
    cra doctor --mcp                           # passive local MCP preflight (never opens Cra)
    cra --json doctor --mcp                    # preflight as one JSON object
    cra tab_open url=https://example.com       # prints {"tabId": …}
    cra page_read tabId=<id>
    cra tabs_search '{"query": "mail", "limit": 5}'
    cra --json page_read tabId=<id>            # one JSON object
    cra --compact tabs_search query=mail       # token-efficient plain text (or CRA_COMPACT=1)
    echo '{"tabId": "<id>", "ref": "e7", "text": "…"}' | cra page_fill -   # arguments as JSON on stdin
    cra --timeout 30 page_wait tabId=<id> text=Done
    cra skill                                  # how an agent uses cra, as a skill
    cra --version

**Installing it.** Settings ▸ AI ▸ Agents ▸ Command line ▸ Install (or `Cra --cli install`, `Cra` being
`/Applications/Cra.app/Contents/MacOS/Cra`) writes `~/.local/bin/cra`, a two-line script that runs this Cra with
`--cli`, and the skill (`cra skill`) into the skills folder of each agent on the Mac: `~/.claude/skills/cra`,
`~/.cursor/skills/cra`, and `~/.agents/skills/cra` for Codex and other agents of the open skills format. An alias
wouldn't do: agents' shells don't load aliases. Files that aren't Cra's (no marker line) are left alone, and a link is
replaced, never written through. Installing from Settings turns **Allow local agents to control Cra** on, as an agent's
tile does. Running `Cra --cli install` (or `cra install`) from a shell does not turn that switch on silently; if it is
off, the command reminds you to enable **Settings ▸ AI ▸ Agents ▸ Allow local agents to control Cra**. The
development build installs `cra-dev`. Ardia offers its `ardia` command and skill the same way.

At launch Cra keeps what it installed current, adding nothing: when the Cra the script runs is gone (moved, renamed,
deleted), the script is pointed at this one, and while the script runs this Cra, skills Cra wrote become this version's.
A second copy (a worktree build, an older Cra) never takes a working `cra` over, and a test copy touches nothing unless
`CRA_AGENT_CONFIG_HOME` gives it a home of its own (MCPCommandLineInstall.repoints, refreshesAtLaunch).

**Arguments and answers.** Arguments are `name=value`, read by the tool's types (numbers, `true`/`false`, arrays as
JSON or a comma-separated list), or one JSON object. A mistyped tool or argument names the closest one. The answer is
printed on stdout. `page_screenshot` — and `browser_repl` runs that return screenshot handles — write each returned image to a private file in the temporary folder and print its path.
`--json` prints one object instead, `{"ok": true, "result", "images"}` (with `images` listing the extracted image file paths when present) or `{"ok": false, "code", "error"}`. `cra tools` and `cra --json tools` stay compact by default (name and description only); add `--schema` to print the running Cra's full enabled tool objects (`inputSchema`, `annotations`, and any other live fields), whereas `cra schema <tool>` prints one tool's compiled-in schema offline. An
argument given twice is a mistake, not the last one winning. `-` reads the arguments as one JSON object on stdin, for
long text and JSON a shell would mangle; arguments over 1 MiB are refused before anything is sent (Cra reads at most
1 MiB a message; on a live MCP connection, an oversized message is skipped up to its newline and answered with a
`-32600` error while the connection stays open).

Page text reaches a terminal: titles, dialog messages and page text are printed with their control characters (C0
except newline and tab, DEL, C1) as `\u00NN`, so a page can't move the cursor, clear the screen or retitle the window
of the agent's terminal. `--json` escapes the same ones.

**Compact output.** `--compact` (or `CRA_COMPACT` set to `1`, `true` or `yes`) formats successful plain-text output for
`tabs_list`, `tabs_search`, `page_read` and `page_snapshot` more compactly (other tools and failed calls pass through
unchanged): `tabs_list` and `tabs_search` group rows by space (`Windowless` for windowless pages) and append a truncation
footer when `tabs_search` is truncated; `page_read` trims body text at 8,000 UTF-16 code units on character boundaries
unless `maxChars` is passed and omits links unless `links=true` is passed; `page_snapshot` caps formatted output at
9,000 UTF-8 bytes unless `maxElements` is passed. `--json` always overrides `--compact` so machine-readable JSON stays
intact. Direct file or URL opening rejects an explicit `--compact` flag while ignoring ambient `CRA_COMPACT`.

**Waiting.** The first command of a new agent waits while Cra asks the user (up to 90 s, saying so on stderr once) and
runs when they allow it; `--no-wait` exits 1 at once with Cra's words instead. A call waits up to `--timeout S`
(default 630 s, more than page_batch's 600) for its answer; past that, or when Cra closes the connection after the call
went out, the command exits 1 saying the tool may or may not have run.

| Exit | Meaning |
|---|---|
| 0 | Done |
| 1 | The tool failed or Cra refused the call, its reason on stderr (also while Cra waits for the user's Allow, and when Cra closed the connection after the call went out) |
| 2 | A mistake in the command, found without reaching Cra |
| 3 | Cra isn't reachable: Allow local agents to control Cra is off, or Cra couldn't be opened |

**Preflight (`cra doctor --mcp`).** Runs a read-only local check without connecting to the socket, taking locks, opening Cra, requesting approval, running tools, creating directories, or removing files. Using the real socket path limit, `lstat` checks on the data folder and `mcp.sock`, the saved **Allow local agents to control Cra** switch, and running Cra instances on the target data folder, it distinguishes `preflight_passed` (exit 0) from `disabled`, `not_running`, `no_socket`, `path_too_long`, `permission_denied`, `invalid_endpoint`, and `invalid_path` (exit 3), and rejects invalid arguments with exit 2. Output omits user paths and sensitive configuration. Because it is passive (connecting would occupy a client slot and affect auto-quit), `preflight_passed` does not confirm live reachability, peer identity, authorization, available tools, or free client slots; run `cra tools` to check live access. `cra --json doctor --mcp` uses the same JSON envelope (`{"ok": true, "result": …}` or `{"ok": false, "code": …, "error": …}`).

**Sessions.** A connection's session owns its windowless pages, the split panes it opened and any `browser_headers`
overrides it set, and while any session lasts, pages keep their console and network logs. `cra` names a session in its
`initialize` (`_meta.craSession`), and Cra keeps a named session for 30 seconds after each command (MCPSessionKeeper),
so the next command finds its windowless page, closes its pane, keeps its header overrides and reads the logs.
`tab_handoff` requires a persistent MCP connection and refuses short-lived CLI (`_meta.craSession`) sessions, even with
`--keep`. The session belongs to the program above the shell (its pid and start time, read from the socket, not from
the client) plus the name: `--session NAME`, or `CRA_SESSION`, keeps independent work apart, and another program can't
join an agent's session by naming it. **Take Over** (or `⌘.`) on the pill ends a kept session at once. Ardia's
`ardia browse` keeps a daemon per session for the same reason.

`--keep S` (or `CRA_SESSION_KEEP`) keeps the session S seconds instead of 30, up to 1800; `0` ends it with the
command. The session keeps that time for its later commands until one asks for another. One program keeps at most 16
sessions: past that its own least recently used one ends (never one with a download running, and never another
program's), and when Cra already keeps 32 the closing one ends instead.

    cra sessions                 # this program's sessions: open or kept, seconds left, its pages and panes
    cra keepalive research 600   # keep "research" at least 600 more seconds (never shortens; no name: the default one)
    cra close research           # end a kept session now: its windowless pages close (not while a command or a download runs)

These are JSON-RPC methods of their own (`_cra/sessions`, `_cra/keepalive`, `_cra/close`), not tools, so they never
show in `tools/list`, and they only ever see the calling program's sessions.

**Who runs it.** The prompt asks for **Cra CLI**, and the approval is for the program above the shell that ran the
command (Claude Code, Codex…): the system's shells in between (`/bin`, `/usr/bin`) are skipped, for `Cra --mcp` too, so
allowing one agent's commands doesn't allow every program that starts a shell. `/usr/bin/login` is skipped as well,
so `cra` typed in Terminal (or iTerm, Ghostty) asks for that terminal app. Allowing it allows what runs in that
terminal app's shells: a person typing and a script they start can't be told apart. The pill and toasts name the nearest
known agent above the command (Claude Code, Codex, Cursor Agent, Gemini CLI and others, by program name, argv[0], or
the script an interpreter runs), and say Cra CLI when there is none. That name is display only: any program can call
itself claude, so approvals stay with the program's signature. A `cra` or `Cra --mcp` process whose parent has exited
(`nohup cra … &` from a shell that then exits), or one started directly by `launchd`, has its calls refused with no
prompt and nothing saved, even with **Approve local agents without asking** on: allowing `/sbin/launchd` would cover
every `launchd` job on the Mac.

## Access and limits

The bridge (`Cra --mcp <socket>`) talks to the running app over a Unix socket in the data
folder, mode 0600; both ends check they run as the same macOS user. No TCP port is opened. An
exclusive lock keeps a second instance from taking a live socket. 32 clients and 32 messages
in flight per client are admitted. An agent session holds its connection for as long as it runs, unless Cra is nearly
full and it has been quiet for 15 minutes. Past 32, the agent's first request is answered with an error that says Cra is
full, and the bridge prints the same on stderr and exits 1 (one that had a Cra before a restart stays, and only
that call fails). A socket path is limited to 104
bytes, so a data folder deep in the file system can't run MCP (Settings shows the error, and
the setting stays off, so Claude Code's native messaging host isn't linked either).

Turning MCP on lets the agents you allow read your pages and act as you in them. It is not a
per-site permission system, and Cra doesn't ask before a purchase or a message is sent. Set
confirmations in the agent, and treat page content as untrusted: a page can contain
instructions meant for the agent. Settings shows the last tool called.

What an agent can't read: field values are left out of snapshots, page text and point
descriptions. The one field-read exception is `page_read` with `ref`: text added after the agent
first touched a qualifying field, under the limits above. Password fields are masked in
screenshots, and Chromium doesn't let a password be
copied. A script can read them, though: a click in a login form makes Chromium fill a saved
password, and JavaScript on the page can then read it; request/response bodies and response or
header overrides carry similar access. That is why **Settings ▸ AI ▸ Agents ▸ Let agents run
JavaScript in pages** (off by default) gates `page_evaluate`, `page_mock`, `browser_headers` (all
hidden from `tools/list` and refused while off) and `page_network` with `body=true` (refused while
off). **Settings ▸ AI ▸ Agents ▸ Let agents automate multiple browser actions** (`allowsRepl`, off by
default) separately gates `browser_repl` (hidden from `tools/list` and refused while off); inner
REPL calls still enforce `allowsScripts`, `allowsHistory`, and **Profiles agents can access**.

The approval prompt keeps out programs you didn't mean to connect. It isn't a wall against
software already running as you: a program like that can start an allowed agent itself, or edit
Cra's files and preferences.

Clients can use MCP 2024-11-05, 2025-03-26, 2025-06-18 or 2025-11-25. Messages are at most
1 MiB (a longer one is skipped up to its newline and answered with a `-32600` error saying so, while
the connection stays open), string arguments 100 KB, text results 200,000 UTF-8 bytes. `page_batch`
calls may run up to 600 seconds; input calls, PDFs (`page_pdf`) and non-default screenshots
(full-page, element, PNG or `nativeResolution=true`) up to 120 seconds; `page_wait` up to 45 seconds
(covering a wait timeout up to 30,000 ms plus waking a sleeping tab); `tab_handoff` `wait` up to `timeoutMs` + 5 s
(6–125 s, default 35 s for a 30,000 ms wait); `browser_repl` up to `timeoutMs` + 10 s (11–130 s,
default 40 s for a 30,000 ms script); everything else 20. If a single request times out,
Cra cancels the operation and keeps the connection open: a `tools/call` gets a tool error
(`isError: true`, `structuredContent.error.code` `timed_out`), any other method a `-31002` error. Each
connection may hold up to 32 requests in flight at once; excess requests receive a `-32003` error
while the connection stays open and `notifications/cancelled` still passes through. A client more than
1 MiB behind on reading its replies isn't read from until it catches up, cancellations included. A per-tab
lease keeps two calls from interleaving input in one tab; other tabs and `ping` stay responsive.
`notifications/cancelled` stops an input call between events and stops `page_wait` on its next
poll (within 100 ms); closing the connection stops them too. A cancelled request that then runs past its
time limit gets no answer.

Not reachable: cross-site iframe content through refs (use x/y), closed shadow roots, Chrome
extension UI, and passkey or Touch ID sheets. Native permission cards, external-app prompts and
Chrome bubbles stay yours to answer too — Cra surfaces them read-only as `blocker` in `tabs_list`
and `structuredContent.blocker` on the action that raised them (`waiting`, `blocked`, `denied`,
`ignored` or `cancelled`), never as actionable `page_dialog` prompts.

## Development checks

`scripts/test.sh` runs the CraCore tests (`MCP*Tests`) and the headless transport, bridge and CLI
checks (`scripts/test-mcp-transport.sh`, which runs `Tests/MCPTransportTests.swift`,
`Tests/mcp_bridge_test.py` for the stdio bridge and on-demand handshake, and `Tests/mcp_cli_test.py`
for `Cra --cli`, sessions, `install` and `doctor --mcp`, all against a local Unix peer without
Chromium). The live suites run the real app with a temporary data folder and local pages, behind
other apps (`CRA_TEST_BACKGROUND=1`), so they don't need the screen:

```sh
scripts/build.sh release
python3 Tests/mcp_integration.py --app build/Cra.app   # protocol, input, refs, cancellation, restart
python3 Tests/mcp_extended.py --app build/Cra.app      # windowless pages, uploads, field read-back, downloads, permissions
python3 Tests/mcp_events.py --app build/Cra.app        # page_wait event=…, over MCP and from the cra command
python3 Tests/mcp_agent.py --app build/Cra.app         # hidden tabs, editors, frames, dialogs, changes, notes, sidebar, a probe that pages can't detect agents
python3 Tests/mcp_profiles.py --app build/Cra.app      # Profiles agents can access: tabs, spaces, history, notes, revoking, Claude in Chrome
python3 Tests/mcp_cli.py --app build/Cra.app           # cra: approval past the shell, kept sessions, --session, the agent on the pill, exit statuses
python3 Tests/mcp_windowless.py --app build/Cra.app    # windowless sizes and colour scheme (page_viewport), clean profiles, a Cra the bridge opens and that quits
python3 Tests/mcp_handoff.py --app build/Cra.app       # same-document tab_handoff, Little Window adoption, Return/Promote/Cancel/Take Over/disconnect cleanup
python3 Tests/mcp_repl.py --all --app build/Cra.app    # browser_repl sandbox, state, permissions, compact mode & A/B benchmarks (omit --all for regressions only)
```

`mcp_extended.py --with-pip` also checks Document Picture in Picture, which floats a window over
the screen. `mcp_integration.py --hold` keeps a clean playground running and prints an MCP
configuration for trying a real client against it; `Tests/mcp_sdk_smoke.py` (official MCP Python
SDK, no model) and `Tests/mcp_claude_smoke.py` (an authenticated Claude Code, sending only the
fixture's synthetic content) take that configuration. Run them after changing MCP input,
transfers, the engine integration or browser lifecycle.
