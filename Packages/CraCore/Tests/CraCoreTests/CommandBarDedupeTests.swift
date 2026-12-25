import Foundation
import CraCore
import Testing

/// The command bar lists a page once, and an open tab keeps its row.
struct CommandBarDedupeTests {
    typealias Row = CommandBarDedupe.Row

    @Test func comparableAddress() {
        #expect(CommandBarDedupe.comparableURL("https://www.semrush.com/projects/") == "https://semrush.com/projects")
        #expect(CommandBarDedupe.comparableURL("https://semrush.com/projects") == "https://semrush.com/projects")
        #expect(CommandBarDedupe.comparableURL("https://YouTube.com") == "https://youtube.com")
        #expect(CommandBarDedupe.comparableURL("https://www.youtube.com/") == "https://youtube.com")
        #expect(CommandBarDedupe.comparableURL("https://www.youtube.com/watch?v=x") == "https://youtube.com/watch?v=x")
    }

    /// Arc 1.171: "semrush" completes to semrush.com/projects, "umami" to umami.kildahl.dk/dashboard.
    @Test func completionAddress() {
        #expect(CommandBarDedupe.completionAddress("https://www.semrush.com/projects/") == "semrush.com/projects")
        #expect(CommandBarDedupe.completionAddress("https://umami.kildahl.dk/dashboard") == "umami.kildahl.dk/dashboard")
        #expect(CommandBarDedupe.completionAddress("https://youtube.com") == "youtube.com")
    }

    /// YouTube pages share titles, so they also match by host and title.
    @Test func keys() {
        #expect(CommandBarDedupe.keys(id: "hist:x", url: "https://www.youtube.com/?app=desktop", title: "YouTube")
                == ["https://youtube.com?app=desktop", "www.youtube.com|youtube"])
        #expect(CommandBarDedupe.keys(id: "hist:y", url: "https://example.com/a/", title: "A") == ["https://example.com/a"])
        #expect(CommandBarDedupe.keys(id: "cmd:settings", url: nil, title: "Settings") == ["cmd:settings"])
    }

    /// X, 1 Nov 2026: "YouTube" history (many visits) outscored the pinned YouTube tab and took
    /// its row; Return then opened a new tab. The tab keeps the row, at the history's score.
    @Test func openTabWinsItsPage() {
        let tab = CommandBarDedupe.keys(id: "tab:1", url: "https://youtube.com", title: "YouTube")
        let history = CommandBarDedupe.keys(id: "hist:1", url: "https://www.youtube.com/", title: "YouTube")
        let rows = [Row(keys: history, score: 128, isOpenTab: false),
                    Row(keys: ["https://youtube.com/feed"], score: 72, isOpenTab: false),
                    Row(keys: tab, score: 100, isOpenTab: true)]
        let kept = CommandBarDedupe.kept(rows)
        #expect(kept.map(\.index) == [2, 1])
        #expect(kept.map(\.score) == [128, 72])
    }

    /// Arc 1.171 hid both address variants of the pinned Semrush tab's page and kept another page.
    @Test func addressVariantsFoldIntoTheTab() {
        func row(_ url: String, _ title: String, _ score: Double, tab: Bool = false) -> Row {
            Row(keys: CommandBarDedupe.keys(id: url, url: url, title: title), score: score, isOpenTab: tab)
        }
        let rows = [row("https://semrush.com/projects/", "Semrush nowww variant", 110),
                    row("https://www.semrush.com/projects", "Semrush noslash variant", 105),
                    row("https://www.semrush.com/analytics/", "Semrush analytics control", 90),
                    row("https://www.semrush.com/projects/", "Semrush", 100, tab: true)]
        #expect(CommandBarDedupe.kept(rows).map(\.index) == [3, 2])
    }

    /// Without an open tab the best row stays; of two open tabs, the better one.
    @Test func bestRowOtherwise() {
        let history = [Row(keys: ["a"], score: 60, isOpenTab: false), Row(keys: ["a"], score: 80, isOpenTab: false)]
        #expect(CommandBarDedupe.kept(history).map(\.index) == [1])
        let tabs = [Row(keys: ["a"], score: 90, isOpenTab: true), Row(keys: ["a"], score: 95, isOpenTab: true), Row(keys: ["a"], score: 99, isOpenTab: false)]
        #expect(CommandBarDedupe.kept(tabs).map(\.index) == [1])
        #expect(CommandBarDedupe.kept(tabs).map(\.score) == [99])
    }

    /// A row sharing one key with each of two others joins them into one page.
    @Test func sharedKeysChain() {
        let rows = [Row(keys: ["p1", "t"], score: 50, isOpenTab: false), Row(keys: ["p2"], score: 60, isOpenTab: true),
                    Row(keys: ["p2", "t"], score: 40, isOpenTab: false)]
        #expect(CommandBarDedupe.kept(rows).map(\.index) == [1])
    }

    /// Different pages all stay, best first; equal scores keep their order.
    @Test func distinctRowsStayInScoreOrder() {
        let rows = [Row(keys: ["a"], score: 50, isOpenTab: false), Row(keys: ["b"], score: 70, isOpenTab: true), Row(keys: ["c"], score: 50, isOpenTab: false)]
        #expect(CommandBarDedupe.kept(rows).map(\.index) == [1, 0, 2])
        #expect(CommandBarDedupe.kept([]).isEmpty)
    }

    private static func refComparableURL(_ url: String) -> String {
        guard var c = URLComponents(string: url), let host = c.host?.lowercased() else { return url }
        c.host = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if c.path.hasSuffix("/") { c.path.removeLast() }
        return c.string ?? url
    }

    private static func refCompletionAddress(_ url: String) -> String {
        var s = refComparableURL(url)
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        return s
    }

    private static func refKeys(id: String, url: String?, title: String) -> [String] {
        guard let url, let host = URL(string: url)?.host?.lowercased() else { return [id] }
        let page = refComparableURL(url)
        return CommandBarDedupe.titleAndHostHosts.contains(host) ? [page, "\(host)|\(title.lowercased())"] : [page]
    }

    /// Fast UTF-8 parser matches Foundation URLComponents/URL across edge cases and 1,200+ fuzzed URLs.
    @Test func fastParserMatchesFoundationParity() {
        let edgeCases = [
            "", "a", "://", "https://", "https:///path", "not a url", "/relative/path/",
            "HTTPS://WWW.Example.COM:8080/Path/?a=1&b=2#Frag",
            "http://www./path/",
            "http://www.",
            "https://example.com/",
            "https://example.com/a/b/",
            "https://example.com/a/b//",
            "https://example.com:0/x/",
            "https://example.com:65535/x",
            "https://example.com:080/x/",
            "https://example.com:99999/x/",
            "https://example.com:/x/",
            "https://example.com:abc/x/",
            "https://user:pass@www.example.com/path/",
            "https://[::1]:8080/path/",
            "https://www.example.com/a%2Fb/",
            "https://www.example.com/a%2Fb",
            "https://www.example.com/bad%ZZescape/",
            "https://www.example.com/a%20b?q=1%262#h%233",
            "https://münchen.de/über/",
            "https://www.xn--mnchen-3ya.de/path/",
            "https://WWW.YOUTUBE.COM/watch?v=abc",
            "https://GITHUB.com/org/repo/",
            "https://example.com/path with spaces/",
            "https://example.com/\tctrl\n",
            "chrome://settings/searchEngines",
            "file:///Users/test/file.html",
            "mailto:user@example.com",
            "custom+scheme-1.0://SUB.Example.ORG:443/p/?k=v#f",
            "https://example.com?only=query",
            "https://example.com#onlyfrag",
        ]
        for url in edgeCases {
            #expect(CommandBarDedupe.comparableURL(url) == Self.refComparableURL(url), "comparableURL mismatch for \(url)")
            #expect(CommandBarDedupe.completionAddress(url) == Self.refCompletionAddress(url), "completionAddress mismatch for \(url)")
            #expect(CommandBarDedupe.keys(id: "id", url: url, title: "Title") == Self.refKeys(id: "id", url: url, title: "Title"), "keys mismatch for \(url)")
        }

        // Deterministic LCG fuzzer covering 1,200 mixed ASCII/IDN/edge URLs.
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) & 0x7FFF_FFFF)
        }
        let schemes = ["https://", "http://", "HTTPS://", "chrome://", "custom+app://", "ftp://", ""]
        let hosts = ["example.com", "www.example.com", "WWW.Example.COM", "www.youtube.com", "github.com",
                     "sub.domain.org", "münchen.de", "www.", "[::1]", "user:p@example.com", "localhost", ""]
        let ports = ["", ":80", ":443", ":8080", ":0", ":65535", ":080", ":99999", ":"]
        let paths = ["", "/", "/a", "/a/", "/a/b/c/", "/a%20b", "/a%2Fb/", "/%ZZ/", "/café/", "/a//"]
        let queries = ["", "?a=1", "?q=hello%20world&x=2", "?k=v&m=n", "?bad=%ZZ"]
        let frags = ["", "#top", "#s%201", "#a/b?c"]
        for i in 0..<1200 {
            let url = schemes[next() % schemes.count]
                + hosts[next() % hosts.count]
                + ports[next() % ports.count]
                + paths[next() % paths.count]
                + queries[next() % queries.count]
                + frags[next() % frags.count]
            let title = i % 3 == 0 ? "YouTube" : "Page \(i)"
            #expect(CommandBarDedupe.comparableURL(url) == Self.refComparableURL(url), "fuzz comparableURL[\(i)] mismatch for \(url)")
            #expect(CommandBarDedupe.completionAddress(url) == Self.refCompletionAddress(url), "fuzz completionAddress[\(i)] mismatch for \(url)")
            #expect(CommandBarDedupe.keys(id: "id:\(i)", url: url, title: title) == Self.refKeys(id: "id:\(i)", url: url, title: title), "fuzz keys[\(i)] mismatch for \(url)")
        }
    }
}
