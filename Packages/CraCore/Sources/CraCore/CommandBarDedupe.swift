import Foundation

/// The command bar lists a page once. Rows name the same page when their addresses match without
/// `www.` and a trailing slash, or, for sites whose pages share titles, when host and title match
/// (Arc's dedupByTitleAndHostList). Of such rows the open tab's stays, so Return switches to the
/// tab instead of opening the page again, and it lists with the best score among them. Reported
/// on X, 1 Nov 2026: a pinned YouTube tab lost its row to a YouTube history entry that had more
/// visits, and Return opened a new tab. Arc 1.171, offline copy with injected history, 2 Nov 2026:
/// "semrush" listed the pinned tab at www.semrush.com/projects/ and hid the history entries for
/// semrush.com/projects/ and www.semrush.com/projects (more visits, other titles), while
/// www.semrush.com/analytics/ stayed.
public enum CommandBarDedupe {
    /// Arc's command_bar_behavior.json: dedupByTitleAndHostList.
    public static let titleAndHostHosts: Set<String> = [
        "figma.com", "www.figma.com", "notion.so", "www.notion.so", "github.com", "zoom.us", "maps.google.com",
        "console.cloud.google.com", "app.slack.com", "linear.app", "www.youtube.com", "docs.google.com", "mail.google.com",
    ]

    /// The address rows are compared by: no `www.`, no trailing slash, the host lowercased.
    public static func comparableURL(_ url: String) -> String {
        if let result = fastParse(url, needHost: false, stripScheme: false)?.address { return result }
        return comparableURLFallback(url)
    }

    /// What an open tab completes the typed text to (Arc): its address without the scheme,
    /// `www.` and a trailing slash, "semrush.com/projects".
    public static func completionAddress(_ url: String) -> String {
        if let result = fastParse(url, needHost: false, stripScheme: true)?.address { return result }
        var s = comparableURLFallback(url)
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        return s
    }

    /// The keys a row matches others by. Commands and rows without an address keep their `id`.
    public static func keys(id: String, url: String?, title: String) -> [String] {
        guard let url else { return [id] }
        let host: String
        let page: String
        if let parsed = fastParse(url, needHost: true, stripScheme: false), let parsedHost = parsed.host {
            host = parsedHost
            page = parsed.address
        } else {
            guard let fallbackHost = URL(string: url)?.host?.lowercased() else { return [id] }
            host = fallbackHost
            page = comparableURLFallback(url)
        }
        return titleAndHostHosts.contains(host) ? [page, "\(host)|\(title.lowercased())"] : [page]
    }

    private static func comparableURLFallback(_ url: String) -> String {
        guard var c = URLComponents(string: url), let host = c.host?.lowercased() else { return url }
        c.host = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if c.path.hasSuffix("/") { c.path.removeLast() }
        return c.string ?? url
    }

    /// Single-pass UTF-8 parser for standard ASCII `scheme://host[:port][/path][?query][#fragment]` URLs.
    /// Falls back to `nil` (Foundation `URL`/`URLComponents`) on userinfo, IPv6, empty host, non-ASCII,
    /// unusual ports, invalid percent escapes, or percent-encoded paths ending with `/`.
    private static func fastParse(_ url: String, needHost: Bool, stripScheme: Bool) -> (host: String?, address: String)? {
        url.utf8.withContiguousStorageIfAvailable { buf -> (host: String?, address: String)? in
            let n = buf.count
            guard n >= 5 else { return nil }

            // 1. Scheme: [A-Za-z][A-Za-z0-9+.-]* followed by "://"
            let b0 = buf[0]
            guard (b0 >= 0x41 && b0 <= 0x5A) || (b0 >= 0x61 && b0 <= 0x7A) else { return nil }
            var i = 1
            while i < n {
                let b = buf[i]
                if b == 0x3A { break } // ':'
                guard (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A)
                    || (b >= 0x30 && b <= 0x39) || b == 0x2B || b == 0x2D || b == 0x2E else { return nil }
                i += 1
            }
            guard i + 3 < n && buf[i] == 0x3A && buf[i + 1] == 0x2F && buf[i + 2] == 0x2F else { return nil }
            let hostStart = i + 3
            i = hostStart

            // 2. Host: non-empty [A-Za-z0-9.-]+
            var hostHasUpper = false
            while i < n {
                let b = buf[i]
                if b == 0x2F || b == 0x3A || b == 0x3F || b == 0x23 { break } // '/', ':', '?', '#'
                if b >= 0x61 && b <= 0x7A {
                    i += 1
                } else if b >= 0x41 && b <= 0x5A {
                    hostHasUpper = true
                    i += 1
                } else if (b >= 0x30 && b <= 0x39) || b == 0x2D || b == 0x2E {
                    i += 1
                } else {
                    return nil
                }
            }
            let hostEnd = i
            let hostLen = hostEnd - hostStart
            guard hostLen > 0 else { return nil }

            let hasWWW = hostLen >= 4
                && (buf[hostStart] | 0x20) == 0x77
                && (buf[hostStart + 1] | 0x20) == 0x77
                && (buf[hostStart + 2] | 0x20) == 0x77
                && buf[hostStart + 3] == 0x2E

            // 3. Optional port: ":" followed by 1..5 ASCII digits, no leading zero (unless "0"), <= 65535.
            if i < n && buf[i] == 0x3A {
                i += 1
                let portStart = i
                var portVal = 0
                while i < n {
                    let b = buf[i]
                    if b == 0x2F || b == 0x3F || b == 0x23 { break }
                    guard b >= 0x30 && b <= 0x39 else { return nil }
                    portVal = portVal * 10 + Int(b - 0x30)
                    i += 1
                    if i - portStart > 5 { return nil }
                }
                let portLen = i - portStart
                guard portLen >= 1, portVal <= 65535, portLen == 1 || buf[portStart] != 0x30 else { return nil }
            }

            // 4. Optional path: "/" followed by valid RFC 3986 path bytes or %XX hex escapes.
            var pathStart = i
            var pathHasPercent = false
            if i < n && buf[i] == 0x2F {
                pathStart = i
                i += 1
                while i < n {
                    let b = buf[i]
                    if b == 0x3F || b == 0x23 { break } // '?', '#'
                    if b == 0x25 { // '%'
                        guard i + 2 < n && isHex(buf[i + 1]) && isHex(buf[i + 2]) else { return nil }
                        pathHasPercent = true
                        i += 3
                    } else if isPathByte(b) {
                        i += 1
                    } else {
                        return nil
                    }
                }
            }
            let pathEnd = i
            let dropTrailingSlash = pathEnd > pathStart && buf[pathEnd - 1] == 0x2F
            // URLComponents re-encodes percent escapes when c.path is mutated (e.g. %2F -> /).
            if dropTrailingSlash && pathHasPercent { return nil }

            // 5. Optional query: "?" followed by valid RFC 3986 query bytes or %XX hex escapes.
            if i < n && buf[i] == 0x3F {
                i += 1
                while i < n {
                    let b = buf[i]
                    if b == 0x23 { break } // '#'
                    if b == 0x25 {
                        guard i + 2 < n && isHex(buf[i + 1]) && isHex(buf[i + 2]) else { return nil }
                        i += 3
                    } else if isQueryByte(b) {
                        i += 1
                    } else {
                        return nil
                    }
                }
            }

            // 6. Optional fragment: "#" followed by valid RFC 3986 fragment bytes or %XX hex escapes.
            if i < n && buf[i] == 0x23 {
                i += 1
                while i < n {
                    let b = buf[i]
                    if b == 0x25 {
                        guard i + 2 < n && isHex(buf[i + 1]) && isHex(buf[i + 2]) else { return nil }
                        i += 3
                    } else if isQueryByte(b) {
                        i += 1
                    } else {
                        return nil
                    }
                }
            }

            let host: String?
            if needHost {
                if !hostHasUpper {
                    host = String(decoding: buf[hostStart..<hostEnd], as: UTF8.self)
                } else {
                    var hb = [UInt8]()
                    hb.reserveCapacity(hostLen)
                    for j in hostStart..<hostEnd {
                        let b = buf[j]
                        hb.append((b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b)
                    }
                    host = String(decoding: hb, as: UTF8.self)
                }
            } else {
                host = nil
            }

            if !stripScheme && !hostHasUpper && !hasWWW && !dropTrailingSlash {
                return (host, url)
            }

            let prefixStart = stripScheme ? hostStart : 0
            let compHostStart = hasWWW ? hostStart + 4 : hostStart
            let compPathEnd = dropTrailingSlash ? pathEnd - 1 : pathEnd
            let outLen = (n - prefixStart) - (hasWWW ? 4 : 0) - (dropTrailingSlash ? 1 : 0)
            var out = [UInt8]()
            out.reserveCapacity(outLen)
            if !stripScheme {
                out.append(contentsOf: buf[0..<hostStart])
            }
            if !hostHasUpper {
                out.append(contentsOf: buf[compHostStart..<hostEnd])
            } else {
                for j in compHostStart..<hostEnd {
                    let b = buf[j]
                    out.append((b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b)
                }
            }
            out.append(contentsOf: buf[hostEnd..<compPathEnd])
            if pathEnd < n {
                out.append(contentsOf: buf[pathEnd..<n])
            }
            return (host, String(decoding: out, as: UTF8.self))
        } ?? nil
    }

    @inline(__always)
    private static func isHex(_ b: UInt8) -> Bool {
        (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66)
    }

    @inline(__always)
    private static func isPathByte(_ b: UInt8) -> Bool {
        if (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A) || (b >= 0x30 && b <= 0x39) { return true }
        switch b {
        case 0x21, 0x24, 0x26, 0x27, 0x28, 0x29, 0x2A, 0x2B, 0x2C, 0x2D, 0x2E, 0x2F,
             0x3A, 0x3B, 0x3D, 0x40, 0x5F, 0x7E:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    private static func isQueryByte(_ b: UInt8) -> Bool {
        b == 0x3F || isPathByte(b)
    }

    public struct Row: Equatable {
        public let keys: [String]
        public let score: Double
        public let isOpenTab: Bool

        public init(keys: [String], score: Double, isOpenTab: Bool) {
            self.keys = keys
            self.score = score
            self.isOpenTab = isOpenTab
        }
    }

    /// The rows kept, as indices into `rows` with the score each lists with, best first (rows
    /// with equal scores in the order given). Rows sharing any key are one page.
    public static func kept(_ rows: [Row]) -> [(index: Int, score: Double)] {
        // Union rows that share a key; the group's root is its first row.
        var parent = Array(rows.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }
            return i
        }
        var byKey: [String: Int] = [:]
        for (i, row) in rows.enumerated() {
            for k in row.keys {
                if let j = byKey[k] {
                    let (a, b) = (root(i), root(j))
                    if a != b { parent[max(a, b)] = min(a, b) }
                } else {
                    byKey[k] = i
                }
            }
        }
        var best: [Int: (index: Int, score: Double)] = [:]
        var order: [Int] = []
        for (i, row) in rows.enumerated() {
            let g = root(i)
            guard let held = best[g] else {
                best[g] = (i, row.score)
                order.append(g)
                continue
            }
            let current = rows[held.index]
            let wins = row.isOpenTab != current.isOpenTab ? row.isOpenTab : row.score > current.score
            best[g] = (wins ? i : held.index, max(held.score, row.score))
        }
        return order.enumerated().map { (offset: $0.offset, kept: best[$0.element]!) }
            .sorted { a, b in a.kept.score != b.kept.score ? a.kept.score > b.kept.score : a.offset < b.offset }
            .map(\.kept)
    }
}
