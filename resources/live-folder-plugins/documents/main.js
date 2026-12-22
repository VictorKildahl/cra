// Documents: the Google Docs, Sheets and Slides opened lately (#1918), read the way Dia's Drive app and Arc's
// GitHub folder read their services: from the signed-in page the Space's Profile already has, no token.
// Drive's Recent page carries its first 50 files in `window['_DRIVE_ivd']`, a JavaScript string of JSON rows:
// 0 file ID, 2 title, 3 MIME type, 12 last opened by you (ms), 114 the editor's address.
const presentation = {
    folderTitle: "Documents", menuTitle: "Documents", icon: "icon.svg",
    filters: [
        {id: "docs", title: "Google Docs", enabledByDefault: true},
        {id: "sheets", title: "Google Sheets", enabledByDefault: true},
        {id: "slides", title: "Google Slides", enabledByDefault: true}
    ],
    statusMessages: {
        notSignedIn: "Not signed in to Google Drive", rateLimited: "Google Drive asked to wait",
        unexpectedPage: "Failed to update: unexpected Google Drive page", network: "Failed to update: Google Drive can’t be reached"
    }
};

const recentURL = "https://drive.google.com/drive/recent";
const kinds = {
    "application/vnd.google-apps.document": {filter: "docs", path: "document", label: "Google Docs"},
    "application/vnd.google-apps.spreadsheet": {filter: "sheets", path: "spreadsheets", label: "Google Sheets"},
    "application/vnd.google-apps.presentation": {filter: "slides", path: "presentation", label: "Google Slides"}
};
const limit = 25;

function fail(code) { throw new Error(code); }

// A single-quoted JavaScript string's escapes, in one pass so "\\x22" stays a backslash and "x22".
function unescapeLiteral(text) {
    const simple = {n: "\n", t: "\t", r: "\r", b: "\b", f: "\f", v: "\v", "0": "\0"};
    return text.replace(/\\(x[0-9a-fA-F]{2}|u[0-9a-fA-F]{4}|[\s\S])/g, (_, e) =>
        e[0] === "x" && e.length === 3 || e[0] === "u" && e.length === 5 ? String.fromCharCode(parseInt(e.slice(1), 16))
            : Object.prototype.hasOwnProperty.call(simple, e) ? simple[e] : e);
}

function rows(body) {
    const literal = /window\['_DRIVE_ivd'\]\s*=\s*'((?:[^'\\]|\\[\s\S])*)'/.exec(body);
    if (!literal) {
        if (/accounts\.google\.com\/(ServiceLogin|v3\/signin|signin)/.test(body)) fail("notSignedIn");
        fail("unexpectedPage");
    }
    let data;
    try { data = JSON.parse(unescapeLiteral(literal[1])); } catch (_) { fail("unexpectedPage"); }
    if (!Array.isArray(data)) fail("unexpectedPage");
    if (data[0] == null) return [];
    if (!Array.isArray(data[0])) fail("unexpectedPage");
    return data[0];
}

function item(row) {
    if (!Array.isArray(row) || typeof row[3] !== "string") fail("unexpectedPage");
    const kind = kinds[row[3]];
    if (!kind) return null;
    const id = row[0], title = row[2];
    if (typeof id !== "string" || !/^[A-Za-z0-9_-]{10,}$/.test(id) || typeof title !== "string") fail("unexpectedPage");
    const prefix = "https://docs.google.com/" + kind.path + "/d/" + id;
    const given = typeof row[114] === "string" && row[114].startsWith(prefix + "/") ? row[114] : null;
    const opened = typeof row[12] === "number" && row[12] > 0 ? row[12] / 1000 : null;
    return {id, url: given ?? prefix + "/edit", title: title.trim() || "Untitled", subtitle: kind.label,
        filter: kind.filter, createdAt: opened};
}

function refresh(input) {
    const response = cra.session.fetch(recentURL, {headers: {Accept: "text/html"}});
    if (response.status === 0) fail("network");
    if (response.status === 401 || response.status === 403) fail("notSignedIn");
    if (response.status === 429) fail("rateLimited");
    if (response.status < 200 || response.status >= 300) fail("unexpectedPage");
    if (!response.url.startsWith("https://drive.google.com/drive/")) fail("notSignedIn");
    const wanted = new Set(input.filters);
    const items = [], seen = new Set();
    for (const row of rows(response.body)) {
        const value = item(row);
        if (!value || !wanted.has(value.filter) || seen.has(value.id)) continue;
        seen.add(value.id);
        delete value.filter;
        items.push(value);
        if (items.length === limit) break;
    }
    // Drive's own order is most recently opened first; a row without a time keeps its place after those with one.
    items.sort((a, b) => (b.createdAt ?? -Infinity) - (a.createdAt ?? -Infinity));
    return {items, actions: [], preservedGroups: []};
}

return {
    describe() { return presentation; },
    refresh,
    signIn() {
        return {title: "Sign In to Google…", warning: "Sign back in to Google Drive.",
            url: "https://accounts.google.com/ServiceLogin?service=wise&continue=" + encodeURIComponent(recentURL),
            emptyText: "Google Docs, Sheets and Slides you open will show up here automatically",
            failureText: "We’re having trouble connecting to Google Drive; click here to see your recent files.",
            failureURL: recentURL, instanceLabel: "Google Drive", detailLabel: "drive.google.com"};
    },
    pageChanged(input) {
        return {state: input.state ?? {}, refreshAfter: [], checkSignIn: input.url.startsWith("https://drive.google.com/")};
    },
    instanceLabel() { return "Google Drive"; }
};
