import Foundation

/// Page-side link filtering and deduplication for `page_read`: keeps up to `limit` unique `(text, url)` links
/// while dropping empty/whitespace and `javascript:` hrefs before the cap so leading noise never hides valid links.
public enum MCPReadLinks {
    public static let limit = 50

    /// Defines `seenLinks` and `pushLink(a)`. Expects `cut(s, n)` and `links = []` in scope.
    public static let script = """
          const seenLinks = new Set();
          const pushLink = a => {
            if (links.length >= \(limit) || !(a instanceof HTMLAnchorElement)) return;
            const raw = a.getAttribute('href');
            if (raw === null) return;
            const trimmed = raw.replace(/^[\\u0000-\\u0020]+|[\\u0000-\\u0020]+$/g, '');
            if (!trimmed || !trimmed.trim()) return;
            const proto = String(a.protocol || '').toLowerCase();
            if (proto === 'javascript:' || /^javascript:/i.test(trimmed.replace(/[\\t\\n\\r]+/g, ''))) return;
            const url = cut(a.href || '', 1000);
            if (!url.trim() || /^javascript:/i.test(url.trim())) return;
            const text = cut(a.innerText || '', 150);
            const key = text.length + ':' + text + '\\0' + url;
            if (seenLinks.has(key)) return;
            seenLinks.add(key);
            links.push({text, url});
          };
    """
}
