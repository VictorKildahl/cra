const presentation = {
    folderTitle: "RSS Feed",
    menuTitle: "RSS Feed",
    icon: "icon.svg",
    defaultRefreshInterval: 900,
    refreshIntervals: [300, 900, 1800, 3600, 7200, 14400, 28800],
    filters: [],
    optionGroups: [
        {
            id: "limit",
            title: "Item Limit",
            choices: [
                {id: "5", title: "5 items"},
                {id: "10", title: "10 items"},
                {id: "25", title: "25 items", enabledByDefault: true},
                {id: "50", title: "50 items"}
            ]
        },
        {
            id: "range",
            title: "Time Range",
            choices: [
                {id: "24h", title: "Last 24 hours"},
                {id: "7d", title: "Last 7 days"},
                {id: "30d", title: "Last 30 days"},
                {id: "all", title: "All time", enabledByDefault: true}
            ]
        }
    ],
    setup: {
        key: "feed",
        allowQuery: true,
        title: "Add an RSS Live Folder",
        message: "Enter a feed URL or any website address to auto-discover its RSS or Atom feed.",
        placeholder: "https://example.com/feed.xml",
        defaultValue: "",
        invalidTitle: "That isn’t a valid web address",
        invalidMessage: "Enter an http:// or https:// website or feed URL, like https://example.com/feed.xml."
    },
    statusMessages: {
        notSignedIn: "Feed requires sign-in or access permission",
        rateLimited: "Feed server rate limit exceeded",
        unexpectedPage: "Could not find or parse an RSS or Atom feed at that address",
        network: "Failed to update: feed can’t be reached"
    }
};

function fail(code) { throw new Error(code); }

function headerValue(headers, name) {
    if (!headers || typeof headers !== "object") return null;
    const target = name.toLowerCase();
    for (const key of Object.keys(headers)) {
        if (key.toLowerCase() === target) {
            const value = String(headers[key] ?? "").trim();
            if (value) return value;
        }
    }
    return null;
}

function decodeEntities(text) {
    if (!text) return "";
    const named = {
        lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ",
        mdash: "—", ndash: "–", rsquo: "’", lsquo: "‘",
        rdquo: "”", ldquo: "“", hellip: "…"
    };
    return String(text)
        .replace(/&(lt|gt|quot|apos|nbsp|mdash|ndash|rsquo|lsquo|rdquo|ldquo|hellip);/gi, (_, name) => named[name.toLowerCase()] ?? _)
        .replace(/&#(x?)([0-9a-fA-F]+);/g, (original, hex, digits) => {
            const value = parseInt(digits, hex ? 16 : 10);
            return value >= 0 && value <= 0x10ffff && !(value >= 0xd800 && value <= 0xdfff)
                ? String.fromCodePoint(value) : original;
        })
        .replace(/&amp;/gi, "&");
}

function unwrapCDATA(text) {
    return String(text ?? "").replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1");
}

function cleanText(text) {
    const raw = unwrapCDATA(text).replace(/<[^>]+>/g, " ");
    return decodeEntities(raw).replace(/\s+/g, " ").trim();
}

function parseAttributes(raw) {
    const attrs = {};
    const regex = /([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))/g;
    let match;
    while ((match = regex.exec(raw)) !== null) {
        attrs[match[1].toLowerCase()] = decodeEntities(match[2] ?? match[3] ?? match[4] ?? "");
    }
    return attrs;
}

function parseURLParts(url) {
    const m = /^(https?):\/\/([^\/:?#]+)(?::(\d+))?([^?#]*)(\?[^#]*)?(#.*)?$/i.exec(String(url ?? "").trim());
    if (!m) return null;
    const scheme = m[1].toLowerCase();
    const host = m[2].toLowerCase();
    if (!host || host.includes("@")) return null;
    const port = m[3] ? Number(m[3]) : null;
    const defaultPort = scheme === "https" ? 443 : 80;
    const effectivePort = port ?? defaultPort;
    const origin = scheme + "://" + host + (effectivePort === defaultPort ? "" : ":" + effectivePort);
    return {scheme, host, port: effectivePort, origin, path: m[4] || "/", query: m[5] || "", hash: m[6] || ""};
}

function canonicalURLKey(url) {
    const p = parseURLParts(url);
    return p ? p.origin + p.path + p.query + p.hash : String(url ?? "");
}

function normalizeDotSegments(path) {
    const out = [];
    for (const seg of path.split("/")) {
        if (seg === "" || seg === ".") continue;
        if (seg === "..") { if (out.length) out.pop(); continue; }
        out.push(seg);
    }
    return "/" + out.join("/") + (path.endsWith("/") && out.length ? "/" : "");
}

function resolveURL(raw, base) {
    const input = decodeEntities(String(raw ?? "")).trim();
    if (!input) return null;
    if (/^https?:\/\//i.test(input)) {
        const parsed = parseURLParts(input);
        return parsed ? input : null;
    }
    if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(input)) return null;
    const baseParts = parseURLParts(base);
    if (!baseParts) return null;
    if (input.startsWith("//")) {
        const candidate = baseParts.scheme + ":" + input;
        return parseURLParts(candidate) ? candidate : null;
    }
    if (input.startsWith("#")) return baseParts.origin + baseParts.path + baseParts.query + input;
    const hashIdx = input.indexOf("#");
    const relHash = hashIdx >= 0 ? input.slice(hashIdx) : "";
    const beforeHash = hashIdx >= 0 ? input.slice(0, hashIdx) : input;
    if (beforeHash.startsWith("?")) return baseParts.origin + baseParts.path + beforeHash + relHash;
    const queryIdx = beforeHash.indexOf("?");
    const relPath = queryIdx >= 0 ? beforeHash.slice(0, queryIdx) : beforeHash;
    const relQuery = queryIdx >= 0 ? beforeHash.slice(queryIdx) : "";
    let resolvedPath;
    if (relPath.startsWith("/")) {
        resolvedPath = normalizeDotSegments(relPath);
    } else if (!relPath) {
        resolvedPath = baseParts.path;
    } else {
        const dir = baseParts.path.slice(0, baseParts.path.lastIndexOf("/") + 1);
        resolvedPath = normalizeDotSegments(dir + relPath);
    }
    return baseParts.origin + resolvedPath + relQuery + relHash;
}

function resolveXMLBase(attrs, parentBase) {
    if (!attrs || !attrs["xml:base"]) return parentBase;
    return resolveURL(attrs["xml:base"], parentBase) ?? parentBase;
}

function parseDate(raw) {
    if (!raw) return null;
    const text = cleanText(raw);
    if (!text) return null;
    const isoNormalized = text.replace(/([+-]\d{2})(\d{2})$/, "$1:$2");
    let ms = Date.parse(isoNormalized);
    if (Number.isFinite(ms)) return ms / 1000;
    const zones = {
        GMT: "+00:00", UTC: "+00:00", UT: "+00:00", Z: "+00:00",
        EST: "-05:00", EDT: "-04:00", CST: "-06:00", CDT: "-05:00",
        MST: "-07:00", MDT: "-06:00", PST: "-08:00", PDT: "-07:00"
    };
    const rfc = text.replace(/\b(GMT|UTC|UT|EST|EDT|CST|CDT|MST|MDT|PST|PDT|Z)\b/i, z => zones[z.toUpperCase()] ?? z);
    ms = Date.parse(rfc);
    return Number.isFinite(ms) ? ms / 1000 : null;
}

function stripMarkupOutsideTags(xml) {
    return String(xml ?? "")
        .replace(/<!--[\s\S]*?-->/g, "")
        .replace(/<!\[CDATA\[[\s\S]*?\]\]>/g, "");
}

function hasBalancedTag(markup, tagPattern) {
    const tokenRe = new RegExp("<(\\/?)(" + tagPattern + ")(?:\\s[^<>]*?)?(\\/?)>", "gi");
    let depth = 0;
    let sawTag = false;
    let match;
    while ((match = tokenRe.exec(markup)) !== null) {
        const closing = match[1] === "/";
        const selfClosing = match[3] === "/";
        if (closing && selfClosing) return false;
        sawTag = true;
        if (closing) {
            if (depth === 0) return false;
            depth -= 1;
        } else if (!selfClosing) {
            depth += 1;
        }
    }
    if (!sawTag || depth !== 0) return false;
    // Reject truncated trailing opening tag such as "<item" or "<entry>..." without ">".
    const unclosedBracket = new RegExp("<(?:\\/?)(?:" + tagPattern + ")(?:\\s[^>]*)?$", "i");
    return !unclosedBracket.test(markup);
}

function escapeRegExp(text) {
    return String(text ?? "").replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function tagPattern(name, atomPrefix) {
    if (name.includes(":")) return escapeRegExp(name);
    if (atomPrefix) return "(?:" + escapeRegExp(atomPrefix) + ":)?" + escapeRegExp(name);
    return "(?:[a-zA-Z_][\\w.-]*:)?" + escapeRegExp(name);
}

function tagMatch(block, names, atomPrefix) {
    for (const name of names) {
        const p = tagPattern(name, atomPrefix);
        const re = new RegExp("<(" + p + ")(\\s[^>]*)?>([\\s\\S]*?)<\\/\\1>", "i");
        const m = re.exec(block);
        if (m) return {text: m[3], attrs: parseAttributes(m[2] ?? "")};
    }
    return null;
}

function tagText(block, names, atomPrefix) {
    return tagMatch(block, names, atomPrefix)?.text ?? null;
}

function parseRSS(xml, baseURL) {
    const structure = stripMarkupOutsideTags(xml);
    const rootOpen = /<(rss|rdf:RDF)\b([^>]*)>/i.exec(structure);
    if (!rootOpen || !/<channel\b/i.test(structure)) return null;
    const rootTag = escapeRegExp(rootOpen[1]);
    if (!hasBalancedTag(structure, rootTag) || !hasBalancedTag(structure, "channel") ||
        (/<item\b/i.test(structure) && !hasBalancedTag(structure, "item"))) {
        return null;
    }

    const rootBase = resolveXMLBase(parseAttributes(rootOpen[2] ?? ""), baseURL);
    const firstItem = xml.search(/<item\b/i);
    const channelHead = firstItem >= 0 ? xml.slice(0, firstItem) : xml;
    const channelMatch = /<channel\b([^>]*)>([\s\S]*)/i.exec(channelHead);
    const channelBase = channelMatch ? resolveXMLBase(parseAttributes(channelMatch[1] ?? ""), rootBase) : rootBase;
    const feedTitle = channelMatch ? cleanText(tagText(channelMatch[2], ["title"]) ?? "") : "";

    const items = [];
    const itemRegex = /<item\b([^>]*)>([\s\S]*?)<\/item>/gi;
    let match;
    while ((match = itemRegex.exec(xml)) !== null) {
        const itemBase = resolveXMLBase(parseAttributes(match[1] ?? ""), channelBase);
        const block = match[2];
        const linkNode = tagMatch(block, ["link"]);
        const rawLink = linkNode ? unwrapCDATA(linkNode.text).trim() : "";
        const linkBase = linkNode ? resolveXMLBase(linkNode.attrs, itemBase) : itemBase;
        const guidTag = /<guid\b([^>]*)>([\s\S]*?)<\/guid>/i.exec(block);
        const guidAttrs = guidTag ? parseAttributes(guidTag[1]) : {};
        const rawGuid = guidTag ? unwrapCDATA(guidTag[2]).trim() : "";
        const guidBase = resolveXMLBase(guidAttrs, itemBase);
        const permalinkCandidate = guidAttrs.ispermalink !== "false" ? rawGuid : "";
        const url = rawLink
            ? resolveURL(rawLink, linkBase)
            : resolveURL(permalinkCandidate, guidBase);
        if (!url) continue;
        const title = cleanText(tagText(block, ["title"]) ?? "") || url;
        const author = cleanText(tagText(block, ["dc:creator", "author"]) ?? "") || null;
        const createdAt = parseDate(tagText(block, ["pubDate", "dc:date"]));
        items.push({id: rawGuid || url, url, title, subtitle: author, createdAt});
    }
    return {title: feedTitle || null, items};
}

function parseAtom(xml, baseURL) {
    const structure = stripMarkupOutsideTags(xml);
    const feedMatch = /<(?:([a-zA-Z_][\w.-]*):)?feed\b([^>]*)>/i.exec(structure);
    if (!feedMatch) return null;
    const prefix = feedMatch[1] ?? null;
    const rootAttrs = parseAttributes(feedMatch[2] ?? "");
    if (prefix) {
        const ns = rootAttrs["xmlns:" + prefix.toLowerCase()] ?? rootAttrs.xmlns;
        if (ns && ns !== "http://www.w3.org/2005/Atom") return null;
    } else if (rootAttrs.xmlns && rootAttrs.xmlns !== "http://www.w3.org/2005/Atom") {
        return null;
    }
    const feedTagPattern = tagPattern("feed", prefix);
    const entryTagPattern = tagPattern("entry", prefix);
    if (!hasBalancedTag(structure, feedTagPattern) ||
        (new RegExp("<" + entryTagPattern + "\\b", "i").test(structure) && !hasBalancedTag(structure, entryTagPattern))) {
        return null;
    }

    const feedBase = resolveXMLBase(rootAttrs, baseURL);
    const firstEntryRe = new RegExp("<" + entryTagPattern + "\\b", "i");
    const firstEntry = xml.search(firstEntryRe);
    const feedHead = firstEntry >= 0 ? xml.slice(0, firstEntry) : xml;
    const feedTitle = cleanText(tagText(feedHead, ["title"], prefix) ?? "");

    const items = [];
    const entryRegex = new RegExp("<(" + entryTagPattern + ")(\\s[^>]*)?>([\\s\\S]*?)<\\/\\1>", "gi");
    const linkPattern = tagPattern("link", prefix);
    const linkRegex = new RegExp("<" + linkPattern + "\\b([^>]*)\\/?>", "gi");
    let match;
    while ((match = entryRegex.exec(xml)) !== null) {
        const entryBase = resolveXMLBase(parseAttributes(match[2] ?? ""), feedBase);
        const block = match[3];
        let alternateHref = null;
        let alternateBase = entryBase;
        let fallbackHref = null;
        let fallbackBase = entryBase;
        linkRegex.lastIndex = 0;
        let linkMatch;
        while ((linkMatch = linkRegex.exec(block)) !== null) {
            const attrs = parseAttributes(linkMatch[1]);
            if (!attrs.href) continue;
            const linkBase = resolveXMLBase(attrs, entryBase);
            const rel = (attrs.rel ?? "alternate").toLowerCase();
            if (rel === "alternate" && !alternateHref) {
                alternateHref = attrs.href;
                alternateBase = linkBase;
            } else if (rel !== "enclosure" && rel !== "self" && !fallbackHref) {
                fallbackHref = attrs.href;
                fallbackBase = linkBase;
            }
        }
        const idNode = tagMatch(block, ["id"], prefix);
        const rawId = idNode ? unwrapCDATA(idNode.text).trim() : "";
        const idBase = idNode ? resolveXMLBase(idNode.attrs, entryBase) : entryBase;
        const url = alternateHref
            ? resolveURL(alternateHref, alternateBase)
            : (fallbackHref ? resolveURL(fallbackHref, fallbackBase) : resolveURL(rawId, idBase));
        if (!url) continue;
        const title = cleanText(tagText(block, ["title"], prefix) ?? "") || url;
        const authorBlock = tagText(block, ["author"], prefix);
        const author = cleanText((authorBlock ? tagText(authorBlock, ["name"], prefix) : null) ?? authorBlock ?? "") || null;
        const createdAt = parseDate(tagText(block, ["published"], prefix) ?? tagText(block, ["updated"], prefix));
        items.push({id: rawId || url, url, title, subtitle: author, createdAt});
    }
    return {title: feedTitle || null, items};
}

function parseFeed(xml, baseURL) {
    return parseRSS(xml, baseURL) ?? parseAtom(xml, baseURL);
}

function discoverFeedURLs(html, baseURL) {
    const cleaned = String(html ?? "").replace(/<!--[\s\S]*?-->/g, "");
    const linkRegex = /<link\b([^>]*)>/gi;
    const primary = [];
    const secondary = [];
    const seen = new Set();
    let match;
    while ((match = linkRegex.exec(cleaned)) !== null) {
        const attrs = parseAttributes(match[1]);
        const relTokens = (attrs.rel ?? "").toLowerCase().split(/\s+/).filter(Boolean);
        if (!relTokens.includes("alternate") || !attrs.href) continue;
        const mediaType = (attrs.type ?? "").split(";")[0].trim().toLowerCase();
        let isPrimary = false;
        if (mediaType === "application/rss+xml" || mediaType === "application/atom+xml") {
            isPrimary = true;
        } else if (mediaType === "application/xml" || mediaType === "text/xml" || mediaType === "application/rdf+xml") {
            const hint = (attrs.href + " " + (attrs.title ?? "")).toLowerCase();
            if (!hint.includes("rss") && !hint.includes("atom") && !hint.includes("feed")) continue;
        } else {
            continue;
        }
        const resolved = resolveURL(attrs.href, baseURL);
        const key = canonicalURLKey(resolved);
        if (!resolved || seen.has(key)) continue;
        seen.add(key);
        (isPrimary ? primary : secondary).push(resolved);
    }
    return primary.concat(secondary);
}

function finalizeItems(rawItems, limit, range, nowSeconds) {
    const seen = new Set();
    const deduped = [];
    const windows = {"24h": 86400, "7d": 7 * 86400, "30d": 30 * 86400};
    const cutoff = windows[range] != null ? nowSeconds - windows[range] : null;
    for (const item of rawItems) {
        if (cutoff != null && (item.createdAt == null || item.createdAt < cutoff)) continue;
        const key = canonicalURLKey(item.url);
        if (seen.has(key)) continue;
        seen.add(key);
        deduped.push(item);
    }
    const indexed = deduped.map((item, idx) => ({item, idx}));
    indexed.sort((a, b) => {
        const la = a.item.createdAt, lb = b.item.createdAt;
        if (la != null && lb != null && la !== lb) return lb - la;
        if (la != null && lb == null) return -1;
        if (la == null && lb != null) return 1;
        return a.idx - b.idx;
    });
    return indexed.slice(0, limit).map(entry => entry.item);
}

function fetchFeed(url, conditionalHeaders) {
    const headers = {
        Accept: "application/rss+xml, application/atom+xml, application/xml, text/xml;q=0.9, text/html;q=0.8, */*;q=0.5",
        ...conditionalHeaders
    };
    const response = cra.session.fetch(url, {headers});
    if (response.status === 0) fail("network");
    if (response.status === 304) return {notModified: true, response};
    if (response.status === 401 || response.status === 403) fail("notSignedIn");
    if (response.status === 429) fail("rateLimited");
    if (response.status < 200 || response.status >= 300) fail("unexpectedPage");
    return {notModified: false, response};
}

function refresh(input) {
    const state = input.state ?? {};
    const target = state.feedURL || input.settings?.feed;
    if (!target) fail("unexpectedPage");

    const rawLimit = Number(input.settings?.limit ?? 25);
    const limit = [5, 10, 25, 50].includes(rawLimit) ? rawLimit : 25;
    const range = ["24h", "7d", "30d", "all"].includes(input.settings?.range) ? input.settings.range : "all";
    const nowSeconds = typeof input.now === "number" ? input.now : Date.now() / 1000;
    const filterKey = limit + ":" + range;
    const canConditional = Boolean(state.feedURL) && state.lastFilterKey === filterKey;

    const conditional = {};
    if (canConditional && state.etag) conditional["If-None-Match"] = state.etag;
    if (canConditional && state.lastModified) conditional["If-Modified-Since"] = state.lastModified;

    let result = fetchFeed(target, conditional);
    if (result.notModified) {
        return {
            items: [],
            actions: [],
            preservedGroups: [],
            notModified: true,
            folderTitle: state.feedTitle || undefined,
            state: {
                feedURL: target,
                feedTitle: state.feedTitle ?? "",
                etag: headerValue(result.response.headers, "etag") ?? state.etag ?? "",
                lastModified: headerValue(result.response.headers, "last-modified") ?? state.lastModified ?? "",
                lastFilterKey: filterKey
            }
        };
    }

    let response = result.response;
    let finalURL = response.url || target;
    let parsed = parseFeed(response.body, finalURL);

    if (!parsed) {
        const candidates = discoverFeedURLs(response.body, finalURL);
        const currentOrigin = parseURLParts(finalURL)?.origin;
        for (const candidate of candidates) {
            if (parseURLParts(candidate)?.origin !== currentOrigin) continue;
            const retryConditional = {};
            if (canConditional && candidate === state.feedURL) {
                if (state.etag) retryConditional["If-None-Match"] = state.etag;
                if (state.lastModified) retryConditional["If-Modified-Since"] = state.lastModified;
            }
            result = fetchFeed(candidate, retryConditional);
            if (result.notModified) {
                return {
                    items: [],
                    actions: [],
                    preservedGroups: [],
                    notModified: true,
                    folderTitle: state.feedTitle || undefined,
                    state: {
                        feedURL: candidate,
                        feedTitle: state.feedTitle ?? "",
                        etag: headerValue(result.response.headers, "etag") ?? state.etag ?? "",
                        lastModified: headerValue(result.response.headers, "last-modified") ?? state.lastModified ?? "",
                        lastFilterKey: filterKey
                    }
                };
            }
            response = result.response;
            finalURL = response.url || candidate;
            parsed = parseFeed(response.body, finalURL);
            if (parsed) break;
        }
    }

    if (!parsed) fail("unexpectedPage");

    const etag = headerValue(response.headers, "etag") ?? "";
    const lastModified = headerValue(response.headers, "last-modified") ?? "";
    const feedTitle = parsed.title ?? state.feedTitle ?? "";
    const nextState = {
        feedURL: finalURL,
        feedTitle,
        lastFilterKey: filterKey
    };
    if (etag) nextState.etag = etag;
    if (lastModified) nextState.lastModified = lastModified;

    return {
        items: finalizeItems(parsed.items, limit, range, nowSeconds),
        actions: [],
        preservedGroups: [],
        folderTitle: feedTitle || undefined,
        state: nextState
    };
}

function hostOf(url) {
    return parseURLParts(url)?.host ?? String(url ?? "").replace(/^https?:\/\//, "").split(/[/?#]/)[0];
}

return {
    describe() { return presentation; },
    refresh,
    signIn(input) {
        const feedURL = input.state?.feedURL || input.settings?.feed || "";
        const feedTitle = input.state?.feedTitle || "";
        const host = hostOf(feedURL);
        return {
            title: "Open Feed…",
            url: feedURL || "https://example.com",
            warning: "Sign in to access this feed.",
            emptyText: "New articles from this feed will show up here automatically",
            failureText: "We’re having trouble loading this feed; click here to open it in a tab.",
            failureURL: feedURL || undefined,
            instanceLabel: feedTitle ? feedTitle : "RSS (" + host + ")",
            detailLabel: feedURL || host
        };
    },
    pageChanged(input) {
        return {state: input.state ?? {}, refreshAfter: [], checkSignIn: false};
    }
};
