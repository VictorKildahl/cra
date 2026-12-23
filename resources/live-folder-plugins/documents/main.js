// Documents: the Google Docs, Sheets and Slides opened lately (#1918), read the way Dia's Drive app and Arc's
// GitHub folder read their services: from the signed-in page the Space's Profile already has, no token.
// Drive's Recent page carries its first 50 files in `window['_DRIVE_ivd']`, a JavaScript string of JSON rows:
// 0 file ID, 2 title, 3 MIME type, 12 last opened by you (ms), 114 the editor's address.
// Notion's pages come from the two calls its own app makes: the workspaces you're in, and each one's pages by when you
// last opened them. It answers those to a POST only. Off until switched on, so Cra asks Notion nothing before that.
const presentation = {
    folderTitle: "Documents", menuTitle: "Documents", icon: "icon.svg",
    filters: [
        {id: "docs", title: "Google Docs", enabledByDefault: true},
        {id: "sheets", title: "Google Sheets", enabledByDefault: true},
        {id: "slides", title: "Google Slides", enabledByDefault: true},
        {id: "notion", title: "Notion", enabledByDefault: false}
    ],
    statusMessages: {
        notSignedIn: "Not signed in", rateLimited: "Asked to wait before updating again",
        unexpectedPage: "Failed to update: unexpected answer", network: "Failed to update: no connection"
    }
};

const recentURL = "https://drive.google.com/drive/recent";
const kinds = {
    "application/vnd.google-apps.document": {filter: "docs", path: "document", label: "Google Docs"},
    "application/vnd.google-apps.spreadsheet": {filter: "sheets", path: "spreadsheets", label: "Google Sheets"},
    "application/vnd.google-apps.presentation": {filter: "slides", path: "presentation", label: "Google Slides"}
};
const limit = 25;
const notionURL = "https://app.notion.com";
const workspaceLimit = 10;
const uuid = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const signIns = {
    google: {group: "Google Drive", title: "Sign In to Google…", warning: "Sign back in to Google Drive.",
        url: "https://accounts.google.com/ServiceLogin?service=wise&continue=" + encodeURIComponent(recentURL)},
    notion: {group: "Notion", title: "Sign In to Notion…", warning: "Sign in to Notion.", url: notionURL + "/login"}
};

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
        group: signIns.google.group, filter: kind.filter, createdAt: opened};
}

function googleFiles(wanted) {
    const response = cra.session.fetch(recentURL, {headers: {Accept: "text/html"}});
    if (response.status === 0) fail("network");
    if (response.status === 401 || response.status === 403) fail("notSignedIn");
    if (response.status === 429) fail("rateLimited");
    if (response.status < 200 || response.status >= 300) fail("unexpectedPage");
    if (!response.url.startsWith("https://drive.google.com/drive/")) fail("notSignedIn");
    const items = [], seen = new Set();
    for (const row of rows(response.body)) {
        const value = item(row);
        if (!value || !wanted.has(value.filter) || seen.has(value.id)) continue;
        seen.add(value.id);
        delete value.filter;
        items.push(value);
        if (items.length === limit) break;
    }
    return items;
}

function askNotion(call, body) {
    const response = cra.session.fetch(notionURL + "/api/v3/" + call,
        {headers: {Accept: "application/json"}, json: JSON.stringify(body)});
    if (response.status === 0) fail("network");
    if (response.status === 401) fail("notSignedIn");
    if (response.status === 429) fail("rateLimited");
    if (response.status < 200 || response.status >= 300) return null;
    let data;
    try { data = JSON.parse(response.body); } catch (_) { fail("unexpectedPage"); }
    if (data === null || typeof data !== "object") fail("unexpectedPage");
    return data;
}

function notionPages() {
    const users = askNotion("getSpaces", {});
    if (!users) fail("unexpectedPage");
    const workspaces = new Set();
    for (const user of Object.values(users)) {
        for (const id of Object.keys(user?.space ?? {})) if (uuid.test(id)) workspaces.add(id);
    }
    const pages = new Map();
    let answers = 0;
    const asked = [...workspaces].slice(0, workspaceLimit);
    for (const spaceId of asked) {
        // A workspace that refuses (one you've just left) doesn't hold back the others.
        const data = askNotion("getRecentPageVisits", {spaceId});
        if (!data) continue;
        if (!Array.isArray(data.pages)) fail("unexpectedPage");
        answers += 1;
        for (const page of data.pages) {
            if (typeof page?.id !== "string" || !uuid.test(page.id)) fail("unexpectedPage");
            const opened = typeof page.visitedAt === "number" && page.visitedAt > 0 ? page.visitedAt / 1000 : null;
            const known = pages.get(page.id);
            // A page two workspaces list counts once, by the last time it was opened.
            if (known && (known.createdAt ?? 0) >= (opened ?? 0)) continue;
            pages.set(page.id, {id: page.id, url: notionURL + "/p/" + page.id.replace(/-/g, ""),
                title: (typeof page.name === "string" ? page.name.trim() : "") || "Untitled", subtitle: "Notion",
                group: signIns.notion.group, createdAt: opened});
        }
    }
    if (asked.length && !answers) fail("unexpectedPage");
    return [...pages.values()];
}

// The services the folder's switches ask for, Google first.
function services(filters) {
    const wanted = new Set(filters);
    const google = Object.values(kinds).some(kind => wanted.has(kind.filter));
    return [...(google ? [["google", () => googleFiles(wanted)]] : []), ...(wanted.has("notion") ? [["notion", notionPages]] : [])];
}

function refresh(input) {
    const asked = services(input.filters), items = [], signedOut = [];
    for (const [name, read] of asked) {
        try { items.push(...read()); } catch (error) {
            // Signed out of one, the other's still show, with a row to sign in. Any other failure fails the
            // refresh, so the folder keeps what it has.
            if (error.message !== "notSignedIn") throw error;
            signedOut.push(signIns[name]);
        }
    }
    if (signedOut.length && signedOut.length === asked.length) fail("notSignedIn");
    // Most recently opened first, as both services list them; a row without a time comes after those with one.
    items.sort((a, b) => (b.createdAt ?? -Infinity) - (a.createdAt ?? -Infinity));
    const result = {items: items.slice(0, limit), actions: signedOut.map(({title, url}) => ({title, url})),
        preservedGroups: signedOut.map(({group}) => group)};
    if (signedOut.length) result.warning = signedOut[0].warning;
    return result;
}

return {
    describe() { return presentation; },
    refresh,
    signIn(input) {
        const asked = services(input.filters ?? ["docs"]).map(([name]) => name);
        if (asked.length === 1 && asked[0] === "notion") {
            const {title, warning, url} = signIns.notion;
            return {title, warning, url, emptyText: "Notion pages you open will show up here automatically",
                failureText: "We’re having trouble connecting to Notion; click here to open it.",
                failureURL: notionURL, instanceLabel: "Notion", detailLabel: "app.notion.com"};
        }
        const {title, warning, url} = signIns.google;
        return {title, warning, url, emptyText: "Google Docs, Sheets and Slides you open will show up here automatically",
            failureText: "We’re having trouble connecting to Google Drive; click here to see your recent files.",
            failureURL: recentURL, instanceLabel: "Google Drive", detailLabel: "drive.google.com"};
    },
    pageChanged(input) {
        return {state: input.state ?? {}, refreshAfter: [], checkSignIn: input.url.startsWith("https://drive.google.com/") || input.url.startsWith(notionURL + "/")};
    },
    instanceLabel() { return "Google Drive"; }
};
