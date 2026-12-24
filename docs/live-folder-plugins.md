# Live folder plugins

Live folders use JavaScript providers and native sidebar rows. GitHub, GitLab, Jira, Azure DevOps,
RSS Feed and Documents ship in `resources/live-folder-plugins`; they use the same execution and presentation API as
installed packages. Service-specific requests, parsing, filters, icons, labels and navigation triggers belong
to the package. Cra owns tabs, persistence, scheduling, profile selection and permission checks.

## Installing a package

Open **Settings → Plugins → Add Plugin…** and select a ZIP archive containing
`manifest.json`, a JavaScript entry file and an icon, either at the archive root or inside one folder. The dialog lists the sites it may load signed in as you, and says it can pass what it reads from one
to another. After you accept, the
package is copied into `LiveFolderPlugins` under Cra’s data directory. It appears in Live Folders
without rebuilding the application. **Reload Plugins** reloads edited packages; errors appear below the plugin list.
Each plugin can be enabled or disabled in this pane. Duplicate IDs are rejected; bundled packages take precedence.
Use **Remove…** to move a user package to the Trash. Built-in packages can be disabled but not removed.
Existing folders and tabs remain.

ZIP archives are limited to 10 MiB compressed,
20 MiB expanded, 4 MiB per entry and 100 entries. Encrypted archives, links, duplicate paths
and paths outside the package are rejected. Temporary files are removed on cancellation or failure.

## Jira

Add **Live Folders → Jira…** and enter the address you open Jira at: a Jira Cloud site
(`https://example.atlassian.net`; an address copied from a Cloud page keeps only the site) or a
Jira Data Center server, including a context path or non-default port if needed (for example
`https://jira.example.com:8443/jira`). Sign in to Jira in the same Space’s Profile. The plugin uses
the browser session with Jira REST API v2. `/myself` tells the two apart: Cloud users have an
`accountId` and no `name`, and Cloud lists issues from `/search/jql` with page tokens (it answers
the retired `/search` with an error), while Data Center pages `/search` by `startAt` (#524).

The folder shows issues assigned to you in **To Do** and **In Progress** by default. **Reported by Me** and
**Watched by Me** can be enabled independently; these ownership filters are combined with OR.
**To Do** and **In Progress** select Jira status categories and are both enabled by default.
Leave only **In Progress** enabled to hide work that has not started. Completed issues are not included.
At least one ownership filter and one category must be enabled to show issues.
Rows show the issue key, summary and status. **Projects** lists project keys from matching
issues and lets you hide projects separately for each folder. Switching a filter refreshes
the folder; excluded issues are removed after a successful refresh without the usual retention.

## Azure DevOps

Add **Live Folders → Azure DevOps…** and enter your organization's address (`https://dev.azure.com/example`
or `https://example.visualstudio.com`; an address copied from any page in it keeps only the organization) or
an Azure DevOps Server collection (`https://tfs.example.com/tfs/DefaultCollection`). Sign in to Azure DevOps
in the same Space's Profile. The plugin reads `/_apis/connectionData` for your id and lists active pull requests
across every project with `/_apis/git/pullrequests` (REST 6.0), 100 at a time. Requests carry
`X-TFS-FedAuthRedirect: Suppress`, so a signed-out session answers 401 instead of Microsoft's sign-in page.

**My Pull Requests** lists the ones you created, **Review Requests** the ones that name you as a reviewer while
your vote is still "No vote", so a pull request leaves once you approve, wait for the author or reject it, as
Arc's GitHub review requests do. Reviews requested from a team you're in aren't listed: the API matches reviewers
by id only. Rows show the title and the author; **Repositories** groups them by `project/repository`, or by the
repository alone when it has the project's name. Opening a page in the organization refreshes the folder 2 s later.

## RSS Feed

Add **Live Folders → RSS Feed…** (or **New RSS Live Folder** in the command bar) and enter either a
direct feed address (including query-string feeds such as `https://example.com/?feed=rss2`) or a normal
website URL whose HTML advertises `<link rel="alternate" type="application/rss+xml">` or
`application/atom+xml` on the same origin. Cra parses RSS 2.0, RSS 1.0/RDF and Atom feeds, decodes CDATA
and HTML entities, resolves relative item URLs, and renames newly created folders to the feed’s `<title>`.

New RSS folders default to a 15-minute **Fetch Interval** (`5 minutes` to `8 hours` in the folder menu),
**Item Limit** (`5`, `10`, `25` or `50 items`), and **Time Range** (`Last 24 hours`, `Last 7 days`,
`Last 30 days` or `All time`). Lowering **Item Limit** or narrowing **Time Range** trims excluded items
immediately without waiting for the 120 s retention window.

## Documents

Add **Live Folders → Documents** (or **New Documents Live Folder** in the command bar) and sign in to Google in
the same Space's Profile (#1918). The folder lists the Google Docs, Sheets and Slides you opened lately, the
newest first, at most 25. Each row shows its title and its kind, and opens in Google's editor. **Google Docs**,
**Google Sheets** and **Google Slides** can each be switched off in the folder menu.

There is no token and no Google API key: like Dia's Drive app, the plugin reads Drive's own Recent page
(`https://drive.google.com/drive/recent`, one GET) with the Profile's session. That page carries its first 50
files as JSON rows in a JavaScript string, `window['_DRIVE_ivd']`; the plugin reads row fields 0 (file ID),
2 (title), 3 (MIME type), 12 (last opened by you, ms) and 114 (the editor's address, used only when it is the
file's own `docs.google.com` address). A redirect to Google's sign-in, or a sign-in page, asks to sign in; a
Drive page without the list is "unexpected", as when Google changes the page.

**Notion**, in the same menu, adds the Notion pages you opened lately to the same list. It is off until you switch it on,
and Cra asks Notion nothing before that. It uses the Profile's session too, with the two calls Notion's own app makes:
`getSpaces` for your workspaces, then `getRecentPageVisits` with each one's `spaceId` (at most 10), which answers `pages`
of `{id, name, visitedAt}`. Measured 23 Dec 2026 on an account with one workspace: Notion answers them to a POST of JSON
only (404 to a GET) and with 401 when signed out. A row opens `https://app.notion.com/p/<id>`; Notion then puts the title
in the address, so the row's tab is matched by the id. Signed out of one service, the other's rows stay, with a row to
sign in. Any other failure leaves the folder as it was.

## Saved folders

A folder from GitHub or GitLab keeps `liveFolder` in `sidebar.json`, with the plugin’s
configuration beside the old fields, so an older Cra still reads it as its GitHub or GitLab folder.
Any other plugin’s folder (Jira, an installed plugin) is saved under `pluginFolder`: Cra 0.1.37 and
older can’t read a `liveFolder` with another source and would set the whole file aside, while
under the new key they show a plain folder with its tabs. Fixture: `sidebar-plugin-folder.json`.

## Manifest

```json
{
  "id": "example.service",
  "name": "Example Service",
  "version": "1.0.0",
  "apiVersion": 1,
  "entry": "main.js",
  "sessionOrigins": ["https://example.com"],
  "command": {
    "title": "New Example Folder",
    "description": "Add your example items to the sidebar.",
    "triggers": ["example folder"]
  }
}
```

IDs use lowercase ASCII letters, digits, dots and hyphens. Entry paths must stay inside the package,
including after resolving symbolic links. Scripts are UTF-8, up to 2 MiB. Icons are package-local
images rendered as templates in the existing folder and tab colors.

`sessionOrigins` grants exact HTTP(S) origins: scheme, host and port. Subdomains are separate origins.
For a configurable instance, declare `sessionSetting` with the key used by `describe().setup`;
the address entered when creating the folder grants its origin. The setup currently supports one
server-address field. `legacySource` and `legacyCommand` are reserved for bundled migrations, `sessionPosts` for
bundled plugins. A site added to a bundled plugin's `sessionOrigins` is granted to the folders made before it too.

## JavaScript API

The entry script returns an object with synchronous functions. Each invocation runs in a fresh
JavaScriptCore helper process, outside the UI process. The helper applies a macOS Seatbelt profile
that denies new resource access before it reads the script: no files, no network, no other processes.
Its only way out is the pipe to Cra, which checks every session request against the folder’s origins.
This is not a Node.js or DOM environment;
imports, filesystem access and browser globals are not exposed. Promise results are rejected.

| Method | Input | Result |
| --- | --- | --- |
| `describe()` | Empty object | Native presentation description |
| `refresh(input)` | `settings`, `filters`, `state`, `groups`, session grants and cached metadata | Complete snapshot |
| `signIn(input)` | Folder configuration | Sign-in action and instance-specific strings |
| `checks(input)` (optional) | `url`, `revision`, `settings`, `state` | Hover-card `{checks: {passed, failed, pending, skipped, failing}}`, or `{}` |
| `pageChanged(input)` | `url`, `previousURL`, `settings`, `state` | `{state, refreshAfter, checkSignIn}` |

`pageChanged` runs only when a tab in the folder’s profile moves to or from one of the folder’s
session origins; other addresses never start the helper. `checkSignIn` refreshes a folder that waits
for a sign-in 2 s after such pages stop loading (at most once per 10 s).

`describe()` returns `folderTitle`, `menuTitle`, `icon`, `filters` and `statusMessages`. Each filter
has `id`, `title` and `enabledByDefault`. Optional `optionGroups` defines exclusive radio-style submenus
(`id`, `title`, and `choices` of `{id, title, enabledByDefault}`) stored in `settings[group.id]`.
Optional `defaultRefreshInterval` and `refreshIntervals` (seconds) configure a per-folder **Fetch Interval**
submenu. Optional `groups: {title, description}` controls the group exclusion submenu. Optional `setup` has
`key`, `title`, `message`, `placeholder`, `defaultValue`, `invalidTitle`, `invalidMessage` and optional
`allowQuery`; the native address dialog retains Cra’s normal layout.
Optional `signInSwitch: {title, item, note}` adds a submenu (GitHub: Arc's **Single Sign-On**) with
the `note` and one ticked row (**Required**). Unticking it stores `settings.signInRequired = "false"`:
Cra then ignores the snapshot's `warning` and `actions` (no key, no sign-in rows, no 30-second retries),
and the plug-in should stop reporting them. Cra shows the submenu only while a snapshot has a warning or
actions, or while the switch is off (#1279).

`signIn()` returns `title`, `url` and `warning`. Optional `emptyText`, `failureText`, `failureURL`,
`instanceLabel` and `detailLabel` supply the folder’s empty/error rows and instance menu labels.

A snapshot contains `items`, `actions` and `preservedGroups`, plus optional `state` (persisted on
success) and `folderTitle` (used when the folder still has its default title). Each item has a unique `id` and `url`,
`title`, optional `subtitle` (the line under the row's title while its tab is on the item), `group`,
`createdAt` and `updatedAt` (Unix seconds), `revision`
(the head commit), and `details: {draft?, commentCount?, labels?: [{name, color?}], tasks?: {done, total}}`.
The new fields decode independently and fail soft: wrong types are omitted, negative counts and
`done > total` drop that part, and labels with no nonempty name are dropped. A malformed details
object never fails the snapshot or sidebar file. Old snapshots need none of these keys.
Actions have `title` and `url`;
optional `actionMessage` and `warning` describe additional sign-in requirements; while a snapshot has a
`warning`, the folder row shows a key (Arc's single sign-on glyph) with it as the tip, and a click opens
the first action. A sign-in or refresh error shows a warning triangle instead and wins over it. `preservedGroups`
keeps already visible items from those groups when partial authorization hides them from a response.
Return the complete result or throw; a failed request must not turn into an empty successful folder.

Write these texts in English. Cra saves them as they are and looks them up in its own language where it shows them;
`scripts/l10n.py` reads the bundled plugins' texts off their `main.js` for the translators. A title may have one name in it, a word of its own: "Sign In to acme with
SSO…" is translated as "Sign In to %@ with SSO…". An installed plugin's own
texts show as written.

Throw `new Error(code)` for `notSignedIn`, `rateLimited`, `network` or `unexpectedPage`.
`statusMessages` maps these codes to service-specific strings. An error can carry a `state` object
of string values, for example to remember a corporate sign-in address. `pageChanged()` can update
the same state and request up to five delayed refreshes, each between 0 and 300 seconds.

## Browser sessions

```js
const response = cra.session.fetch("https://example.com/api/items", {
    headers: {Accept: "application/json"}
});
if (response.status === 401) throw new Error("notSignedIn");
const items = JSON.parse(response.body);
```

The result is `{status, url, body}`. Requests are GETs and run through Chromium with the folder’s
space profile. Plugins cannot select another profile or read cookies. Cookie, authorization, host,
origin and referer request headers cannot be supplied by plugins. Redirects stop in Chromium and
are checked before the next request; a redirect outside the grant is treated as requiring sign-in.

A plugin that ships with Cra can also POST JSON, with `{json: "<text>"}` in the options, to the exact addresses its
manifest lists in `sessionPosts` (Documents: Notion's two calls). A POST can change things on a site you're signed in to,
so an installed plugin that lists any is refused. A POST never follows a redirect, and its body is at most 64 KiB.

Each invocation has a 30-second deadline and a limit of 200 requests. Invocations run on a dispatch
queue of their own, never on Swift’s cooperative thread pool. Responses are limited to
4 MiB, protocol messages to 8 MiB and snapshots to 10,000 items. A timed-out helper is terminated;
the existing folder stays intact. Error details go to `cra.log` (Help ▸ Export Diagnostics), and
`CRA_LIVE_FOLDER_DEBUG=1` writes every session response to `<data dir>/live-folder-debug/`.

## Verification

```sh
swift test --package-path Packages/CraCore
scripts/test-live-folder-plugins.sh
bash scripts/test-store.sh
bash scripts/test-folder-glyph.sh
scripts/dev.sh --once
```

The plugin harness (part of `scripts/test.sh`) executes the real, sandboxed helper and tests transport,
permissions, exceptions, timeout, the sandbox, and each bundled provider’s requests, parsing, failures and
migration (`Tests/LiveFolderProviderTests.swift`). The store harness checks native tab reconciliation separately.
The helper uses an explicit `(deny default)` profile: macOS terminates binaries built with SDK 27 or
newer that select a legacy named profile such as `pure-computation` (see `sandbox_init(3)`).
The dev build uses `build/CraDev.app` and `build/dev-data` by default.

## Pull request hover checks

`checks({url, revision, settings, state})` is optional and used only on hover of a live PR row.
The GitHub plugin makes one GET to `<url>/checks` with the same JSON headers as refresh, through
`cra.session.fetch` and the folder's exact session origins and profile. It reads labelled job SVGs
and the names in `a.SideNav-subItem` from the JSON-wrapped HTML, excluding suite headings.
Unknown job icons, sign-in/SSO, non-2xx and malformed answers return `{}`. Failed names are in
page order, limited to three. Skipped jobs are separate from passed/failed/pending totals.

The app invokes this method off the main thread through the usual plugin host. Missing methods
(`Unknown plugin method`) and every other error mean no checks, without changing folder state,
items, alerts or `lastError`. Snapshot content shows first and the card updates in place.
A per-run, in-memory cache (separate per profile) fetches once per URL and revision, falling back
to updatedAt without a revision; even an empty or failed answer finishes that key. It is never
persisted and refresh does not request checks.
