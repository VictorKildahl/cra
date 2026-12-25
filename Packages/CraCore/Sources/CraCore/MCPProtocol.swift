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
    /// Maximum UTF-8 bytes accepted for `page_network` `urlFilter` (matches `MCPNetworkLog.maxURLFilterBytes`).
    public static let networkURLFilterLimit = 512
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
        tool("tabs_list", "List tabs in sidebar order + windowless pages. owned: this session's (ownedOnly=true filters); active: screen tab; selected: window tab; splitId/splitPaneIndex/splitPaneCount; openerTabId; dialog: JS alert/confirm/prompt (page_dialog); blocker: non-JS prompt/external app (read-only).", ["ownedOnly": "boolean"], []),
        tool("tabs_search", "Search open tabs (all query words in title/URL); exact case-insensitive filters. Sidebar order; limit default 50, max 200.", ["query": "string", "space": "string", "folder": "string", "section": "string", "limit": "integer"], ["query"]),
        tool("tab_open", "Open an HTTP(S) tab, signed in, in the background (current or named space). splitWith adds a split pane (inherits space; needs select=true if target visible; incompatible with windowless). select focuses tab/pane; activate brings Cra forward. windowless=true opens a hidden page (max 8/conn, 24 total, closes on disconnect, no extensions, default 1280x800; page_viewport edits later). clean=true uses an empty profile (no cookies, storage, extensions, space or handoffCapable). handoffCapable=true (windowless, no clean) enables tab_handoff. captureNetwork=true logs requests from initial load. Show what agents do forces a sidebar tab, selected or behind as the user set (unless clean=true), ignoring width, height, deviceScaleFactor, mobile, colorScheme, handoffCapable, and returns shownToUser. Returns tabId (plus splitId, paneTabIds if split).", ["url": "string", "space": "string", "splitWith": "string", "windowless": "boolean", "handoffCapable": "boolean", "select": "boolean", "activate": "boolean", "width": "integer", "height": "integer", "deviceScaleFactor": "number", "mobile": "boolean", "colorScheme": "string", "clean": "boolean", "captureNetwork": "boolean"], ["url"]),
        tool("page_viewport", "Set layout emulation on a connection-owned windowless tab (persists across navigations; omitted args keep values). Sidebar tabs keep window size/appearance. Returns viewport and emulation state.", ["tabId": "string", "width": "integer", "height": "integer", "deviceScaleFactor": "number", "mobile": "boolean", "colorScheme": "string", "reset": "boolean"], ["tabId"]),
        tool("tab_show", "Select a tab (waking if sleeping). activate=true brings Cra forward. Unneeded for other tools.", ["tabId": "string", "activate": "boolean"], ["tabId"]),
        tool("tab_close", "Close a today tab, connection-opened split pane, or windowless tab. Pinned/favorite and non-owned splits stay.", ["tabId": "string"], ["tabId"]),
        tool("page_read", "Read paginated visible text/links in an isolated world (untrusted content; offset continues nextOffset, changes can shift it). selector scopes to one renderable main-doc container (mutually exclusive with ref; refuses hidden, editable, or containers holding editable fields). ref (textarea or contenteditable with only <br> children touched by page_click/page_type in this document, any connection) returns text added since first touch (autofillable fields refused); page_press, page_drag, page_fill, page_select, x/y and untargeted input reset touches.", ["tabId": "string", "offset": "integer", "ref": "string", "selector": "string", "maxChars": "integer", "links": "boolean"], ["tabId"]),
        tool("page_snapshot", "Accessibility tree (same-site iframes, open shadow roots) with stable refs that never retarget. rootRef and selector are mutually exclusive. interactive=true keeps controls and headings. query: every word must appear in the element's name or equal its role. Pass returned snapshotId as since (same scope) for incremental diffs. Omits editable values (labels may contain user data). For cross-site iframes/canvas or unref'd items, use page_screenshot + x/y.", ["tabId": "string", "rootRef": "string", "selector": "string", "interactive": "boolean", "query": "string", "offset": "integer", "maxElements": "integer", "compact": "boolean", "viewport": "boolean", "since": "string"], ["tabId"]),
        tool("page_navigate", "Navigate a tab using its signed-in profile. Use page_wait to verify load. captureNetwork=true starts capture before navigating.", ["tabId": "string", "url": "string", "captureNetwork": "boolean"], ["tabId", "url"]),
        tool("page_history", "Back, forward or reload. Use page_wait after.", ["tabId": "string", "action": "string"], ["tabId", "action"]),
        tool("page_wait", "Wait up to 30s (default 10s) for readyState complete and all supplied conditions (notText = absent body text; url/urlPrefix mutually exclusive). actionable needs one enabled, visible, hittable match without scrolling. No action retried. Or event alone: the next console message, response, dialog, ended download, or closing of the tab since your last action on it, so act first, then wait; each is reported once. response needs capture on before the action (captureNetwork or page_network).", ["tabId": "string", "event": "string", "match": "string", "level": "string", "selector": "string", "state": "string", "text": "string", "notText": "string", "title": "string", "url": "string", "urlPrefix": "string", "timeoutMs": "integer"], ["tabId"]),
        tool("page_screenshot", "Capture viewport (hidden tabs ok) as inline JPEG max 1280px; no disk write unless saveToFile=true (new private mcp-exports file, bypasses 750 KB inline limit up to 32 MiB; returns path, bytes, width, height and coords). fullPage is mutually exclusive with ref/selector (same-site iframes/open shadow roots ok). nativeResolution=true defaults format to png (max 16,384 px / 16 MP). Only viewport screenshots update x/y coords for page_click, page_hover, page_scroll, page_upload, page_drag.", ["tabId": "string", "fullPage": "boolean", "ref": "string", "selector": "string", "format": "string", "nativeResolution": "boolean", "saveToFile": "boolean"], ["tabId"]),
        tool("page_pdf", "Print page to a new private PDF in mcp-exports. Never overwrites.", ["tabId": "string"], ["tabId"]),
        tool("page_evaluate", "Run JS for inspection/scripting. Never use JS clicks or value assignment; use input tools.", ["tabId": "string", "expression": "string"], ["tabId", "expression"]),
        tool("page_click", "Click with Chromium mouse events (ref/selector checked visible & uncovered, or x/y for iframes/canvas). clickCount 2 double-clicks; modifiers like Meta or Shift+Alt. Returns what changed (URL, title, elements/refs, form posts).", point.merging(["button": "string", "clickCount": "integer", "modifiers": "string"].merging(acting) { _, v in v }) { _, v in v }, ["tabId"]),
        tool("page_hover", "Move pointer to ref, selector or x/y without clicking.", point.merging(["humanize": "boolean"]) { _, v in v }, ["tabId"]),
        tool("page_scroll", "Wheel-scroll at ref, selector or x/y (default: viewport center); nonzero dy or dx.", point.merging(["dy": "integer", "dx": "integer", "humanize": "boolean"]) { _, v in v }, ["tabId"]),
        tool("page_type", "Type text via keyboard events (clicks unfocused target; appends on touched field; no target uses focus for rich editors/iframes). <=20k chars (<=100 key-by-key); \\n presses Enter.", target.merging(["text": "string"].merging(acting) { _, v in v }) { _, v in v }, ["tabId", "text"]),
        tool("page_fill", "Replace field/editor content (select all, clear, type; empty clears; <=20k chars). Direct values for date, time, datetime-local, month, week, color, range. One ref or selector required.", target.merging(["text": "string"].merging(acting) { _, v in v }) { _, v in v }, ["tabId", "text"]),
        tool("page_press", "Press key with optional +-joined modifiers (Shift/Control/Alt/Meta): Enter, Tab, Escape, arrows, Backspace, Delete, Home, End, PageUp, PageDown, Space, F1-F12, or one char; Mac editing shortcuts supported. Omit target for focus.", target.merging(["key": "string", "modifiers": "string"].merging(acting) { _, v in v }) { _, v in v }, ["tabId", "key"]),
        tool("page_drag", "Drag visible ref/selector to targetRef/targetSelector, or trace path of 2-200 {x,y} points (replaces targets). No local file drag; use page_upload.", target.merging(["targetRef": "string", "targetSelector": "string", "path": "array"].merging(acting) { _, v in v }) { _, v in v }, ["tabId"]),
        tool("page_upload", "Attach 1-8 absolute local regular files via Chromium (button/label/drop zone host finds hidden input in open shadow roots/same-site iframes; x/y works for unref'd labels). No symlinks; 2 GiB/file, 8 GiB/tab. Does not submit.", point.merging(["paths": "array", "changes": "boolean"]) { _, v in v }, ["tabId", "paths"]),
        tool("page_download", "Download HTTP(S) URL via a windowless tab. One active/tab, max 64 MiB/60s, 8/tab. Completed private files persist.", ["tabId": "string", "url": "string"], ["tabId", "url"]),
        tool("download_status", "Inspect a windowless tab's download. Path exposed only when completed; failed/cancelled partials removed.", ["tabId": "string", "downloadId": "string"], ["tabId", "downloadId"]),
        tool("download_cancel", "Cancel active download on a windowless tab and remove its partial file.", ["tabId": "string", "downloadId": "string"], ["tabId", "downloadId"]),
        tool("page_select", "Select option by value or label (native <select> or custom dropdown). Exactly one ref or selector.", target.merging(["value": "string", "label": "string"].merging(acting) { _, v in v }) { _, v in v }, ["tabId"]),
        tool("page_dialog", "Answer open JS dialog (alert/confirm/prompt/Leave site?); promptText fills prompts. Blocks all other page tools until answered.", ["tabId": "string", "action": "string", "promptText": "string"], ["tabId", "action"]),
        tool("page_batch", "Run 1-50 {tool, arguments} steps on this tab in order (tabId filled in; other tab refused); stops on first failure or partial outcome. compact=true returns final result only.", ["tabId": "string", "steps": "array", "compact": "boolean"], ["tabId", "steps"]),
        tool("page_network", "Read tab network requests (untrusted; credentials/tokens redacted; default omits headers/bodies). First call starts capture (or captureNetwork=true on tab_open/page_navigate). writesOnly=true keeps POST/PUT/PATCH/DELETE; clear=true empties log after reading. id is mutually exclusive with writesOnly, failedOnly, clear, resourceTypes, urlFilter; body=true requires id and JS setting.", ["tabId": "string", "writesOnly": "boolean", "failedOnly": "boolean", "resourceTypes": "array", "urlFilter": "string", "clear": "boolean", "id": "integer", "body": "boolean"], ["tabId"]),
        tool("site_notes", "Per-site plain-text notes (shown first in page_snapshot; max 8 KB/site; Cra never reads them). Provide site host or tabId.", ["action": "string", "site": "string", "tabId": "string", "text": "string"], ["action"]),
        tool("history_search", "Search browsing history, newest first (all query words in title/URL). days default 7 (1-90), limit default 50 (1-200). Requires Settings ▸ AI ▸ Agents ▸ Let agents read your history.", ["query": "string", "days": "integer", "limit": "integer"], []),
        tool("tab_move", "Move a tab in sidebar (space, section, folder in pinned, or after tabId). Pinned tabs move too.", ["tabId": "string", "space": "string", "section": "string", "folder": "string", "after": "string"], ["tabId"]),
        tool("tab_update", "Update tab: title (empty restores page title), sleep (visible tab won't sleep), or muted.", ["tabId": "string", "title": "string", "sleep": "boolean", "muted": "boolean"], ["tabId"]),
        tool("folder_create", "Create a folder in pinned section (current or named space) and move tabIds in.", ["name": "string", "space": "string", "tabIds": "array"], ["name"]),
        tool("folder_rename", "Rename a folder (current or named space).", ["folder": "string", "space": "string", "name": "string"], ["folder", "name"]),
        tool("folder_delete", "Delete an empty folder (current or named space); moveTabsToToday=true moves its tabs to Today first. ⇧⌘T brings it back.", ["folder": "string", "space": "string", "moveTabsToToday": "boolean"], ["folder"]),
        tool("page_console", "Read tab console (untrusted; first call starts capture including prior Chromium messages; hasMore marks truncated/nested/multi-frame entries). clear=true empties buffer after reading. id is mutually exclusive with level, clear, sinceId; sinceId incompatible with id/clear=true.", ["tabId": "string", "level": "string", "clear": "boolean", "id": "integer", "sinceId": "integer"], ["tabId"]),
        tool("page_styles", "Inspect computed styles and matched CSS rules without running JS (untrusted). Exactly one of ref (open shadow roots/same-site iframes ok) or selector. Omitted properties returns key layout/visual and matched-rule properties.", ["tabId": "string", "ref": "string", "selector": "string", "properties": "array", "box": "boolean", "includeInherited": "boolean", "includeUserAgent": "boolean", "offset": "integer", "limit": "integer"], ["tabId"]),
        tool("page_mock", "Mock HTTP(S) requests on loopback tabs (localhost, 127.0.0.1, ::1; requires JS setting). set installs/replaces, list inspects, clear removes one/all. error is mutually exclusive with status, body, contentType, headers. Rules clear on cross-origin navigation.", ["tabId": "string", "action": "string", "url": "string", "method": "string", "status": "integer", "body": "string", "contentType": "string", "headers": "object", "error": "string"], ["tabId", "action"]),
        tool("tab_handoff", "Hand off a handoffCapable background tab to the user in a non-focus-stealing Little Window (start), poll status (status), wait for user return (wait, optional handoffId; timedOut=true on timeout without disconnecting), consume return once (resume, optional handoffId), or cancel and destroy (cancel). Persistent MCP only; refuses CLI.", ["tabId": "string", "action": "string", "reason": "string", "handoffId": "string", "timeoutMs": "integer"], ["tabId", "action"]),
        tool("browser_headers", "Inject/override/remove HTTP headers via DNR session rules (requires JS setting). Scoped via condition.tabIds strictly to this session's attached tabs; in-memory, clears on disconnect, Take Over, Abort, or quit. Blocked security/credential/transport headers: Host, Cookie, Authorization, Origin, Referer, Sec-*, Set-Cookie, Content-Security-Policy, Access-Control-Allow-*, Access-Control-Expose-Headers, X-Frame-Options, X-Content-Type-Options, Permissions-Policy, Strict-Transport-Security, Cross-Origin-*, Clear-Site-Data, Location, Refresh, etc. Reports wire mismatches and Abort proactively.", ["action": "string", "id": "string", "domains": "array", "urlFilter": "string", "requestHeaders": "object", "responseHeaders": "object"], ["action"]),
        tool("browser_repl", "Run async JS via cra.<tool>(), cra.sleep, cra.help(), args & state (sandboxed; REPL setting).", ["code": "string", "args": "object", "reset": "boolean", "timeoutMs": "integer"], ["code"])
    ]
    private static let target = ["tabId": "string", "selector": "string", "ref": "string"]
    private static let point = target.merging(["x": "number", "y": "number"]) { _, v in v }
    /// Every acting tool: instant input unless humanize=true; what changed unless changes=false.
    private static let acting = ["humanize": "boolean", "changes": "boolean"]

    private static func tool(_ name: String, _ description: String, _ properties: [String: String], _ required: [String]) -> [String: Any] {
        var fields: [String: [String: Any]] = properties.mapValues { ["type": $0] }
        fields["tabId"]?["description"] = "Tab UUID."
        fields["splitWith"]?["description"] = "Tab UUID to split beside."
        if name == "tab_open" {
            fields["splitWith"]?["format"] = "uuid"; fields["splitWith"]?["maxLength"] = 36
            fields["captureNetwork"]?["description"] = "Capture requests before initial load (default false; no Safari engine)."
        }
        if name == "page_navigate" {
            fields["captureNetwork"]?["description"] = "Start capture before navigating (default false keeps current state)."
        }
        fields["ref"]?["description"] = "Snapshot ref."
        fields["rootRef"]?["description"] = "Snapshot ref to scope subtree."
        if name == "page_wait" {
            fields["selector"]?["description"] = "Main-doc CSS selector; actionable needs unique match, others check first."
            fields["url"]?["description"] = "Exact location.href (mutually exclusive with urlPrefix)."
            fields["urlPrefix"]?["description"] = "location.href prefix (mutually exclusive with url)."
            fields["timeoutMs"]?["description"] = "Max wait ms (0-\(waitTimeoutLimitMs), default \(waitDefaultTimeoutMs))."
            fields["event"]?["enum"] = MCPEventWait.Kind.allCases.map(\.rawValue)
            fields["event"]?["description"] = "Wait for an event; other conditions don't go with it."
            fields["match"]?["description"] = "Case-insensitive part of the console text, response URL or dialog message."
            fields["match"]?["maxLength"] = MCPEventWait.matchLimit
        } else {
            fields["selector"]?["description"] = "Main-doc CSS selector for one element."
        }
        fields["x"]?["minimum"] = 0
        fields["x"]?["description"] = "Screenshot X px."
        fields["y"]?["minimum"] = 0
        fields["y"]?["description"] = "Screenshot Y px."
        if name == "page_upload" {
            fields["paths"]?["items"] = ["type": "string", "maxLength": 4096]
            fields["paths"]?["minItems"] = 1; fields["paths"]?["maxItems"] = 8
        }
        if name == "tabs_search" { fields["query"]?["maxLength"] = 256 }
        fields["targetRef"]?["maxLength"] = 100
        fields["targetRef"]?["description"] = "Drop-target snapshot ref."
        fields["targetSelector"]?["maxLength"] = 2048
        fields["targetSelector"]?["description"] = "Main-doc CSS selector for one drop target."
        fields["state"]?["enum"] = ["visible", "hidden", "attached", "detached", "actionable"]
        fields["button"]?["enum"] = ["left", "right", "middle"]
        fields["level"]?["enum"] = ["all", "warning", "error"]
        fields["format"]?["enum"] = ["jpeg", "png"]
        fields["format"]?["description"] = "jpeg (default) or png (default if nativeResolution)."
        fields["fullPage"]?["description"] = "Capture full scrollable document."
        fields["nativeResolution"]?["description"] = "Unscaled native pixels; defaults format to png (max 16,384 px / 16 MP; inline cap unless saveToFile)."
        if name == "tabs_search" {
            fields["section"]?["description"] = "favorites, pinned or today (case-insensitive)."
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
        fields["humanize"]?["description"] = "Paced input (default instant)."
        fields["changes"]?["description"] = "false omits change report."
        fields["links"]?["description"] = "Include links (default true)."
        fields["maxChars"]?["minimum"] = 2
        fields["maxChars"]?["maximum"] = 20000
        fields["maxChars"]?["description"] = "UTF-16 limit (default 20000)."
        if name == "page_batch" { fields["steps"]?["items"] = ["type": "object", "properties": ["tool": ["type": "string"], "arguments": ["type": "object"]], "required": ["tool"]]; fields["steps"]?["minItems"] = 1; fields["steps"]?["maxItems"] = 50 }
        if name == "page_drag" {
            fields["path"]?["items"] = ["type": "object", "properties": ["x": ["type": "number", "minimum": 0], "y": ["type": "number", "minimum": 0]], "required": ["x", "y"]]
            fields["path"]?["minItems"] = 2; fields["path"]?["maxItems"] = dragPathLimit
            fields["path"]?["description"] = "2-200 {x,y} screenshot px points (replaces targets)."
        }
        if name == "folder_create" { fields["tabIds"]?["items"] = ["type": "string"]; fields["tabIds"]?["maxItems"] = 50 }
        if name == "page_network" {
            fields["failedOnly"]?["description"] = "Network failures and final HTTP 4xx/5xx only."
            fields["resourceTypes"]?["items"] = ["type": "string", "maxLength": 32]
            fields["resourceTypes"]?["minItems"] = 1
            fields["resourceTypes"]?["maxItems"] = 20
            fields["resourceTypes"]?["description"] = "CDP ResourceType filter (case-insensitive)."
            fields["urlFilter"]?["maxLength"] = networkURLFilterLimit
            fields["urlFilter"]?["description"] = "Case-insensitive URL substring."
            fields["id"]?["minimum"] = 1
            fields["id"]?["maximum"] = 1_000_000_000
            fields["id"]?["description"] = "Request id for redacted headers, redirects, timing and initiator."
            fields["body"]?["description"] = "Include redacted UTF-8 bodies (needs id, JS setting; default false)."
        }
        if name == "page_console" {
            fields["id"]?["minimum"] = 1
            fields["id"]?["maximum"] = 1_000_000_000
            fields["id"]?["description"] = "Entry id for full text, stack and args."
            fields["sinceId"]?["minimum"] = 0
            fields["sinceId"]?["maximum"] = 1_000_000_000
            fields["sinceId"]?["description"] = "Retained entries with id > sinceId (not lossless; not with id/clear)."
        }
        if name == "page_styles" {
            fields["properties"]?["items"] = ["type": "string", "maxLength": MCPStyles.propertyNameLimit]
            fields["properties"]?["minItems"] = 1
            fields["properties"]?["maxItems"] = MCPStyles.maxProperties
            fields["properties"]?["description"] = "CSS property filter (up to 50, including --*)."
            fields["box"]?["description"] = "Include border-box rect and edge widths px (default false)."
            fields["includeInherited"]?["description"] = "Include inherited rules (default false)."
            fields["includeUserAgent"]?["description"] = "Include UA rules (default false)."
            fields["limit"]?["maximum"] = MCPStyles.maxRuleLimit
            fields["limit"]?["description"] = "Max rules (default 30, max 100)."
            fields["offset"]?["description"] = "Rule pagination offset."
        }
        if name == "page_mock" {
            fields["action"]?["description"] = "set, list or clear."
            fields["url"]?["maxLength"] = MCPMock.maxURLPatternBytes
            fields["url"]?["description"] = "Same-origin URL or /path (* wildcard); req for set, opt for clear."
            fields["method"]?["enum"] = MCPMock.allowedMethods.sorted()
            fields["method"]?["description"] = "HTTP method filter (default any)."
            fields["status"]?["minimum"] = 200
            fields["status"]?["maximum"] = 599
            fields["status"]?["description"] = "HTTP status (default 200)."
            fields["body"]?["maxLength"] = MCPMock.maxBodyBytes
            fields["body"]?["description"] = "UTF-8 body (<=64 KiB; omit on 204/304)."
            fields["contentType"]?["maxLength"] = MCPMock.maxContentTypeBytes
            fields["contentType"]?["description"] = "Default application/json; charset=utf-8."
            fields["headers"]?["additionalProperties"] = ["type": "string"]
            fields["headers"]?["description"] = "Up to 16 headers (no hop-by-hop/Content-Length/Host; same-origin Location)."
            fields["error"]?["enum"] = MCPMock.allowedErrorReasons
            fields["error"]?["description"] = "Simulate error instead of status/body/contentType/headers."
        }
        if name == "browser_headers" {
            fields["action"]?["description"] = "set, list or clear."
            fields["id"]?["maxLength"] = BrowserHeaders.maxRuleIDLength
            fields["id"]?["description"] = "Rule id (default \"default\"; clear removes one)."
            fields["domains"]?["items"] = ["type": "string"]
            fields["domains"]?["minItems"] = 1
            fields["domains"]?["maxItems"] = BrowserHeaders.maxDomainsPerRule
            fields["domains"]?["description"] = "Target domains for set ([\"*\"], [\"*.com\"], [\"*.example.com\"], exact)."
            fields["urlFilter"]?["maxLength"] = BrowserHeaders.maxURLFilterBytes
            fields["urlFilter"]?["description"] = "DNR urlFilter (e.g. /api/)."
            fields["requestHeaders"]?["additionalProperties"] = ["type": ["string", "null"]]
            fields["requestHeaders"]?["description"] = "Up to 16 edits (string sets, null removes; blocked security/transport/auth)."
            fields["responseHeaders"]?["additionalProperties"] = ["type": ["string", "null"]]
            fields["responseHeaders"]?["description"] = "Up to 16 edits (string sets, null removes; blocked security/transport/Set-Cookie)."
        }
        for key in ["width", "height"] {
            fields[key]?["minimum"] = MCPViewport.sizeRange.lowerBound; fields[key]?["maximum"] = MCPViewport.sizeRange.upperBound
        }
        fields["width"]?["description"] = "Viewport width px (windowless)."
        fields["height"]?["description"] = "Viewport height px (windowless)."
        fields["deviceScaleFactor"]?["minimum"] = MCPViewport.scaleRange.lowerBound
        fields["deviceScaleFactor"]?["maximum"] = MCPViewport.scaleRange.upperBound
        fields["deviceScaleFactor"]?["description"] = "Pixel ratio 1-4 (default 1)."
        fields["mobile"]?["description"] = "Phone layout (meta viewport, overlay scrollbars)."
        fields["colorScheme"]?["enum"] = MCPViewport.colorSchemes
        fields["colorScheme"]?["description"] = "Emulated color scheme (windowless)."
        fields["clean"]?["description"] = "Empty isolated profile (windowless)."
        if name != "browser_repl" {
            fields["reset"]?["description"] = "Reset to 1280x800 and browser color scheme."
        }
        fields["clickCount"]?["minimum"] = 1; fields["clickCount"]?["maximum"] = 3
        if name == "tab_handoff" {
            fields["timeoutMs"]?["minimum"] = MCPHandoffValidation.minWaitTimeoutMs
            fields["timeoutMs"]?["maximum"] = MCPHandoffValidation.maxWaitTimeoutMs
            fields["timeoutMs"]?["description"] = "Wait ms for action=wait (\(MCPHandoffValidation.minWaitTimeoutMs)-\(MCPHandoffValidation.maxWaitTimeoutMs), default \(MCPHandoffValidation.defaultWaitTimeoutMs))."
        } else if name == "browser_repl" {
            fields["code"]?["maxLength"] = MCPReplLimits.maxCodeBytes
            fields["timeoutMs"]?["minimum"] = MCPReplLimits.minTimeoutMs
            fields["timeoutMs"]?["maximum"] = MCPReplLimits.maxTimeoutMs
        } else {
            fields["timeoutMs"]?["minimum"] = 0; fields["timeoutMs"]?["maximum"] = waitTimeoutLimitMs
        }
        fields["dy"]?["minimum"] = -2000; fields["dy"]?["maximum"] = 2000
        fields["dx"]?["minimum"] = -2000; fields["dx"]?["maximum"] = 2000
        fields["offset"]?["minimum"] = 0; fields["offset"]?["maximum"] = 10_000_000
        if name == "page_snapshot" {
            fields["query"]?["description"] = "Words matched in name or exact role (case-insensitive)."
            fields["offset"]?["description"] = "Pagination offset from nextOffset."
            fields["maxElements"]?["minimum"] = 1
            fields["maxElements"]?["maximum"] = MCPSnapshotBudget.maxElements
            fields["maxElements"]?["description"] = "Max rows (1-\(MCPSnapshotBudget.maxElements), default \(MCPSnapshotBudget.maxElements); 120 KB cap applies)."
            fields["compact"]?["description"] = "Row arrays [role,name,ref,attrs?] with columns."
            fields["viewport"]?["description"] = "Intersecting viewport rows only (before offset/limits; no scroll/focus/occlusion guarantee)."
            fields["since"]?["maxLength"] = MCPSnapshotDiff.maxCursorBytes
            fields["since"]?["description"] = "Prior snapshotId (same scope) for unchanged: true, delta (added/changed/removed/reordered), or full snapshot with diffFallback."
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
                if let options = property["enum"] as? [String] {
                    // `MCPMock` normalizes HTTP methods with `.uppercased()`, so match case-insensitively here too.
                    let candidate = (name == "page_mock" && key == "method") ? text.uppercased() : text
                    if !options.contains(candidate) {
                        return "\(key) must be one of " + options.joined(separator: ", ") + "."
                    }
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
            } else if type == "object" && key == "args" {
                guard value is [String: Any] else { return "args must be a JSON object." }
                if let issue = MCPReplJSON.validateBusinessJSON(
                    value,
                    maxDepth: MCPReplLimits.maxPayloadDepth,
                    maxBytes: MCPReplLimits.maxArgsBytes,
                    requireObject: true
                ) {
                    return "args: \(issue)"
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
            if let issue = MCPEventWait.problem(arguments: arguments) { return issue }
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
               arguments["writesOnly"] != nil || arguments["failedOnly"] != nil || arguments["clear"] != nil || arguments["resourceTypes"] != nil || arguments["urlFilter"] != nil {
                return "id doesn't go with writesOnly, failedOnly, clear, resourceTypes or urlFilter."
            }
            if let urlFilter = arguments["urlFilter"] as? String {
                if urlFilter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return "urlFilter must not be empty."
                }
                if urlFilter.utf8.count > networkURLFilterLimit {
                    return "urlFilter must be at most \(networkURLFilterLimit) bytes."
                }
            }
            if arguments["id"] == nil, arguments["body"] != nil {
                return "body needs id."
            }
        }
        if name == "page_screenshot", let issue = MCPScreenshot.problem(arguments: arguments) { return issue }
        if name == "page_styles", let issue = MCPStyles.problem(arguments: arguments) { return issue }
        if name == "page_mock", let issue = MCPMock.problem(arguments: arguments) { return issue }
        if name == "browser_headers", let issue = BrowserHeaders.problem(arguments: arguments) { return issue }
        if name == "browser_repl" {
            guard let code = arguments["code"] as? String else { return "code must be a string." }
            if code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "code must not be empty."
            }
            if code.utf8.count > MCPReplLimits.maxCodeBytes {
                return "code must be at most \(MCPReplLimits.maxCodeBytes) UTF-8 bytes."
            }
        }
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
        if name == "folder_rename", let given = arguments["name"] as? String, label(given).isEmpty { return "name must not be empty." }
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

    public static func responseTimeout(parsed: Any?) -> Double {
        let request = parsed as? [String: Any]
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
        if name == "browser_repl" {
            return MCPReplLimits.responseTimeout(arguments: arguments)
        }
        return name == "page_batch" ? 600 : inputTools.contains(name) || name == "page_pdf" ? 120 : 20
    }

    public static func responseTimeout(_ data: Data) -> Double {
        responseTimeout(parsed: try? JSONSerialization.jsonObject(with: data))
    }

    public static func navigable(_ value: String) -> Bool {
        guard let url = URL(string: value), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let host = url.host, !host.isEmpty else { return false }
        return true
    }

    /// Agent connections open at once. Each agent session holds one for as long as it runs,
    /// mostly idle (a Claude Code session from launch, Codex two per process), so eight
    /// turned away the ninth session of an ordinary day (#459).
    public static let clientLimit = 32
    /// In-flight requests a single connection may hold at once.
    public static let inFlightLimit = 32
    /// JSON-RPC error code of the answer that turns a connection away past clientLimit.
    public static let fullCode = -32001
    /// A timed-out request that isn't a tool call. Outside -32768...-32000, where MCP wants new codes (-32002 is its "Resource not found").
    public static let requestTimeoutCode = -31002
    /// JSON-RPC error code for a request rejected because this connection already has inFlightLimit active requests.
    public static let overloadCode = -32003
    public static let fullMessage = "Cra already has \(clientLimit) agent connections open. Close an agent session you aren't using, then reconnect."

    public static func isValidRequestID(_ id: Any) -> Bool {
        (id as? String).map { $0.utf8.count <= 256 }
            ?? (id is NSNumber && CFGetTypeID(id as CFTypeRef) != CFBooleanGetTypeID())
    }

    public static func requestKey(_ id: Any) -> String? {
        if let text = id as? String { return text.utf8.count <= 256 ? "s:" + text : nil }
        if let number = id as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return "n:" + number.stringValue
        }
        return nil
    }

    public static func cancelledRequestKey(in parsed: Any?) -> String? {
        guard let request = parsed as? [String: Any],
              request["jsonrpc"] as? String == "2.0",
              request["id"] == nil,
              request["method"] as? String == "notifications/cancelled",
              let params = request["params"] as? [String: Any],
              let requestID = params["requestId"] else { return nil }
        return requestKey(requestID)
    }

    private static func formattedSeconds(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "\(seconds)" }
        let rounded = seconds.rounded()
        if abs(seconds - rounded) < 0.000_001 { return "\(Int(rounded))" }
        var text = String(format: "%.3f", seconds)
        while text.last == "0" { text.removeLast() }
        if text.last == "." { text.removeLast() }
        return text
    }

    /// A timed-out tool call fails as every other tool timeout does (`timed_out`); other methods get a JSON-RPC error.
    public static func timeoutReply(parsed: Any?, id: Any, seconds: Double) -> Data {
        let safeID = isValidRequestID(id) ? id : NSNull()
        let message = "Request timed out after \(formattedSeconds(seconds)) s. The operation may still be finishing in Cra, so inspect state before retrying."
        let isToolCall = (parsed as? [String: Any])?["method"] as? String == "tools/call"
        let reply = isToolCall ? result(id: safeID, value: MCPError.content(message, code: .timedOut))
            : error(id: safeID, code: requestTimeoutCode, message: message)
        return (try? JSONSerialization.data(withJSONObject: reply, options: [.sortedKeys])) ?? Data()
    }

    public static func overloadReply(id: Any) -> Data {
        let safeID = isValidRequestID(id) ? id : NSNull()
        let message = "Too many in-flight requests on this connection (limit \(inFlightLimit)). Wait for an active request to finish or cancel one before retrying."
        return (try? JSONSerialization.data(withJSONObject: error(id: safeID, code: overloadCode, message: message), options: [.sortedKeys])) ?? Data()
    }

    public enum InFlightAdmission {
        case dispatch(parsed: Any?)
        case cancel(String)
        /// A notification at the limit, or a response at any time: neither may be answered.
        case dropNotification
        /// At the limit: the overload error, or what MCPSession says to a line that isn't a request.
        case rejectOverload(Data)
    }

    public static func admitInFlight(line: Data, inFlight: Int, limit: Int = inFlightLimit) -> InFlightAdmission {
        let parsed = try? JSONSerialization.jsonObject(with: line, options: [.fragmentsAllowed])
        if let key = cancelledRequestKey(in: parsed) {
            return .cancel(key)
        }
        let request = parsed as? [String: Any]
        if let request, request["method"] == nil, request["result"] != nil || request["error"] != nil {
            return .dropNotification
        }
        if inFlight < limit {
            return .dispatch(parsed: parsed)
        }
        func reject(_ code: Int, _ message: String) -> InFlightAdmission {
            .rejectOverload((try? JSONSerialization.data(withJSONObject: error(id: NSNull(), code: code, message: message), options: [.sortedKeys])) ?? Data())
        }
        guard parsed != nil else { return reject(-32700, "Parse error") }
        guard let request, request["jsonrpc"] as? String == "2.0", request["method"] is String else {
            return reject(-32600, "Invalid request")
        }
        guard let id = request["id"] else { return .dropNotification }
        guard isValidRequestID(id) else { return reject(-32600, "Invalid request ID") }
        return .rejectOverload(overloadReply(id: id))
    }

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
            return ["content": [["type": "text", "text": "Result exceeds 200,000 UTF-8 bytes. Request a smaller selection."]],
                    "isError": true,
                    "structuredContent": ["error": MCPError.payload(code: .failed)]]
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
