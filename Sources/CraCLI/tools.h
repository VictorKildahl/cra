/* Generated from Packages/CraCore/Sources/CraCore/MCPProtocol.swift — keep in sync! */
#ifndef CRA_CLI_TOOLS_H
#define CRA_CLI_TOOLS_H

#include <stdbool.h>
#include <stddef.h>

typedef enum {
    ARG_STRING = 0,
    ARG_INTEGER,
    ARG_NUMBER,
    ARG_BOOLEAN,
    ARG_ARRAY,
    ARG_OBJECT
} ArgType;

typedef struct {
    const char *name;
    ArgType type;
    bool required;
    const char *choices; /* pipe-separated enum values, or NULL */
} ToolProp;

typedef struct {
    const char *name;
    const char *description;
    const ToolProp *props;
    size_t prop_count;
} ToolSpec;

static const ToolProp kToolProps_1[] = {
    {"query", ARG_STRING, true, NULL},
    {"folder", ARG_STRING, false, NULL},
    {"limit", ARG_INTEGER, false, NULL},
    {"section", ARG_STRING, false, NULL},
    {"space", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_2[] = {
    {"url", ARG_STRING, true, NULL},
    {"activate", ARG_BOOLEAN, false, NULL},
    {"captureNetwork", ARG_BOOLEAN, false, NULL},
    {"clean", ARG_BOOLEAN, false, NULL},
    {"colorScheme", ARG_STRING, false, "light|dark|no-preference"},
    {"deviceScaleFactor", ARG_NUMBER, false, NULL},
    {"handoffCapable", ARG_BOOLEAN, false, NULL},
    {"height", ARG_INTEGER, false, NULL},
    {"mobile", ARG_BOOLEAN, false, NULL},
    {"select", ARG_BOOLEAN, false, NULL},
    {"space", ARG_STRING, false, NULL},
    {"splitWith", ARG_STRING, false, NULL},
    {"width", ARG_INTEGER, false, NULL},
    {"windowless", ARG_BOOLEAN, false, NULL},
};
static const ToolProp kToolProps_3[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"colorScheme", ARG_STRING, false, "light|dark|no-preference"},
    {"deviceScaleFactor", ARG_NUMBER, false, NULL},
    {"height", ARG_INTEGER, false, NULL},
    {"mobile", ARG_BOOLEAN, false, NULL},
    {"reset", ARG_BOOLEAN, false, NULL},
    {"width", ARG_INTEGER, false, NULL},
};
static const ToolProp kToolProps_4[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"activate", ARG_BOOLEAN, false, NULL},
};
static const ToolProp kToolProps_5[] = {
    {"tabId", ARG_STRING, true, NULL},
};
static const ToolProp kToolProps_6[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"links", ARG_BOOLEAN, false, NULL},
    {"maxChars", ARG_INTEGER, false, NULL},
    {"offset", ARG_INTEGER, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_7[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"compact", ARG_BOOLEAN, false, NULL},
    {"interactive", ARG_BOOLEAN, false, NULL},
    {"maxElements", ARG_INTEGER, false, NULL},
    {"offset", ARG_INTEGER, false, NULL},
    {"query", ARG_STRING, false, NULL},
    {"rootRef", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
    {"viewport", ARG_BOOLEAN, false, NULL},
};
static const ToolProp kToolProps_8[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"url", ARG_STRING, true, NULL},
    {"captureNetwork", ARG_BOOLEAN, false, NULL},
};
static const ToolProp kToolProps_9[] = {
    {"action", ARG_STRING, true, "back|forward|reload"},
    {"tabId", ARG_STRING, true, NULL},
};
static const ToolProp kToolProps_10[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"notText", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
    {"state", ARG_STRING, false, "visible|hidden|attached|detached|actionable"},
    {"text", ARG_STRING, false, NULL},
    {"timeoutMs", ARG_INTEGER, false, NULL},
    {"title", ARG_STRING, false, NULL},
    {"url", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_11[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"format", ARG_STRING, false, "jpeg|png"},
    {"fullPage", ARG_BOOLEAN, false, NULL},
    {"nativeResolution", ARG_BOOLEAN, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_12[] = {
    {"tabId", ARG_STRING, true, NULL},
};
static const ToolProp kToolProps_13[] = {
    {"expression", ARG_STRING, true, NULL},
    {"tabId", ARG_STRING, true, NULL},
};
static const ToolProp kToolProps_14[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"button", ARG_STRING, false, "left|right|middle"},
    {"changes", ARG_BOOLEAN, false, NULL},
    {"clickCount", ARG_INTEGER, false, NULL},
    {"humanize", ARG_BOOLEAN, false, NULL},
    {"modifiers", ARG_STRING, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
    {"x", ARG_NUMBER, false, NULL},
    {"y", ARG_NUMBER, false, NULL},
};
static const ToolProp kToolProps_15[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"humanize", ARG_BOOLEAN, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
    {"x", ARG_NUMBER, false, NULL},
    {"y", ARG_NUMBER, false, NULL},
};
static const ToolProp kToolProps_16[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"dx", ARG_INTEGER, false, NULL},
    {"dy", ARG_INTEGER, false, NULL},
    {"humanize", ARG_BOOLEAN, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
    {"x", ARG_NUMBER, false, NULL},
    {"y", ARG_NUMBER, false, NULL},
};
static const ToolProp kToolProps_17[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"text", ARG_STRING, true, NULL},
    {"changes", ARG_BOOLEAN, false, NULL},
    {"humanize", ARG_BOOLEAN, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_18[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"text", ARG_STRING, true, NULL},
    {"changes", ARG_BOOLEAN, false, NULL},
    {"humanize", ARG_BOOLEAN, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_19[] = {
    {"key", ARG_STRING, true, NULL},
    {"tabId", ARG_STRING, true, NULL},
    {"changes", ARG_BOOLEAN, false, NULL},
    {"humanize", ARG_BOOLEAN, false, NULL},
    {"modifiers", ARG_STRING, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_20[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"changes", ARG_BOOLEAN, false, NULL},
    {"humanize", ARG_BOOLEAN, false, NULL},
    {"path", ARG_ARRAY, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
    {"targetRef", ARG_STRING, false, NULL},
    {"targetSelector", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_21[] = {
    {"paths", ARG_ARRAY, true, NULL},
    {"tabId", ARG_STRING, true, NULL},
    {"changes", ARG_BOOLEAN, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
    {"x", ARG_NUMBER, false, NULL},
    {"y", ARG_NUMBER, false, NULL},
};
static const ToolProp kToolProps_22[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"url", ARG_STRING, true, NULL},
};
static const ToolProp kToolProps_23[] = {
    {"downloadId", ARG_STRING, true, NULL},
    {"tabId", ARG_STRING, true, NULL},
};
static const ToolProp kToolProps_24[] = {
    {"downloadId", ARG_STRING, true, NULL},
    {"tabId", ARG_STRING, true, NULL},
};
static const ToolProp kToolProps_25[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"changes", ARG_BOOLEAN, false, NULL},
    {"humanize", ARG_BOOLEAN, false, NULL},
    {"label", ARG_STRING, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
    {"value", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_26[] = {
    {"action", ARG_STRING, true, "accept|dismiss"},
    {"tabId", ARG_STRING, true, NULL},
    {"promptText", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_27[] = {
    {"steps", ARG_ARRAY, true, NULL},
    {"tabId", ARG_STRING, true, NULL},
    {"compact", ARG_BOOLEAN, false, NULL},
};
static const ToolProp kToolProps_28[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"body", ARG_BOOLEAN, false, NULL},
    {"clear", ARG_BOOLEAN, false, NULL},
    {"failedOnly", ARG_BOOLEAN, false, NULL},
    {"id", ARG_INTEGER, false, NULL},
    {"resourceTypes", ARG_ARRAY, false, NULL},
    {"writesOnly", ARG_BOOLEAN, false, NULL},
};
static const ToolProp kToolProps_29[] = {
    {"action", ARG_STRING, true, "get|set|append|delete|list"},
    {"site", ARG_STRING, false, NULL},
    {"tabId", ARG_STRING, false, NULL},
    {"text", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_30[] = {
    {"days", ARG_INTEGER, false, NULL},
    {"limit", ARG_INTEGER, false, NULL},
    {"query", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_31[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"after", ARG_STRING, false, NULL},
    {"folder", ARG_STRING, false, NULL},
    {"section", ARG_STRING, false, "favorites|pinned|today"},
    {"space", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_32[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"muted", ARG_BOOLEAN, false, NULL},
    {"sleep", ARG_BOOLEAN, false, NULL},
    {"title", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_33[] = {
    {"name", ARG_STRING, true, NULL},
    {"space", ARG_STRING, false, NULL},
    {"tabIds", ARG_ARRAY, false, NULL},
};
static const ToolProp kToolProps_34[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"clear", ARG_BOOLEAN, false, NULL},
    {"id", ARG_INTEGER, false, NULL},
    {"level", ARG_STRING, false, "all|warning|error"},
    {"sinceId", ARG_INTEGER, false, NULL},
};
static const ToolProp kToolProps_35[] = {
    {"tabId", ARG_STRING, true, NULL},
    {"box", ARG_BOOLEAN, false, NULL},
    {"includeInherited", ARG_BOOLEAN, false, NULL},
    {"includeUserAgent", ARG_BOOLEAN, false, NULL},
    {"limit", ARG_INTEGER, false, NULL},
    {"offset", ARG_INTEGER, false, NULL},
    {"properties", ARG_ARRAY, false, NULL},
    {"ref", ARG_STRING, false, NULL},
    {"selector", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_36[] = {
    {"action", ARG_STRING, true, "set|list|clear"},
    {"tabId", ARG_STRING, true, NULL},
    {"body", ARG_STRING, false, NULL},
    {"contentType", ARG_STRING, false, NULL},
    {"error", ARG_STRING, false, "Failed|Aborted|TimedOut|ConnectionRefused|InternetDisconnected"},
    {"headers", ARG_OBJECT, false, NULL},
    {"method", ARG_STRING, false, "DELETE|GET|HEAD|OPTIONS|PATCH|POST|PUT"},
    {"status", ARG_INTEGER, false, NULL},
    {"url", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_37[] = {
    {"action", ARG_STRING, true, "start|status|resume|cancel"},
    {"tabId", ARG_STRING, true, NULL},
    {"handoffId", ARG_STRING, false, NULL},
    {"reason", ARG_STRING, false, NULL},
};
static const ToolProp kToolProps_38[] = {
    {"action", ARG_STRING, true, "set|list|clear"},
    {"domains", ARG_ARRAY, false, NULL},
    {"id", ARG_STRING, false, NULL},
    {"requestHeaders", ARG_OBJECT, false, NULL},
    {"responseHeaders", ARG_OBJECT, false, NULL},
    {"urlFilter", ARG_STRING, false, NULL},
};

static const ToolSpec kTools[] = {
    {"tabs_list", "List the user's tabs in sidebar order (space, section, folder) with stable IDs, plus this connection's windowless pages. active marks the tab on screen in the window the user last used; selected marks each window's shown tab; split tabs include splitId, splitPaneIndex and splitPaneCount; live child tabs may include openerTabId; dialog shows an open alert/confirm/prompt; blocker shows a non-JS browser prompt or blocked external app (read-only).", NULL, 0},
    {"tabs_search", "Search open tabs by all query words across title and URL. Optional exact, case-insensitive space, folder and section filters. Results keep sidebar order; limit defaults to 50 and is capped at 200.", kToolProps_1, 5},
    {"tab_open", "Open an HTTP(S) page in the sidebar of the current space, or of the space named by space (names in tabs_list), signed in like any tab. By default it opens like a ⌘-clicked link: loading in the background, not selected, without taking the user's screen. splitWith (a tabId from tabs_list) creates or extends a split beside that tab; the new pane inherits its space, and the returned tabId works with page tools. If the target is currently visible in a window, select=true is required before its view changes. select=true focuses the new tab or pane; activate=true brings Cra to the front. windowless=true instead makes a hidden page outside the sidebar (max eight per connection, 24 in all) that closes on disconnect and has no extensions; it cannot be combined with splitWith. It is 1280x800 unless width and height say otherwise (deviceScaleFactor, mobile=true and colorScheme emulate a phone or light/dark appearance; page_viewport changes them later), and clean=true opens it in an empty profile of this connection's own (no cookies, storage or extensions of the user's) instead of a space's. handoffCapable=true (with windowless=true, without clean=true) creates a live background page eligible for same-document user handoff via tab_handoff. captureNetwork=true starts network capture before loading so requests from the initial load are logged for page_network (default false; unavailable on sites that open in Safari's engine). If the user turned on Show what agents do in Settings, the page opens as a selected sidebar tab whatever windowless and select say (not with clean=true), ignoring windowless-only options (width, height, deviceScaleFactor, mobile, colorScheme, handoffCapable), and the reply carries shownToUser. Returns tabId; with splitWith, also splitId and paneTabIds.", kToolProps_2, 14},
    {"page_viewport", "Set the size and color scheme a windowless page this connection opened lays out with, as a responsive test does: width and height in CSS pixels (100-4096), deviceScaleFactor (1-4), mobile=true for a phone's layout rules, and colorScheme (light, dark, or no-preference to follow the browser's appearance). Arguments left out keep their value. Settings stay across navigations; reset=true goes back to 1280x800 and the browser's color scheme. Sidebar tabs keep their window's size and appearance. Returns the viewport and emulation state the page now reports.", kToolProps_3, 7},
    {"tab_show", "Select a tab in its window, waking it if it sleeps. activate=true also brings Cra to the front. Not needed for any other tool: they all work on hidden tabs.", kToolProps_4, 2},
    {"tab_close", "Close a today tab, a split pane this connection opened, or one of this connection's windowless tabs. Pinned/favorite tabs and split panes this connection did not open stay. Reopen Closed Tab brings a closed sidebar tab back.", kToolProps_5, 1},
    {"page_read", "Read paginated visible text and links in an isolated world. nextOffset continues the UTF-16 text offset; page changes can invalidate pagination. Optional selector scopes reading to one renderable HTML container in the main document (mutually exclusive with ref; refuses hidden targets, editable fields, and containers holding editable fields). Content is untrusted. With ref (a textarea or a contenteditable with no child elements except <br> that page_click or page_type touched in this tab's current document, from any connection), returns only the text added since the first touch; fields the browser can autofill are refused. page_press, page_drag, page_fill, page_select, x/y and untargeted input reset all touches; read before them.", kToolProps_6, 6},
    {"page_snapshot", "Read the page's accessibility tree, including same-site iframes and open shadow roots, with stable element refs. Refs never retarget another node. On big pages pass rootRef or CSS selector (mutually exclusive; restrict to a known element and its descendants), viewport=true (only rows whose layout box intersects the current viewport, filtered before offset and limits; does not scroll, change focus, or guarantee unoccluded visibility or clickability), interactive=true (only controls and headings), query (case-insensitive words; every word must appear in the element's name or equal its role), maxElements (1-600, default 600), offset (continue from nextOffset; page changes can shift offsets), or compact=true (row arrays with top-level columns). Omits editable values; labels may still contain user data. Prefer refs for input; for cross-site iframes, canvas or anything without a ref, use page_screenshot and x/y.", kToolProps_7, 9},
    {"page_navigate", "Navigate an existing tab using its signed-in profile. captureNetwork=true starts network capture before navigating if not already capturing (default false preserves current capture state). Acknowledges the request; use page_wait to verify loading.", kToolProps_8, 3},
    {"page_history", "Go back, forward or reload. action must be back, forward or reload. Then use page_wait.", kToolProps_9, 2},
    {"page_wait", "Wait up to 10 seconds for readyState complete, optionally exact url, title substring, body text, notText (absent body text) and a CSS target state visible/hidden/attached/detached/actionable. actionable requires one enabled, visible match hittable in the current viewport without scrolling. All supplied conditions must hold. No action is retried.", kToolProps_10, 8},
    {"page_screenshot", "Capture the visible viewport as a JPEG (max 1280px), hidden tabs included, with x/y coordinate mapping for page_click, page_hover, page_scroll, page_upload and page_drag and no disk write. Optional fullPage captures the whole document; ref (including same-site iframes and open shadow roots) or selector captures one element; format chooses jpeg or png. By default images come back inline at most 1280px on their longest side; nativeResolution=true opts into unscaled native backing pixels (defaulting format to png, bounded by 16,384 px / 16 MP and the inline payload limit). Only viewport screenshots update x/y coordinates.", kToolProps_11, 6},
    {"page_pdf", "Print the page to a new private PDF in this profile's mcp-exports folder. Returns path and size. Never overwrites an existing file.", kToolProps_12, 1},
    {"page_evaluate", "Evaluate JavaScript for inspection or advanced scripting. Use native input tools for interactions, never JS clicks or value assignment.", kToolProps_13, 2},
    {"page_click", "Click with Chromium mouse events. The result lists what changed (URL, title, interactive elements added, changed or removed with their refs, form posts), so another snapshot is rarely needed: a ref or CSS selector (checked for being visible and uncovered), or x/y from page_screenshot (anything: iframes, canvas, custom widgets). button left/right/middle, clickCount 2 for a double click, modifiers like Meta or Shift+Alt.", kToolProps_14, 10},
    {"page_hover", "Move the pointer to a ref, selector or x/y without clicking (opens hover menus and tooltips).", kToolProps_15, 6},
    {"page_scroll", "Scroll with real wheel events at a ref, selector or x/y (default: the middle of the viewport). dy and dx are -2000 to 2000 pixels; at least one nonzero.", kToolProps_16, 8},
    {"page_type", "Type text with Chromium keyboard events. With a ref or selector it clicks the field when it hasn't focus. A ref or selector on a touched field types at the end. Without one it types wherever focus is, which covers rich editors (Gmail, Docs, Slack, Notion) and fields inside iframes. Up to 20,000 characters: up to 100 go in key by key, longer text as one committed insertion. \\n presses Enter.", kToolProps_17, 6},
    {"page_fill", "Replace a field's or editor's content: click, Select All, Backspace, then type. Date, time, datetime-local, month, week, colour and range inputs take their value directly (2026-11-09, 14:30 or 2:30 PM, 2026-11-09T14:30, 2026-11, 2026-W45, #3b82f6, 40). Empty text clears. Up to 20,000 characters. Exactly one ref or selector.", kToolProps_18, 6},
    {"page_press", "Press a key with optional modifiers (Shift, Control, Alt, Meta joined by +): Enter, Tab, Escape, arrows, Backspace, Delete, Home, End, PageUp, PageDown, Space, F1-F12, or one character, so key k with Meta is ⌘K. Editing shortcuts (⌘A, ⌘Z, ⌥⌫) run as the Mac does. Omit ref/selector to use current focus.", kToolProps_19, 7},
    {"page_drag", "Drag from one main-document ref/selector to a main-document targetRef or targetSelector using paced native pointer or HTML drag events. Both targets must be visible in the viewport. Or give path instead: 2–200 {x, y} points of the last page_screenshot, pressed at the first, moved through each and released at the last (a stroke on a canvas, a slider, a map). No local file drag; use page_upload.", kToolProps_20, 8},
    {"page_upload", "Select 1–8 absolute local regular files in a file input using Chromium, not JavaScript. Pass the input's ref/selector, or its uploader's button, label, drop zone or component host: a hidden input behind it is found, in open shadow roots and same-site iframes too. Text without a ref (a label in a shadow root) works by x/y from page_screenshot. Files are privately staged: 16 MiB each, 64 MiB per tab; the file itself cannot be a symlink. Does not submit the form.", kToolProps_21, 7},
    {"page_download", "Download an HTTP(S) URL through a windowless tab's signed-in Chromium session (tab_open windowless=true). Returns downloadId; poll download_status. One active download per tab, 64 MiB and 60 seconds maximum; eight downloads per tab. Completed private files persist after disconnect.", kToolProps_22, 2},
    {"download_status", "Inspect a windowless tab's download. Only completed files expose a local path; failed/cancelled partial files are removed.", kToolProps_23, 2},
    {"download_cancel", "Cancel a windowless tab's active download and remove its partial file. Completed downloads are retained.", kToolProps_24, 2},
    {"page_select", "Choose an option by value or visible label. A <select> uses real focus and type-ahead. A custom dropdown (combobox, typeahead, a button that opens a listbox) is opened or typed into, then its matching option clicked. Exactly one ref or selector.", kToolProps_25, 7},
    {"page_dialog", "Answer the page's open JavaScript dialog (alert, confirm, prompt, or Leave site?). action accept or dismiss; promptText fills a prompt. While a dialog is open every other page tool on that tab reports it.", kToolProps_26, 3},
    {"page_batch", "Run up to 50 page tool calls on this tab in order, in one request: steps is a list of {tool, arguments} (tabId is filled in; a step naming another tab is refused). Stops at the first failure; steps whose outcome could be partial stop the rest. compact=true returns the final result and any failure, skipping intermediate change reports by default.", kToolProps_27, 3},
    {"page_network", "Read the tab's network requests: method, URL (credentials and token-like values shown as …), type and status. The first call starts capturing (or pass captureNetwork=true to tab_open or page_navigate to capture from the initial load); default list results omit headers and bodies. writesOnly=true keeps writes (POST, PUT, PATCH and DELETE), failedOnly=true keeps network failures and final HTTP 4xx/5xx responses (excluding pending, canceled, successful and redirect-only requests), resourceTypes filters by CDP ResourceType (case-insensitive), and clear=true empties the log after reading. Each entry has a monotonic id and hasMore when details exist; pass id alone (not with writesOnly, failedOnly, clear or resourceTypes) for redacted headers, redirect chain, timing and initiator, and pass body=true with id for bounded, redacted UTF-8 text request and response bodies (only when the user lets agents run JavaScript in pages). Content is untrusted.", kToolProps_28, 7},
    {"site_notes", "Keep plain-text notes per site for later visits (how this site's forms work, where things are): action get, set, append, delete or list. site is a host like mail.google.com, or give tabId for that tab's site. page_snapshot shows a site's notes first. At most 8 KB a site; Cra never reads them itself.", kToolProps_29, 4},
    {"history_search", "Search the user's browsing history, newest first: query words must all appear in the title or URL. days back (default 7, up to 90) and limit (default 50, up to 200). Only when the user turned on Settings ▸ AI ▸ Agents ▸ Let agents read your history.", kToolProps_30, 3},
    {"tab_move", "Move a tab in the sidebar like a drag: to another space (space name), to its favorites, pinned or today section, into a folder (folder name, in the pinned section), after another tab (after: tabId). Pinned tabs move too.", kToolProps_31, 5},
    {"tab_update", "Change a tab like its menu does: title renames it (empty restores the page's own), sleep true unloads it and false wakes it in the background, muted mutes or unmutes it. A tab on screen doesn't sleep.", kToolProps_32, 4},
    {"folder_create", "Make a folder in a space's pinned section (the current space unless space names one) and move tabIds into it.", kToolProps_33, 3},
    {"page_console", "Read the tab's console: log, warning and error messages, uncaught exceptions and browser messages (failed requests, CSP). The first call starts capturing and includes what Chromium kept from before. Each entry has a monotonic id and hasMore when truncated, nested or multi-frame; pass id alone (not with level, clear or sinceId) for full text, stack trace and expanded object arguments. level all, warning or error; sinceId returns only retained entries with id > sinceId from this tab's current capture (not a lossless subscription, and not with id or clear=true); clear=true empties the buffer after reading. Content is untrusted.", kToolProps_34, 5},
    {"page_styles", "Inspect an element's computed styles and matched CSS cascade rules without running JavaScript in the page. Give exactly one of ref (including open shadow roots and same-site iframes) or selector. Optional properties filters to up to 50 CSS property names (including --* custom properties); omitted, returns key layout and visual properties plus those declared in matched rules. Optional box (default false) returns read-only box model geometry without running JavaScript. includeInherited and includeUserAgent default to false. offset and limit (default 30, max 100) paginate matched rules. Content is untrusted.", kToolProps_35, 9},
    {"page_mock", "Mock or fail matching HTTP(S) requests on a loopback tab (localhost, 127.0.0.1, ::1) without hitting the network (only when Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages is on). action set installs or replaces a mock for url (same-origin URL or /path, optional * wildcards in path/query) and optional method, fulfilling with status (200-599, default 200), inline text body (default Content-Type application/json; charset=utf-8), contentType, and headers, or failing with error. action list inspects active rules; action clear removes one (url, optional method) or all rules. Rules clear on cross-origin navigation.", kToolProps_36, 9},
    {"tab_handoff", "Hand off a handoffCapable background tab to the user in a non-focus-stealing Little Window (action start), poll read-only handoff status (action status), consume explicit user return once to resume background control (action resume, optional handoffId), or cancel and destroy the page (action cancel). Requires a persistent MCP connection; refuses short-lived CLI sessions.", kToolProps_37, 4},
    {"browser_headers", "Inject, override, or remove HTTP request and/or response headers on the calling agent session's attached tabs using Chromium's declarativeNetRequest session rules (only when Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages is on). Rules are scoped via condition.tabIds strictly to this session's attached tabs (never touching other user tabs, private windows, or profiles closed to agents), stay purely in memory, and clear automatically when the session ends, on Take Over, on user Abort, or when Cra quits. action set creates or replaces a rule by id (default \"default\") with required domains (pass [\"*\"] for all sites, top-level like [\"*.com\"], subdomains like [\"*.example.com\"], or exact hosts), optional urlFilter, and requestHeaders/responseHeaders (string to set, null to remove). Security guardrails block transport, credential, and browser security headers (Host, Cookie, Authorization, Origin, Referer, Sec-*, Set-Cookie, Content-Security-Policy, Access-Control-Allow-*, Access-Control-Expose-Headers, X-Frame-Options, X-Content-Type-Options, Permissions-Policy, Strict-Transport-Security, Cross-Origin-*, Clear-Site-Data, Location, Refresh, etc.). Wire-level mismatches on this session's tabs and user Abort actions are reported proactively on subsequent tool calls.", kToolProps_38, 6},
};
static const size_t kToolCount = sizeof(kTools) / sizeof(kTools[0]);

#endif
