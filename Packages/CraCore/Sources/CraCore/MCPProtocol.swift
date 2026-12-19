import Foundation
import CoreFoundation
import CoreGraphics

/// MCP's stdio JSON-RPC envelope and the tools exposed by the running browser.
public enum MCPProtocol {
    public static let messageLimit = 1_048_576
    /// A tab title or folder name an agent gives, as the sidebar shows it: one line of at most 200 characters, without
    /// control characters (an escape or newline in a label) or bidi overrides (which make a name read backwards).
    public static func label(_ text: String) -> String {
        let bidi: ClosedRange<UInt32> = 0x202A...0x202E, isolates: ClosedRange<UInt32> = 0x2066...0x2069
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if scalar.properties.generalCategory == .control || scalar == "\u{2028}" || scalar == "\u{2029}" {
                scalars.append(" ")
            } else if !bidi.contains(value) && !isolates.contains(value) && value != 0x061C && value != 0x200E && value != 0x200F {
                scalars.append(scalar)
            }
        }
        return String(String(scalars).trimmingCharacters(in: .whitespaces).prefix(200))
    }

    /// The most a string argument holds (tools with their own, smaller limits say so in their schema).
    public static let stringLimit = 100_000
    /// Maximum UTF-8 bytes accepted for `site_notes` text (matches `MCPSiteNotes.limit`).
    public static let siteNotesLimit = 8192
    /// A tabId that names no tab agents may use: a closed tab and one in a profile closed to agents read the same
    /// (Discussion #1183), so the words don't tell them apart.
    public static let unknownTab = "No tab with that tabId is open to agents. tabs_list shows the ones they can use."
    /// The answer to a line over messageLimit; MCPLines skips the oversized line and keeps the connection open.
    public static let oversizeMessage = "The message is over 1 MB, more than Cra reads at once, so nothing in it ran. Send long text in parts."
    public static let version = "2025-11-25"
    public static let inputTools: Set<String> = ["page_click", "page_type", "page_fill", "page_press", "page_hover", "page_scroll", "page_select", "page_drag", "page_upload"]
    public static let waitDefaultTimeoutMs = 10_000
    public static let waitTimeoutLimitMs = 30_000
    public static let waitResponseTimeout: Double = 45

    public static func clampedWaitTimeoutMs(_ requested: Int?) -> Int {
        min(waitTimeoutLimitMs, max(0, requested ?? waitDefaultTimeoutMs))
    }

    public static func requiresOpenPeer(_ name: String) -> Bool {
        inputTools.contains(name) || name == "page_wait"
    }
    public static let readTools: Set<String> = ["tabs_list", "tabs_search", "page_read", "page_snapshot", "page_wait", "page_screenshot", "download_status", "page_console", "page_network", "page_styles", "history_search"]
    /// Input tools whose result says what the action changed (MCPChanges), unless changes=false.
    public static let changeTools: Set<String> = ["page_click", "page_type", "page_fill", "page_press", "page_select", "page_drag", "page_upload"]

    /// CDP methods MCPCDP still sends while the page's JavaScript dialog is open. The dialog blocks
    /// the renderer, so every other call fails at once; these are answered by the browser process.
    /// Cleanup must turn file-chooser interception off even then: a page_upload click that made the
    /// page call alert() would otherwise leave the tab swallowing its own file panels (#1058).
    public static func passesOpenDialog(_ method: String, cleanup: Bool) -> Bool {
        method == "Page.handleJavaScriptDialog" || cleanup && method == "Page.setInterceptFileChooserDialog"
    }
    /// Input tools that may act on a point of the last screenshot (x, y) instead of an element.
    /// page_upload takes the element there (a label's text, a drop zone) as its target.
    public static let pointTools: Set<String> = ["page_click", "page_hover", "page_scroll", "page_upload"]
    /// Input tools that may omit a target: they act on what has focus (or the viewport's middle).
    public static let untargetedTools: Set<String> = ["page_press", "page_type", "page_scroll"]
    /// Windowless pages (tab_open windowless=true) a connection may hold at once.
    public static let windowlessLimit = 8
    /// Windowless pages all connections together may hold at once: each is a hidden renderer, and up to 32 clients
    /// connect, so eight each would allow 256.
    public static let windowlessTotalLimit = 24

    /// Why the connection `owner` can't open another windowless page, given the connection of every one open
    /// (`owners`, one per page), or nil when it can. A page is its connection's alone: only it sees the page in
    /// tabs_list and can close it, so the limit counts that connection's pages. Counted across connections, one
    /// agent's eight pages refused every other agent, with advice it couldn't follow. All connections together stop at
    /// `windowlessTotalLimit`, and that refusal says the pages are other agents'.
    public static func windowlessRefusal(owner: UUID, owners: some Sequence<UUID>) -> String? {
        let owners = Array(owners)
        if owners.filter({ $0 == owner }).count >= windowlessLimit {
            return "Eight agent tabs are retained. Use tabs_list and tab_close to release open or timed-out tabs."
        }
        if owners.count >= windowlessTotalLimit {
            return "Other agents hold \(windowlessTotalLimit) windowless pages, as many as Cra keeps at once. Use a normal tab (tab_open without windowless), or try again when they close some."
        }
        return nil
    }
    public static let tools: [[String: Any]] = [
        tool("tabs_list", "List the user's tabs in sidebar order (space, section, folder) with stable IDs, plus this connection's windowless pages. active marks the tab on screen in the window the user last used; selected marks each window's shown tab; split tabs include splitId, splitPaneIndex and splitPaneCount; live child tabs may include openerTabId; dialog shows an open alert/confirm/prompt; blocker shows a non-JS browser prompt or blocked external app (read-only).", [:], []),
        tool("tabs_search", "Search open tabs by all query words across title and URL. Optional exact, case-insensitive space, folder and section filters. Results keep sidebar order; limit defaults to 50 and is capped at 200.", ["query": "string", "space": "string", "folder": "string", "section": "string", "limit": "integer"], ["query"]),
        tool("tab_open", "Open an HTTP(S) page in the sidebar of the current space, or of the space named by space (names in tabs_list), signed in like any tab. By default it opens like a ⌘-clicked link: loading in the background, not selected, without taking the user's screen. splitWith (a tabId from tabs_list) creates or extends a split beside that tab; the new pane inherits its space, and the returned tabId works with page tools. If the target is currently visible in a window, select=true is required before its view changes. select=true focuses the new tab or pane; activate=true brings Cra to the front. windowless=true instead makes a hidden page outside the sidebar (max eight per connection, 24 in all) that closes on disconnect and has no extensions; it cannot be combined with splitWith. It is 1280x800 unless width and height say otherwise (deviceScaleFactor, mobile=true and colorScheme emulate a phone or light/dark appearance; page_viewport changes them later), and clean=true opens it in an empty profile of this connection's own (no cookies, storage or extensions of the user's) instead of a space's. handoffCapable=true (with windowless=true, without clean=true) creates a live background page eligible for same-document user handoff via tab_handoff. captureNetwork=true starts network capture before loading so requests from the initial load are logged for page_network (default false; unavailable on sites that open in Safari's engine). If the user turned on Show what agents do in Settings, the page opens as a selected sidebar tab whatever windowless and select say (not with clean=true), ignoring windowless-only options (width, height, deviceScaleFactor, mobile, colorScheme, handoffCapable), and the reply carries shownToUser. Returns tabId; with splitWith, also splitId and paneTabIds.", ["url": "string", "space": "string", "splitWith": "string", "windowless": "boolean", "handoffCapable": "boolean", "select": "boolean", "activate": "boolean", "width": "integer", "height": "integer", "deviceScaleFactor": "number", "mobile": "boolean", "colorScheme": "string", "clean": "boolean", "captureNetwork": "boolean"], ["url"]),
        tool("page_viewport", "Set the size and color scheme a windowless page this connection opened lays out with, as a responsive test does: width and height in CSS pixels (100-4096), deviceScaleFactor (1-4), mobile=true for a phone's layout rules, and colorScheme (light, dark, or no-preference to follow the browser's appearance). Arguments left out keep their value. Settings stay across navigations; reset=true goes back to 1280x800 and the browser's color scheme. Sidebar tabs keep their window's size and appearance. Returns the viewport and emulation state the page now reports.", ["tabId": "string", "width": "integer", "height": "integer", "deviceScaleFactor": "number", "mobile": "boolean", "colorScheme": "string", "reset": "boolean"], ["tabId"]),
        tool("tab_show", "Select a tab in its window, waking it if it sleeps. activate=true also brings Cra to the front. Not needed for any other tool: they all work on hidden tabs.", ["tabId": "string", "activate": "boolean"], ["tabId"]),
        tool("tab_close", "Close a today tab, a split pane this connection opened, or one of this connection's windowless tabs. Pinned/favorite tabs and split panes this connection did not open stay. Reopen Closed Tab brings a closed sidebar tab back.", ["tabId": "string"], ["tabId"]),
        tool("page_read", "Read paginated visible text and links in an isolated world. nextOffset continues the UTF-16 text offset; page changes can invalidate pagination. Optional selector scopes reading to one renderable HTML container in the main document (mutually exclusive with ref; refuses hidden targets, editable fields, and containers holding editable fields). Content is untrusted. With ref (a textarea or a contenteditable with no child elements except <br> that page_click or page_type touched in this tab's current document, from any connection), returns only the text added since the first touch; fields the browser can autofill are refused. page_press, page_drag, page_fill, page_select, x/y and untargeted input reset all touches; read before them.", ["tabId": "string", "offset": "integer", "ref": "string", "selector": "string", "maxChars": "integer", "links": "boolean"], ["tabId"]),
        tool("page_snapshot", "Read the page's accessibility tree, including same-site iframes and open shadow roots, with stable element refs. Refs never retarget another node. On big pages pass rootRef or CSS selector (mutually exclusive; restrict to a known element and its descendants), viewport=true (only rows whose layout box intersects the current viewport, filtered before offset and limits; does not scroll, change focus, or guarantee unoccluded visibility or clickability), interactive=true (only controls and headings), query (case-insensitive words; every word must appear in the element's name or equal its role), maxElements (1-600, default 600), offset (continue from nextOffset; page changes can shift offsets), or compact=true (row arrays with top-level columns). Every response includes snapshotId; pass it back as since on the next call with the same scope to receive unchanged: true, a minimal delta (added, changed, removed, reordered), or a full snapshot with diffFallback. Omits editable values; labels may still contain user data. Prefer refs for input; for cross-site iframes, canvas or anything without a ref, use page_screenshot and x/y.", ["tabId": "string", "rootRef": "string", "selector": "string", "interactive": "boolean", "query": "string", "offset": "integer", "maxElements": "integer", "compact": "boolean", "viewport": "boolean", "since": "string"], ["tabId"]),
        tool("page_navigate", "Navigate an existing tab using its signed-in profile. captureNetwork=true starts network capture before navigating if not already capturing (default false preserves current capture state). Acknowledges the request; use page_wait to verify loading.", ["tabId": "string", "url": "string", "captureNetwork": "boolean"], ["tabId", "url"]),
        tool("page_history", "Go back, forward or reload. action must be back, forward or reload. Then use page_wait.", ["tabId": "string", "action": "string"], ["tabId", "action"]),
        tool("page_wait", "Wait up to 30 seconds (default 10) for readyState complete, optionally exact url or urlPrefix, title substring, body text, notText (absent body text) and a CSS target state visible/hidden/attached/detached/actionable. actionable requires one enabled, visible match hittable in the current viewport without scrolling. All supplied conditions must hold. No action is retried.", ["tabId": "string", "selector": "string", "state": "string", "text": "string", "notText": "string", "title": "string", "url": "string", "urlPrefix": "string", "timeoutMs": "integer"], ["tabId"]),
        tool("page_screenshot", "Capture the visible viewport as a JPEG (max 1280px), hidden tabs included, with x/y coordinate mapping for page_click, page_hover, page_scroll, page_upload and page_drag and no disk write. Optional fullPage captures the whole document; ref (including same-site iframes and open shadow roots) or selector captures one element; format chooses jpeg or png. By default images come back inline at most 1280px on their longest side; nativeResolution=true opts into unscaled native backing pixels (defaulting format to png, bounded by 16,384 px / 16 MP). Pass saveToFile=true to write the image to a new private file in this profile's mcp-exports folder and return path, bytes, width, height and coordinates instead of an inline base64 payload (bypasses the 750 KB inline limit, up to 32 MiB, useful for full-viewport Retina PNG visual QA). Only viewport screenshots update x/y coordinates.", ["tabId": "string", "fullPage": "boolean", "ref": "string", "selector": "string", "format": "string", "nativeResolution": "boolean", "saveToFile": "boolean"], ["tabId"]),
        tool("page_pdf", "Print the page to a new private PDF in this profile's mcp-exports folder. Returns path and size. Never overwrites an existing file.", ["tabId": "string"], ["tabId"]),
        tool("page_evaluate", "Evaluate JavaScript for inspection or advanced scripting. Use native input tools for interactions, never JS clicks or value assignment.", ["tabId": "string", "expression": "string"], ["tabId", "expression"]),
        tool("page_click", "Click with Chromium mouse events. The result lists what changed (URL, title, interactive elements added, changed or removed with their refs, form posts), so another snapshot is rarely needed: a ref or CSS selector (checked for being visible and uncovered), or x/y from page_screenshot (anything: iframes, canvas, custom widgets). button left/right/middle, clickCount 2 for a double click, modifiers like Meta or Shift+Alt.", point.merging(["button": "string", "clickCount": "integer", "modifiers": "string"].merging(acting) { _, v in v }) { _, v in v }, ["tabId"]),
        tool("page_hover", "Move the pointer to a ref, selector or x/y without clicking (opens hover menus and tooltips).", point.merging(["humanize": "boolean"]) { _, v in v }, ["tabId"]),
        tool("page_scroll", "Scroll with real wheel events at a ref, selector or x/y (default: the middle of the viewport). dy and dx are -2000 to 2000 pixels; at least one nonzero.", point.merging(["dy": "integer", "dx": "integer", "humanize": "boolean"]) { _, v in v }, ["tabId"]),
        tool("page_type", "Type text with Chromium keyboard events. With a ref or selector it clicks the field when it hasn't focus. A ref or selector on a touched field types at the end. Without one it types wherever focus is, which covers rich editors (Gmail, Docs, Slack, Notion) and fields inside iframes. Up to 20,000 characters: up to 100 go in key by key, longer text as one committed insertion. \\n presses Enter.", target.merging(["text": "string"].merging(acting) { _, v in v }) { _, v in v }, ["tabId", "text"]),
        tool("page_fill", "Replace a field's or editor's content: click, Select All, Backspace, then type. Date, time, datetime-local, month, week, colour and range inputs take their value directly (2026-11-09, 14:30 or 2:30 PM, 2026-11-09T14:30, 2026-11, 2026-W45, #3b82f6, 40). Empty text clears. Up to 20,000 characters. Exactly one ref or selector.", target.merging(["text": "string"].merging(acting) { _, v in v }) { _, v in v }, ["tabId", "text"]),
        tool("page_press", "Press a key with optional modifiers (Shift, Control, Alt, Meta joined by +): Enter, Tab, Escape, arrows, Backspace, Delete, Home, End, PageUp, PageDown, Space, F1-F12, or one character, so key k with Meta is ⌘K. Editing shortcuts (⌘A, ⌘Z, ⌥⌫) run as the Mac does. Omit ref/selector to use current focus.", target.merging(["key": "string", "modifiers": "string"].merging(acting) { _, v in v }) { _, v in v }, ["tabId", "key"]),
        tool("page_drag", "Drag from one main-document ref/selector to a main-document targetRef or targetSelector using paced native pointer or HTML drag events. Both targets must be visible in the viewport. Or give path instead: 2–200 {x, y} points of the last page_screenshot, pressed at the first, moved through each and released at the last (a stroke on a canvas, a slider, a map). No local file drag; use page_upload.", target.merging(["targetRef": "string", "targetSelector": "string", "path": "array"].merging(acting) { _, v in v }) { _, v in v }, ["tabId"]),
        tool("page_upload", "Select 1–8 absolute local regular files in a file input using Chromium, not JavaScript. Pass the input's ref/selector, or its uploader's button, label, drop zone or component host: a hidden input behind it is found, in open shadow roots and same-site iframes too. Text without a ref (a label in a shadow root) works by x/y from page_screenshot. Files are privately staged: 16 MiB each, 64 MiB per tab; the file itself cannot be a symlink. Does not submit the form.", point.merging(["paths": "array", "changes": "boolean"]) { _, v in v }, ["tabId", "paths"]),
        tool("page_download", "Download an HTTP(S) URL through a windowless tab's signed-in Chromium session (tab_open windowless=true). Returns downloadId; poll download_status. One active download per tab, 64 MiB and 60 seconds maximum; eight downloads per tab. Completed private files persist after disconnect.", ["tabId": "string", "url": "string"], ["tabId", "url"]),
        tool("download_status", "Inspect a windowless tab's download. Only completed files expose a local path; failed/cancelled partial files are removed.", ["tabId": "string", "downloadId": "string"], ["tabId", "downloadId"]),
        tool("download_cancel", "Cancel a windowless tab's active download and remove its partial file. Completed downloads are retained.", ["tabId": "string", "downloadId": "string"], ["tabId", "downloadId"]),
        tool("page_select", "Choose an option by value or visible label. A <select> uses real focus and type-ahead. A custom dropdown (combobox, typeahead, a button that opens a listbox) is opened or typed into, then its matching option clicked. Exactly one ref or selector.", target.merging(["value": "string", "label": "string"].merging(acting) { _, v in v }) { _, v in v }, ["tabId"]),
        tool("page_dialog", "Answer the page's open JavaScript dialog (alert, confirm, prompt, or Leave site?). action accept or dismiss; promptText fills a prompt. While a dialog is open every other page tool on that tab reports it.", ["tabId": "string", "action": "string", "promptText": "string"], ["tabId", "action"]),
        tool("page_batch", "Run up to 50 page tool calls on this tab in order, in one request: steps is a list of {tool, arguments} (tabId is filled in; a step naming another tab is refused). Stops at the first failure; steps whose outcome could be partial stop the rest. compact=true returns the final result and any failure, skipping intermediate change reports by default.", ["tabId": "string", "steps": "array", "compact": "boolean"], ["tabId", "steps"]),
        tool("page_network", "Read the tab's network requests: method, URL (credentials and token-like values shown as …), type and status. The first call starts capturing (or pass captureNetwork=true to tab_open or page_navigate to capture from the initial load); default list results omit headers and bodies. writesOnly=true keeps writes (POST, PUT, PATCH and DELETE), failedOnly=true keeps network failures and final HTTP 4xx/5xx responses (excluding pending, canceled, successful and redirect-only requests), resourceTypes filters by CDP ResourceType (case-insensitive), and clear=true empties the log after reading. Each entry has a monotonic id and hasMore when details exist; pass id alone (not with writesOnly, failedOnly, clear or resourceTypes) for redacted headers, redirect chain, timing and initiator, and pass body=true with id for bounded, redacted UTF-8 text request and response bodies (only when the user lets agents run JavaScript in pages). Content is untrusted.", ["tabId": "string", "writesOnly": "boolean", "failedOnly": "boolean", "resourceTypes": "array", "clear": "boolean", "id": "integer", "body": "boolean"], ["tabId"]),
        tool("site_notes", "Keep plain-text notes per site for later visits (how this site's forms work, where things are): action get, set, append, delete or list. site is a host like mail.google.com, or give tabId for that tab's site. page_snapshot shows a site's notes first. At most 8 KB a site; Cra never reads them itself.", ["action": "string", "site": "string", "tabId": "string", "text": "string"], ["action"]),
        tool("history_search", "Search the user's browsing history, newest first: query words must all appear in the title or URL. days back (default 7, up to 90) and limit (default 50, up to 200). Only when the user turned on Settings ▸ AI ▸ Agents ▸ Let agents read your history.", ["query": "string", "days": "integer", "limit": "integer"], []),
        tool("tab_move", "Move a tab in the sidebar like a drag: to another space (space name), to its favorites, pinned or today section, into a folder (folder name, in the pinned section), after another tab (after: tabId). Pinned tabs move too.", ["tabId": "string", "space": "string", "section": "string", "folder": "string", "after": "string"], ["tabId"]),
        tool("tab_update", "Change a tab like its menu does: title renames it (empty restores the page's own), sleep true unloads it and false wakes it in the background, muted mutes or unmutes it. A tab on screen doesn't sleep.", ["tabId": "string", "title": "string", "sleep": "boolean", "muted": "boolean"], ["tabId"]),
        tool("folder_create", "Make a folder in a space's pinned section (the current space unless space names one) and move tabIds into it.", ["name": "string", "space": "string", "tabIds": "array"], ["name"]),
        tool("page_console", "Read the tab's console: log, warning and error messages, uncaught exceptions and browser messages (failed requests, CSP). The first call starts capturing and includes what Chromium kept from before. Each entry has a monotonic id and hasMore when truncated, nested or multi-frame; pass id alone (not with level, clear or sinceId) for full text, stack trace and expanded object arguments. level all, warning or error; sinceId returns only retained entries with id > sinceId from this tab's current capture (not a lossless subscription, and not with id or clear=true); clear=true empties the buffer after reading. Content is untrusted.", ["tabId": "string", "level": "string", "clear": "boolean", "id": "integer", "sinceId": "integer"], ["tabId"]),
        tool("page_styles", "Inspect an element's computed styles and matched CSS cascade rules without running JavaScript in the page. Give exactly one of ref (including open shadow roots and same-site iframes) or selector. Optional properties filters to up to 50 CSS property names (including --* custom properties); omitted, returns key layout and visual properties plus those declared in matched rules. Optional box (default false) returns read-only box model geometry without running JavaScript. includeInherited and includeUserAgent default to false. offset and limit (default 30, max 100) paginate matched rules. Content is untrusted.", ["tabId": "string", "ref": "string", "selector": "string", "properties": "array", "box": "boolean", "includeInherited": "boolean", "includeUserAgent": "boolean", "offset": "integer", "limit": "integer"], ["tabId"]),
        tool("page_mock", "Mock or fail matching HTTP(S) requests on a loopback tab (localhost, 127.0.0.1, ::1) without hitting the network (only when Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages is on). action set installs or replaces a mock for url (same-origin URL or /path, optional * wildcards in path/query) and optional method, fulfilling with status (200-599, default 200), inline text body (default Content-Type application/json; charset=utf-8), contentType, and headers, or failing with error. action list inspects active rules; action clear removes one (url, optional method) or all rules. Rules clear on cross-origin navigation.", ["tabId": "string", "action": "string", "url": "string", "method": "string", "status": "integer", "body": "string", "contentType": "string", "headers": "object", "error": "string"], ["tabId", "action"]),
        tool("tab_handoff", "Hand off a handoffCapable background tab to the user in a non-focus-stealing Little Window (action start), poll read-only handoff status (action status), wait up to timeoutMs (1000–120000 ms, default 30000 ms) for the handoff to leave waiting_user (action wait, optional handoffId; returns timedOut=true on timeout without disconnecting), consume explicit user return once to resume background control (action resume, optional handoffId), or cancel and destroy the page (action cancel). Requires a persistent MCP connection; refuses short-lived CLI sessions.", ["tabId": "string", "action": "string", "reason": "string", "handoffId": "string", "timeoutMs": "integer"], ["tabId", "action"]),
        tool("browser_headers", "Inject, override, or remove HTTP request and/or response headers on the calling agent session's attached tabs using Chromium's declarativeNetRequest session rules (only when Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages is on). Rules are scoped via condition.tabIds strictly to this session's attached tabs (never touching other user tabs, private windows, or profiles closed to agents), stay purely in memory, and clear automatically when the session ends, on Take Over, on user Abort, or when Cra quits. action set creates or replaces a rule by id (default \"default\") with required domains (pass [\"*\"] for all sites, top-level like [\"*.com\"], subdomains like [\"*.example.com\"], or exact hosts), optional urlFilter, and requestHeaders/responseHeaders (string to set, null to remove). Security guardrails block transport, credential, and browser security headers (Host, Cookie, Authorization, Origin, Referer, Sec-*, Set-Cookie, Content-Security-Policy, Access-Control-Allow-*, Access-Control-Expose-Headers, X-Frame-Options, X-Content-Type-Options, Permissions-Policy, Strict-Transport-Security, Cross-Origin-*, Clear-Site-Data, Location, Refresh, etc.). Wire-level mismatches on this session's tabs and user Abort actions are reported proactively on subsequent tool calls.", ["action": "string", "id": "string", "domains": "array", "urlFilter": "string", "requestHeaders": "object", "responseHeaders": "object"], ["action"])
    ]
    private static let target = ["tabId": "string", "selector": "string", "ref": "string"]
    private static let point = target.merging(["x": "number", "y": "number"]) { _, v in v }
    /// Every acting tool: instant input unless humanize=true; what changed unless changes=false.
    private static let acting = ["humanize": "boolean", "changes": "boolean"]

    private static func tool(_ name: String, _ description: String, _ properties: [String: String], _ required: [String]) -> [String: Any] {
        var fields: [String: [String: Any]] = properties.mapValues { ["type": $0] }
        fields["tabId"]?["description"] = "Exact tab UUID from tabs_list or tab_open."
        fields["splitWith"]?["description"] = "Tab UUID from tabs_list; add the new page to this tab's split, creating a split if needed."
        if name == "tab_open" {
            fields["splitWith"]?["format"] = "uuid"; fields["splitWith"]?["maxLength"] = 36
            fields["captureNetwork"]?["description"] = "Start network capture before the initial load so requests appear in page_network (default false; unavailable on Safari-engine sites)."
        }
        if name == "page_navigate" {
            fields["captureNetwork"]?["description"] = "Start network capture before navigating if not already capturing (default false preserves current capture state)."
        }
        fields["ref"]?["description"] = "Stable element ref from page_snapshot in this tab and document."
        fields["rootRef"]?["description"] = "Stable element ref from an earlier page_snapshot in this tab and document; restricts the snapshot to that node and its descendants."
        if name == "page_wait" {
            fields["selector"]?["description"] = "CSS selector in the main document. Only state=\"actionable\" requires a unique match; visible, hidden, attached and detached check the first match."
            fields["url"]?["description"] = "Exact URL (location.href) to wait for. Mutually exclusive with urlPrefix."
            fields["urlPrefix"]?["description"] = "URL prefix (location.href.startsWith) to wait for. Mutually exclusive with url."
            fields["timeoutMs"]?["description"] = "Maximum wait duration in milliseconds (0-\(waitTimeoutLimitMs), default \(waitDefaultTimeoutMs))."
        } else {
            fields["selector"]?["description"] = "CSS selector matching one element of the main document."
        }
        fields["x"]?["minimum"] = 0
        fields["x"]?["description"] = "Horizontal position in pixels of the last page_screenshot of this tab."
        fields["y"]?["minimum"] = 0
        fields["y"]?["description"] = "Vertical position in pixels of the last page_screenshot of this tab."
        if name == "page_upload" {
            fields["paths"]?["items"] = ["type": "string", "maxLength": 4096]
            fields["paths"]?["minItems"] = 1; fields["paths"]?["maxItems"] = 8
        }
        if name == "tabs_search" { fields["query"]?["maxLength"] = 256 }
        fields["targetRef"]?["maxLength"] = 100
        fields["targetRef"]?["description"] = "Stable element ref from page_snapshot in this tab and document for the drop target."
        fields["targetSelector"]?["maxLength"] = 2048
        fields["targetSelector"]?["description"] = "CSS selector matching one drop-target element of the main document."
        fields["state"]?["enum"] = ["visible", "hidden", "attached", "detached", "actionable"]
        fields["button"]?["enum"] = ["left", "right", "middle"]
        fields["level"]?["enum"] = ["all", "warning", "error"]
        fields["format"]?["enum"] = ["jpeg", "png"]
        fields["format"]?["description"] = "Image format: jpeg (default, or png when nativeResolution=true) or png."
        fields["fullPage"]?["description"] = "Capture the full scrollable document instead of the visible viewport."
        fields["nativeResolution"]?["description"] = "Capture at unscaled native backing pixels without downscaling to 1280 px (default false; defaults format to png and rejects captures over 16,384 px, 16 MP, or the inline payload limit)."
        if name == "tabs_search" {
            fields["section"]?["description"] = "Optional case-insensitive section filter: favorites, pinned or today."
        } else {
            fields["section"]?["enum"] = ["favorites", "pinned", "today"]
        }
        fields["action"]?["enum"] = name == "page_dialog" ? ["accept", "dismiss"] : name == "site_notes" ? ["get", "set", "append", "delete", "list"] : (name == "page_mock" || name == "browser_headers") ? ["set", "list", "clear"] : name == "tab_handoff" ? MCPHandoffValidation.allowedActions : ["back", "forward", "reload"]
        if name == "tab_handoff" {
            fields["handoffId"]?["format"] = "uuid"
            fields["handoffId"]?["maxLength"] = 36
            fields["reason"]?["maxLength"] = MCPHandoffValidation.maxReasonBytes
        }
        fields["days"]?["minimum"] = 1; fields["days"]?["maximum"] = 90
        fields["limit"]?["minimum"] = 1; fields["limit"]?["maximum"] = 200
        fields["humanize"]?["description"] = "Paced, curved pointer paths and key timing, like a person; default instant."
        fields["changes"]?["description"] = "false skips the report of what the action changed."
        fields["links"]?["description"] = "Include links (default true). Set false for text only."
        fields["maxChars"]?["minimum"] = 2
        fields["maxChars"]?["maximum"] = 20000
        fields["maxChars"]?["description"] = "UTF-16 units to read (default 20000)."
        if name == "page_batch" { fields["steps"]?["items"] = ["type": "object", "properties": ["tool": ["type": "string"], "arguments": ["type": "object"]], "required": ["tool"]]; fields["steps"]?["minItems"] = 1; fields["steps"]?["maxItems"] = 50 }
        if name == "page_drag" {
            fields["path"]?["items"] = ["type": "object", "properties": ["x": ["type": "number", "minimum": 0], "y": ["type": "number", "minimum": 0]], "required": ["x", "y"]]
            fields["path"]?["minItems"] = 2; fields["path"]?["maxItems"] = dragPathLimit
            fields["path"]?["description"] = "Points in pixels of the last page_screenshot of this tab, instead of ref/selector and targetRef/targetSelector."
        }
        if name == "folder_create" { fields["tabIds"]?["items"] = ["type": "string"]; fields["tabIds"]?["maxItems"] = 50 }
        if name == "page_network" {
            fields["failedOnly"]?["description"] = "Keep only requests that failed at the network layer or ended with an HTTP 4xx/5xx status (excludes pending, canceled, successful and redirect-only requests)."
            fields["resourceTypes"]?["items"] = ["type": "string", "maxLength": 32]
            fields["resourceTypes"]?["minItems"] = 1
            fields["resourceTypes"]?["maxItems"] = 20
            fields["resourceTypes"]?["description"] = "Filter list results to matching CDP resource types (case-insensitive, e.g. Fetch, XHR, Document)."
            fields["id"]?["minimum"] = 1
            fields["id"]?["maximum"] = 1_000_000_000
            fields["id"]?["description"] = "Monotonic request id from an earlier page_network list call; returns redacted headers, redirect chain, timing and initiator."
            fields["body"]?["description"] = "Include bounded, redacted UTF-8 text request and response bodies (requires id; default false)."
        }
        if name == "page_console" {
            fields["id"]?["minimum"] = 1
            fields["id"]?["maximum"] = 1_000_000_000
            fields["id"]?["description"] = "Monotonic entry id from an earlier page_console list call; returns full text, stack trace and expanded arguments."
            fields["sinceId"]?["minimum"] = 0
            fields["sinceId"]?["maximum"] = 1_000_000_000
            fields["sinceId"]?["description"] = "Only return retained entries with id greater than sinceId from this tab's current capture (not a lossless subscription). Cannot be combined with id or clear=true."
        }
        if name == "page_styles" {
            fields["properties"]?["items"] = ["type": "string", "maxLength": MCPStyles.propertyNameLimit]
            fields["properties"]?["minItems"] = 1
            fields["properties"]?["maxItems"] = MCPStyles.maxProperties
            fields["properties"]?["description"] = "Optional CSS property names (up to 50, including --* custom properties) to filter computed styles and matched rules."
            fields["box"]?["description"] = "Include the element's rendered box model (viewport-relative border-box x, y, width, height, plus padding, border, and margin edge widths in CSS pixels; default false)."
            fields["includeInherited"]?["description"] = "Include inherited CSS rules from ancestor elements (default false)."
            fields["includeUserAgent"]?["description"] = "Include browser user-agent stylesheet rules (default false)."
            fields["limit"]?["maximum"] = MCPStyles.maxRuleLimit
            fields["limit"]?["description"] = "Maximum matched rules to return (default 30, max 100)."
            fields["offset"]?["description"] = "Zero-based offset into matched rules for pagination."
        }
        if name == "page_mock" {
            fields["action"]?["description"] = "Mock action: set, list, or clear."
            fields["url"]?["maxLength"] = MCPMock.maxURLPatternBytes
            fields["url"]?["description"] = "Same-origin loopback URL or /path (optional * wildcards in path or query); required for set, optional for clear."
            fields["method"]?["enum"] = MCPMock.allowedMethods.sorted()
            fields["method"]?["description"] = "Optional HTTP method filter (default matches any method)."
            fields["status"]?["minimum"] = 200
            fields["status"]?["maximum"] = 599
            fields["status"]?["description"] = "HTTP response status code (200-599, default 200)."
            fields["body"]?["maxLength"] = MCPMock.maxBodyBytes
            fields["body"]?["description"] = "Inline UTF-8 response body (up to 64 KiB; omitted for 204/304)."
            fields["contentType"]?["maxLength"] = MCPMock.maxContentTypeBytes
            fields["contentType"]?["description"] = "Response Content-Type (defaults to application/json; charset=utf-8 when body is given)."
            fields["headers"]?["additionalProperties"] = ["type": "string"]
            fields["headers"]?["description"] = "Up to 16 response header name/value pairs (no hop-by-hop headers, Content-Length, or Host; Location must stay same-origin or /path)."
            fields["error"]?["enum"] = MCPMock.allowedErrorReasons
            fields["error"]?["description"] = "Network error reason to simulate instead of fulfilling (mutually exclusive with status, body, contentType, headers)."
        }
        if name == "browser_headers" {
            fields["action"]?["description"] = "Header rule action: set, list, or clear."
            fields["id"]?["maxLength"] = BrowserHeaders.maxRuleIDLength
            fields["id"]?["description"] = "Optional rule identifier (default \"default\" for set; optional for clear to remove a single rule instead of all)."
            fields["domains"]?["items"] = ["type": "string"]
            fields["domains"]?["minItems"] = 1
            fields["domains"]?["maxItems"] = BrowserHeaders.maxDomainsPerRule
            fields["domains"]?["description"] = "Required for action set: non-empty target domains (pass [\"*\"] for all sites, [\"*.com\"], [\"*.example.com\"], or exact hosts)."
            fields["urlFilter"]?["maxLength"] = BrowserHeaders.maxURLFilterBytes
            fields["urlFilter"]?["description"] = "Optional Chromium DNR urlFilter pattern (e.g. /api/)."
            fields["requestHeaders"]?["additionalProperties"] = ["type": ["string", "null"]]
            fields["requestHeaders"]?["description"] = "Up to 16 request header edits: string value sets/overrides the header, null removes it (transport and Cookie/Authorization headers are blocked)."
            fields["responseHeaders"]?["additionalProperties"] = ["type": ["string", "null"]]
            fields["responseHeaders"]?["description"] = "Up to 16 response header edits: string value sets/overrides the header, null removes it (transport and Set-Cookie headers are blocked)."
        }
        for key in ["width", "height"] {
            fields[key]?["minimum"] = MCPViewport.sizeRange.lowerBound; fields[key]?["maximum"] = MCPViewport.sizeRange.upperBound
        }
        fields["width"]?["description"] = "Viewport width in CSS pixels (windowless pages)."
        fields["height"]?["description"] = "Viewport height in CSS pixels (windowless pages)."
        fields["deviceScaleFactor"]?["minimum"] = MCPViewport.scaleRange.lowerBound
        fields["deviceScaleFactor"]?["maximum"] = MCPViewport.scaleRange.upperBound
        fields["deviceScaleFactor"]?["description"] = "Device pixel ratio, 1 to 4 (default 1)."
        fields["mobile"]?["description"] = "Lay the page out as a phone does: meta viewport and overlay scrollbars."
        fields["colorScheme"]?["enum"] = MCPViewport.colorSchemes
        fields["colorScheme"]?["description"] = "Emulated prefers-color-scheme: light, dark, or no-preference to follow the browser's appearance (windowless pages)."
        fields["clean"]?["description"] = "Open the windowless page in an empty profile of this connection's own instead of a space's."
        fields["reset"]?["description"] = "Go back to the standard 1280x800 viewport and the browser's color scheme."
        fields["clickCount"]?["minimum"] = 1; fields["clickCount"]?["maximum"] = 3
        if name == "tab_handoff" {
            fields["timeoutMs"]?["minimum"] = MCPHandoffValidation.minWaitTimeoutMs
            fields["timeoutMs"]?["maximum"] = MCPHandoffValidation.maxWaitTimeoutMs
            fields["timeoutMs"]?["description"] = "Wait duration in milliseconds for action=wait (\(MCPHandoffValidation.minWaitTimeoutMs)–\(MCPHandoffValidation.maxWaitTimeoutMs), default \(MCPHandoffValidation.defaultWaitTimeoutMs))."
        } else {
            fields["timeoutMs"]?["minimum"] = 0; fields["timeoutMs"]?["maximum"] = waitTimeoutLimitMs
        }
        fields["dy"]?["minimum"] = -2000; fields["dy"]?["maximum"] = 2000
        fields["dx"]?["minimum"] = -2000; fields["dx"]?["maximum"] = 2000
        fields["offset"]?["minimum"] = 0; fields["offset"]?["maximum"] = 10_000_000
        if name == "page_snapshot" {
            fields["query"]?["description"] = "Case-insensitive whitespace-separated words; every word must appear in the element's accessible name or equal its role."
            fields["offset"]?["description"] = "Zero-based offset into matching snapshot elements for pagination; use nextOffset from a truncated page_snapshot."
            fields["maxElements"]?["minimum"] = 1
            fields["maxElements"]?["maximum"] = MCPSnapshotBudget.maxElements
            fields["maxElements"]?["description"] = "Maximum matching elements to return in this page (1 to \(MCPSnapshotBudget.maxElements), default \(MCPSnapshotBudget.maxElements)); the 120,000-byte limit still applies."
            fields["compact"]?["description"] = "Return elements as [role, name, ref, attrs?] arrays with top-level columns; omits attrs when empty."
            fields["viewport"]?["description"] = "Only include rows whose layout box intersects the current viewport with positive area (default false). Filtered before offset and truncation limits; does not scroll, change focus, or guarantee unoccluded visibility or clickability."
            fields["since"]?["maxLength"] = MCPSnapshotDiff.maxCursorBytes
            fields["since"]?["description"] = "Cursor snapshotId from an earlier page_snapshot on this tab and document. With the same scope, returns unchanged: true, a delta (added, changed, removed, reordered), or a full snapshot with diffFallback (navigated, expired, scope_mismatch, truncated, changed_too_much)."
        }
        if name == "page_type" || name == "page_fill" {
            fields["text"]?["maxLength"] = MCPInputPlan.textLimit
        } else if name == "site_notes" {
            fields["text"]?["maxLength"] = siteNotesLimit
        } else if name == "page_select" {
            fields["value"]?["maxLength"] = 2048
            fields["label"]?["maxLength"] = 2048
        } else if name == "page_dialog" {
            fields["promptText"]?["maxLength"] = 10_000
        }
        fields["ref"]?["maxLength"] = 100
        fields["rootRef"]?["maxLength"] = 100
        fields["selector"]?["maxLength"] = 2048
        return ["name": name, "description": description,
                "inputSchema": ["type": "object", "properties": fields, "required": required, "additionalProperties": false],
                "annotations": ["readOnlyHint": readTools.contains(name), "destructiveHint": !readTools.contains(name), "openWorldHint": true]]
    }

    public static func validate(name: String, arguments: [String: Any]) -> Bool {
        problem(name: name, arguments: arguments) == nil
    }

    /// Why a tool call's arguments are refused, in words a client can act on; nil when they're fine.
    public static func problem(name: String, arguments: [String: Any]) -> String? {
        guard let tool = tools.first(where: { $0["name"] as? String == name }),
              let schema = tool["inputSchema"] as? [String: Any],
              let properties = schema["properties"] as? [String: [String: Any]],
              let required = schema["required"] as? [String] else { return "Unknown tool \(name)." }
        if let missing = required.first(where: { arguments[$0] == nil }) { return "\(name) needs \(missing)." }
        for (key, value) in arguments {
            guard let property = properties[key], let type = property["type"] as? String else { return "\(name) has no argument \(key)." }
            if type == "string" {
                guard let text = value as? String else { return "\(key) must be a string." }
                guard text.utf8.count <= stringLimit else { return "\(key) is over 100 KB, more than Cra takes in one argument." }
                if let options = property["enum"] as? [String], !options.contains(text) {
                    return "\(key) must be one of " + options.joined(separator: ", ") + "."
                }
            } else if type == "array" && key == "steps" {
                guard let steps = value as? [[String: Any]], (1...50).contains(steps.count),
                      steps.allSatisfy({ $0["tool"] is String && ($0["arguments"] == nil || $0["arguments"] is [String: Any]) }) else {
                    return "steps must be 1–50 objects like {\"tool\": \"page_click\", \"arguments\": {…}}."
                }
            } else if type == "array" && key == "path" {
                guard dragPath(value) != nil else { return "path must be 2–\(dragPathLimit) points like {\"x\": 10, \"y\": 20}, none negative." }
            } else if type == "array" && key == "tabIds" {
                guard let ids = value as? [String], ids.count <= 50 else { return "tabIds must be up to 50 tab IDs." }
            } else if type == "array" && key == "properties" {
                guard MCPStyles.validProperties(value) else { return MCPStyles.propertiesError }
            } else if type == "array" && key == "resourceTypes" {
                guard let types = value as? [String], (1...20).contains(types.count),
                      types.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.utf8.count <= 32 }) else {
                    return "resourceTypes must be 1–20 non-empty resource type names."
                }
            } else if type == "array" && key == "domains" {
                guard let domains = value as? [String], domains.count <= BrowserHeaders.maxDomainsPerRule else {
                    return "domains must be an array of up to \(BrowserHeaders.maxDomainsPerRule) domain strings."
                }
            } else if type == "array" {
                guard let paths = value as? [String], (1...8).contains(paths.count), paths.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\0") && $0.utf8.count <= 4096 }) else { return "paths must be 1–8 absolute file paths." }
            } else if type == "object" && key == "headers" {
                guard MCPMock.validHeadersObject(value) else { return MCPMock.headersTypeError }
            } else if type == "object" && (key == "requestHeaders" || key == "responseHeaders") {
                guard let dict = value as? [String: Any], dict.values.allSatisfy({ $0 is String || $0 is NSNull }) else {
                    return "\(key) must be an object mapping header names to strings or null."
                }
            } else if type == "boolean" {
                guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return "\(key) must be true or false." }
            } else {
                guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite,
                      type == "number" || number.doubleValue.rounded() == number.doubleValue else { return "\(key) must be a \(type == "number" ? "number" : "whole number")." }
                if let minimum = (property["minimum"] as? NSNumber)?.doubleValue, number.doubleValue < minimum {
                    return type == "number" && minimum == 0 ? "\(key) must not be negative." : "\(key) must be at least \(Int(minimum))."
                }
                if let maximum = (property["maximum"] as? NSNumber)?.doubleValue, number.doubleValue > maximum { return "\(key) must be at most \(Int(maximum))." }
                if type == "number", number.doubleValue < 0 { return "\(key) must not be negative." }
            }
        }
        if let selector = arguments["selector"] as? String, selector.isEmpty || selector.utf8.count > 2048 { return "selector must be 1–2048 bytes." }
        if let selector = arguments["targetSelector"] as? String, selector.isEmpty || selector.utf8.count > 2048 { return "targetSelector must be 1–2048 bytes." }
        if (arguments["x"] == nil) != (arguments["y"] == nil) { return "x and y go together." }
        if name == "page_drag", arguments["path"] != nil {
            if arguments["ref"] != nil || arguments["selector"] != nil || arguments["targetRef"] != nil || arguments["targetSelector"] != nil {
                return "path replaces ref, selector, targetRef and targetSelector: give one or the other."
            }
        } else if name == "page_drag" {
            let hasTargetRef = arguments["targetRef"] != nil
            let hasTargetSelector = arguments["targetSelector"] != nil
            if hasTargetRef && hasTargetSelector { return "Give one drop target: targetRef or targetSelector." }
            if !hasTargetRef && !hasTargetSelector { return "page_drag needs targetRef or targetSelector, or a path." }
            if let targetRef = arguments["targetRef"] as? String, targetRef.isEmpty || targetRef.count > 100 {
                return "targetRef is not one page_snapshot returned."
            }
        }
        if name == "page_read", let ref = arguments["ref"] as? String {
            if arguments["selector"] != nil { return "Give one target: ref or selector." }
            if arguments["maxChars"] != nil || arguments["links"] != nil { return "maxChars and links don't go with ref." }
            if arguments["offset"] != nil { return "offset doesn't go with ref." }
            if ref.isEmpty || ref.count > 100 { return "ref is not one page_snapshot returned." }
        }
        if name == "page_snapshot" {
            if let rootRef = arguments["rootRef"] as? String, rootRef.isEmpty || rootRef.count > 100 {
                return "rootRef is not one page_snapshot returned."
            }
            if arguments["rootRef"] != nil, arguments["selector"] != nil {
                return "Give one scope: rootRef or selector."
            }
            if let since = arguments["since"] as? String, !MCPSnapshotDiff.isValidCursorArgument(since) {
                return "since is not a snapshotId page_snapshot returned."
            }
        }
        if name == "page_wait" {
            if let text = arguments["text"] as? String, text.isEmpty { return "text must not be empty." }
            if let notText = arguments["notText"] as? String, notText.isEmpty { return "notText must not be empty." }
            if let title = arguments["title"] as? String, title.isEmpty { return "title must not be empty." }
            if let url = arguments["url"] as? String, url.isEmpty { return "url must not be empty." }
            if let urlPrefix = arguments["urlPrefix"] as? String, urlPrefix.isEmpty { return "urlPrefix must not be empty." }
            if arguments["url"] != nil && arguments["urlPrefix"] != nil { return "Give one URL condition: url or urlPrefix." }
        }
        if name == "page_console" {
            if arguments["id"] != nil,
               arguments["level"] != nil || arguments["clear"] != nil || arguments["sinceId"] != nil {
                return "id doesn't go with level, clear or sinceId."
            }
            if arguments["sinceId"] != nil, arguments["clear"] as? Bool == true {
                return "sinceId doesn't go with clear=true."
            }
        }
        if name == "page_network" {
            if arguments["id"] != nil,
               arguments["writesOnly"] != nil || arguments["failedOnly"] != nil || arguments["clear"] != nil || arguments["resourceTypes"] != nil {
                return "id doesn't go with writesOnly, failedOnly, clear or resourceTypes."
            }
            if arguments["id"] == nil, arguments["body"] != nil {
                return "body needs id."
            }
        }
        if name == "page_screenshot", let issue = MCPScreenshot.problem(arguments: arguments) { return issue }
        if name == "page_styles", let issue = MCPStyles.problem(arguments: arguments) { return issue }
        if name == "page_mock", let issue = MCPMock.problem(arguments: arguments) { return issue }
        if name == "browser_headers", let issue = BrowserHeaders.problem(arguments: arguments) { return issue }
        if inputTools.contains(name), !(name == "page_drag" && arguments["path"] != nil) {
            let count = (arguments["selector"] == nil ? 0 : 1) + (arguments["ref"] == nil ? 0 : 1) + (arguments["x"] == nil ? 0 : 1)
            if count > 1 { return "Give one target: ref, selector or x/y." }
            if count == 0 && !untargetedTools.contains(name) { return "\(name) needs a target: " + (pointTools.contains(name) ? "ref, selector or x/y." : "ref or selector.") }
            if let ref = arguments["ref"] as? String, ref.isEmpty || ref.count > 100 { return "ref is not one page_snapshot returned." }
            if let text = arguments["text"] as? String, !MCPInputPlan.validText(text) {
                return "text must be at most \(MCPInputPlan.textLimit) characters without control characters other than newline."
            }
        }
        if let key = arguments["key"] as? String, !MCPInputPlan.pressable(key) { return "key \(key) is not a key name or a single typeable character." }
        if let modifiers = arguments["modifiers"] as? String, modifierFlags(modifiers) == nil { return "modifiers must be Shift, Control, Alt or Meta joined by +." }
        if let value = arguments["value"] as? String, value.utf8.count > 2048 { return "value is too long." }
        if let label = arguments["label"] as? String, label.utf8.count > 2048 { return "label is too long." }
        if name == "page_select", (arguments["value"] == nil) == (arguments["label"] == nil) { return "page_select needs value or label (one of them)." }
        if name == "tab_open", let splitWith = arguments["splitWith"] as? String,
           splitWith.count != 36 || UUID(uuidString: splitWith) == nil {
            return "splitWith must be a tab ID from tabs_list."
        }
        if name == "tab_open", arguments["splitWith"] != nil, arguments["windowless"] as? Bool == true {
            return "splitWith cannot be combined with windowless=true."
        }
        if let issue = MCPViewport.problem(name: name, arguments: arguments) { return issue }
        if name == "page_scroll", (arguments["dy"] as? NSNumber)?.doubleValue ?? 0 == 0, (arguments["dx"] as? NSNumber)?.doubleValue ?? 0 == 0 { return "page_scroll needs a nonzero dy or dx." }
        if arguments["state"] != nil, arguments["selector"] == nil { return "state needs a selector." }
        if let text = arguments["promptText"] as? String, text.utf8.count > 10_000 { return "promptText is too long." }
        if name == "site_notes", let text = arguments["text"] as? String, text.utf8.count > siteNotesLimit { return "Notes are at most 8 KB a site." }
        if name == "site_notes", ["set", "append"].contains(arguments["action"] as? String ?? ""), arguments["text"] == nil { return "site_notes \(arguments["action"] as! String) needs text." }
        if name == "tabs_search", let query = arguments["query"] as? String {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "query must not be empty." }
            if query.count > 256 { return "query must be at most 256 characters." }
        }
        if name == "tabs_search", let section = arguments["section"] as? String,
           !["favorites", "pinned", "today"].contains(where: { $0.caseInsensitiveCompare(section) == .orderedSame }) {
            return "section must be one of favorites, pinned or today."
        }
        if let issue = MCPHandoffValidation.problem(name: name, arguments: arguments) { return issue }
        if name == "tab_update", arguments.count == 1 { return "tab_update needs title, sleep or muted." }
        if name == "tab_move", arguments.count == 1 { return "tab_move needs space, section, folder or after." }
        return nil
    }

    /// The most points a page_drag path takes.
    public static let dragPathLimit = 200

    /// A page_drag path's points (screenshot pixels), or nil when it isn't 2–200 finite, non-negative {x, y}.
    public static func dragPath(_ value: Any?) -> [CGPoint]? {
        guard let items = value as? [[String: Any]], (2...dragPathLimit).contains(items.count) else { return nil }
        var points: [CGPoint] = []
        for item in items {
            guard item.count == 2, let x = item["x"] as? NSNumber, let y = item["y"] as? NSNumber,
                  CFGetTypeID(x) != CFBooleanGetTypeID(), CFGetTypeID(y) != CFBooleanGetTypeID(),
                  x.doubleValue.isFinite, y.doubleValue.isFinite, x.doubleValue >= 0, y.doubleValue >= 0 else { return nil }
            points.append(CGPoint(x: x.doubleValue, y: y.doubleValue))
        }
        return points
    }

    public static func modifierFlags(_ value: String) -> Int? {
        let flags = ["Alt": 1, "Control": 2, "Meta": 4, "Shift": 8]
        let parts = value.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, Set(parts).count == parts.count, parts.allSatisfy({ flags[$0] != nil }) else { return nil }
        return parts.reduce(0) { $0 | flags[$1]! }
    }

    /// What a call gets while Cra asks the user to allow its agent; `cra` waits and tries again while it does.
    public static func askingMessage(_ name: String) -> String {
        "Cra is asking the user to allow \(name). Wait for their answer, then try again."
    }

    /// The `_meta` key that marks the answer as Cra asking the user. `cra` retries on the key alone, never on the words,
    /// which a page could put in an error of its own (an exception's text) to have a call repeated.
    public static let askingKey = "cra/asking"

    /// The answer to a call while Cra asks the user to allow its agent.
    public static func asking(_ name: String) -> [String: Any] {
        var result = content(askingMessage(name), failed: true)
        result["_meta"] = [askingKey: true]
        return result
    }

    /// Whether a reply line is Cra asking the user (asking(_:)).
    public static func isAsking(reply line: Data) -> Bool {
        let reply = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
        let meta = (reply?["result"] as? [String: Any])?["_meta"] as? [String: Any]
        return meta?[askingKey] as? Bool == true
    }

    public static func responseTimeout(_ data: Data) -> Double {
        let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let params = request?["params"] as? [String: Any]
        let name = params?["name"] as? String ?? ""
        guard request?["method"] as? String == "tools/call" else { return 20 }
        let arguments = params?["arguments"] as? [String: Any] ?? [:]
        if name == "page_screenshot" {
            return MCPScreenshot.parse(arguments)?.isExtended == true ? 120 : 20
        }
        if name == "page_wait" { return waitResponseTimeout }
        if name == "tab_handoff", arguments["action"] as? String == "wait" {
            return MCPHandoffValidation.waitResponseTimeout(arguments: arguments)
        }
        return name == "page_batch" ? 600 : inputTools.contains(name) || name == "page_pdf" ? 120 : 20
    }

    public static func navigable(_ value: String) -> Bool {
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else { return false }
        return true
    }

    /// Agent connections open at once. Each agent session holds one for as long as it runs,
    /// mostly idle (a Claude Code session from launch, Codex two per process), so eight
    /// turned away the ninth session of an ordinary day (#459).
    public static let clientLimit = 32
    /// JSON-RPC error code of the answer that turns a connection away past clientLimit.
    public static let fullCode = -32001
    public static let fullMessage = "Cra already has \(clientLimit) agent connections open. Close an agent session you aren't using, then reconnect."

    /// What a connection past clientLimit gets for its first message: an error that says why,
    /// with that request's id so the agent shows it (null when the message had none).
    public static func fullReply(to line: Data) -> Data {
        let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
        let id = request?["id"].flatMap { $0 is NSNull ? nil : $0 } ?? NSNull()
        return (try? JSONSerialization.data(withJSONObject: error(id: id, code: fullCode, message: fullMessage), options: [.sortedKeys])) ?? Data()
    }

    /// The message of a fullReply, so the bridge can also say it on stderr; nil for any other line.
    public static func fullMessage(in line: Data) -> String? {
        guard let reply = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let error = reply["error"] as? [String: Any], error["code"] as? Int == fullCode else { return nil }
        return error["message"] as? String
    }

    public static func error(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    public static func result(id: Any, value: Any) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": value]
    }

    public static func content(_ text: String, failed: Bool = false) -> [String: Any] {
        guard text.utf8.count <= 200_000 else {
            return ["content": [["type": "text", "text": "Result exceeds 200,000 UTF-8 bytes. Request a smaller selection."]], "isError": true]
        }
        return ["content": [["type": "text", "text": text]], "isError": failed]
    }

    /// Appends a trailing notice to `content` (for MCP clients and plain-text CLI) and records it in
    /// `structuredContent.notices` so `cra --json` can strip the duplicate trailing text block without losing it.
    public static func attachingNotice(_ notice: String, to result: [String: Any]) -> [String: Any] {
        var updated = result
        var items = (updated["content"] as? [[String: Any]]) ?? []
        items.append(["type": "text", "text": notice])
        updated["content"] = items
        var structured = (updated["structuredContent"] as? [String: Any]) ?? [:]
        var notices = (structured["notices"] as? [String]) ?? []
        notices.append(notice)
        structured["notices"] = notices
        updated["structuredContent"] = structured
        return updated
    }
}
