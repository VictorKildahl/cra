@testable import CraCore
import Foundation
import Testing

struct BrowserHeadersDNRTests {
    @Test(arguments: [
        ("||example.com", "https://example.com/", true),
        ("||example.com", "http://example.com/", true),
        ("||example.com", "https://example.com", true),
        ("||example.com", "https://sub.example.com/", true),
        ("||example.com", "https://a.b.c.example.com/path", true),
        ("||example.com", "https://example.com:8443/api", true),
        ("||example.com", "https://example.com.", true),
        ("||example.com", "HTTP://SUB.EXAMPLE.COM/Path", true),
        ("||EXAMPLE.COM/API", "https://sub.example.com/api/v1", true),
        ("||example.com", "https://notexample.com/", false),
        ("||example.com", "https://myexample.com/path", false),
        // Chromium DNR `||` is a left subdomain anchor only; `^` or `/` anchors the right boundary.
        ("||example.com", "https://example.com.evil.com/", true),
        ("||example.com^", "https://example.com.evil.com/", false),
        ("||example.com/", "https://example.com.evil.com/", false),
        ("||example.com^", "https://example.com.", false),
        // Query, path, and fragment embedded URLs must never match.
        ("||example.com", "https://evil.com/?next=http://example.com", false),
        ("||example.com", "https://evil.com?next=http://example.com", false),
        ("||example.com", "https://evil.com/http://example.com", false),
        ("||example.com", "https://evil.com/#http://example.com", false),
        ("||example.com", "https://evil.com#http://example.com", false),
        ("||example.com", "https://evil.com/@example.com", false),
        ("||example.com", "https://evil.com\\@example.com/", false),
        // Userinfo before the last '@' must not spoof or block the real host.
        ("||example.com", "https://user:pass@example.com/a", true),
        ("||example.com", "https://user@sub.example.com/a", true),
        ("||example.com", "https://@example.com/a", true),
        ("||example.com", "https://example.com@evil.com/", false),
        ("||example.com", "https://user.example.com@evil.com/", false),
        ("||example.com", "https://evil@foo.example.com@attacker.com/", false),
        ("||example.com", "https://a@example.com@attacker.com/", false),
        ("||example.com", "https://example.com@/", false),
        // Ports must stay outside host candidate scanning while still matching when specified in filter.
        ("||example.com:8443/api", "https://example.com:8443/api", true),
        ("||example.com:8443/api", "https://sub.example.com:8443/api/v1", true),
        ("||example.com:8443/api", "https://example.com:9000/api", false),
        ("||8080", "https://evil.com:8080/", false),
        ("||2.3", "https://evil.com:1.2.3/", false),
        // IPv6 literals.
        ("||[::1]", "http://[::1]:8080/path", true),
        ("||[::1]^", "http://[::1]:8080/path", true),
        ("||[::1]/api", "http://[::1]:8080/api", false),
        ("||192.0.2.1", "http://[::ffff:192.0.2.1]/", false),
        // Separators, end anchors, and wildcards.
        ("||example.com^", "https://example.com:8080", true),
        ("||example.com^", "https://example.com", true),
        ("||example.com^", "https://sub.example.com/v1", true),
        ("||example.com^", "https://example.com?a=1", true),
        ("||example.com|", "https://example.com", true),
        ("||example.com|", "https://sub.example.com", true),
        ("||example.com|", "https://example.com/", false),
        ("||example.com|", "https://example.com\n", false),
        ("||example.com/api|", "https://example.com/api", true),
        ("||example.com/api|", "https://sub.example.com/api", true),
        ("||example.com/api|", "https://example.com/api/v2", false),
        ("||example.com/*/v1", "https://example.com/a/b/v1", true),
        ("||example.com/*/v1", "https://sub.example.com/foo/v1?x=1", true),
        ("||example.com/*/v1", "https://notexample.com/a/v1", false),
        ("||api.*.example.com", "https://api.us.example.com/", true),
        ("||api.*.example.com", "https://x.api.us.example.com/", true),
        ("||api.*.example.com", "https://evil.com/?q=api.us.example.com", false),
        ("||example.com/***v1", "https://sub.example.com/a/b/v1", true),
        // Degenerate domain anchors and third leading pipe must not turn into match-all or strip '|'.
        ("||", "https://example.com/", false),
        ("||*", "https://example.com/", false),
        ("||*example.com", "https://example.com/", false),
        ("|||", "https://example.com/", false),
        ("|||example.com", "https://example.com/", false),
        // Regex metacharacters are matched literally.
        ("||example.com", "https://exampleXcom/", false),
        ("||a+b.example.com", "https://a+b.example.com/", true),
        ("||a+b.example.com", "https://aab.example.com/", false),
        ("||example.com/v1?foo=bar", "https://sub.example.com/v1?foo=bar", true),
        ("||example.com/v1?foo=bar", "https://sub.example.com/v1foo=bar", false),
        // Schemes: Chromium DNR `||` matches authority schemes, not opaque/non-authority URIs.
        ("||example.com", "ws://example.com/socket", true),
        ("||example.com", "wss://sub.example.com/socket", true),
        ("||example.com", "ftp://example.com/file", true),
        ("||example.com", "javascript:alert('http://example.com')", false),
        ("||example.com", "data:text/html,http://example.com", false),
        ("||example.com", "file:///example.com", false),
        ("||example.com", "about:blank", false),
        ("||example.com", "https:///example.com", false),
        ("||example.com", "https://", false),
        // Non-`||` patterns keep existing behavior.
        ("|https://example.com", "https://example.com/api", true),
        ("|https://example.com", "http://example.com/api", false),
        ("|https://example.com", "https://evil.com/?u=https://example.com", false),
        ("/api/", "https://example.com/api/v1", true),
        ("/api/", "https://example.com/static/a.js", false),
        ("file.js|", "https://example.com/file.js", true),
        ("file.js|", "https://example.com/file.js?v=1", false),
        ("*bar*", "https://example.com/foo/bar/baz", true),
    ])
    func matchesDNRURLFilterEdgeCases(filter: String, url: String, expected: Bool) {
        #expect(
            BrowserHeaders.matchesDNRURLFilter(filter, url: url) == expected,
            "filter=\(filter) url=\(url) expected=\(expected)"
        )
    }

    @Test func ruleMatchesURLRespectsSchemeDomainsAndDomainAnchoredFilter() {
        let globalFilter = BrowserHeaders.Rule(
            id: "global-filter",
            domains: [],
            urlFilter: "||example.com^",
            requestHeaders: [BrowserHeaders.HeaderEntry(name: "x-canary", value: .set("1"))],
            responseHeaders: []
        )
        #expect(BrowserHeaders.rule(globalFilter, matchesURL: "https://example.com/api"))
        #expect(BrowserHeaders.rule(globalFilter, matchesURL: "https://sub.example.com/api"))
        #expect(BrowserHeaders.rule(globalFilter, matchesURL: "http://user:pass@a.b.example.com:8080/x"))
        #expect(!BrowserHeaders.rule(globalFilter, matchesURL: "https://notexample.com/"))
        #expect(!BrowserHeaders.rule(globalFilter, matchesURL: "https://example.com.evil.com/"))
        #expect(!BrowserHeaders.rule(globalFilter, matchesURL: "https://evil.com/?next=http://example.com"))
        #expect(!BrowserHeaders.rule(globalFilter, matchesURL: "https://example.com@evil.com/"))
        #expect(!BrowserHeaders.rule(globalFilter, matchesURL: "ftp://example.com/file"))
        #expect(!BrowserHeaders.rule(globalFilter, matchesURL: "ws://example.com/socket"))

        let scopedFilter = BrowserHeaders.Rule(
            id: "scoped-filter",
            domains: ["example.com"],
            urlFilter: "||sub.example.com",
            requestHeaders: [BrowserHeaders.HeaderEntry(name: "x-sub", value: .set("1"))],
            responseHeaders: []
        )
        #expect(BrowserHeaders.rule(scopedFilter, matchesURL: "https://sub.example.com/"))
        #expect(BrowserHeaders.rule(scopedFilter, matchesURL: "https://deep.sub.example.com/"))
        #expect(!BrowserHeaders.rule(scopedFilter, matchesURL: "https://example.com/"))
        #expect(!BrowserHeaders.rule(scopedFilter, matchesURL: "https://sub.other.com/"))
    }

    @Test func detectConflictsAndVisibleHeadersUseDomainAnchoredURLFilter() throws {
        var store = BrowserHeaders.Store()
        let owner = UUID()
        let result = store.set(
            arguments: [
                "id": "domain-anchor",
                "domains": ["*"],
                "urlFilter": "||example.com^",
                "requestHeaders": ["x-canary-env": "canary-1"],
            ],
            ownerID: owner,
            agentName: "Cra"
        )
        guard case .success = result else {
            Issue.record("Expected domain-anchor rule set to succeed")
            return
        }

        // Subdomain request with overwritten wire header must report conflict and unredact.
        let subConflicts = BrowserHeaders.detectConflicts(
            target: .request,
            wireHeaders: ["x-canary-env": "overwritten"],
            url: "https://sub.example.com/api/v1",
            rules: store.rules
        )
        #expect(subConflicts.count == 1)
        let firstConflict = try #require(subConflicts.first)
        #expect(firstConflict.ruleID == "domain-anchor")
        #expect(firstConflict.actual == "overwritten")
        #expect(store.visibleHeaders(forURL: "https://sub.example.com/api/v1", owners: [owner]).request == ["x-canary-env"])

        // Embedded query URL and userinfo-spoofed host must not trigger false conflicts or unredaction.
        for decoyURL in [
            "https://evil.com/?next=http://example.com",
            "https://evil.com/http://example.com",
            "https://example.com@evil.com/",
            "https://example.com.evil.com/",
        ] {
            let decoyConflicts = BrowserHeaders.detectConflicts(
                target: .request,
                wireHeaders: ["x-canary-env": "unrelated"],
                url: decoyURL,
                rules: store.rules
            )
            #expect(decoyConflicts.isEmpty, "Unexpected conflict for \(decoyURL)")
            #expect(store.visibleHeaders(forURL: decoyURL, owners: [owner]) == .empty, "Unexpected unredaction for \(decoyURL)")
        }
    }

    @Test func longHostAndRepeatedWildcardsDoNotHang() {
        let manyLabels = "https://" + String(repeating: "a.", count: 1000) + "notexample.com/path"
        #expect(!BrowserHeaders.matchesDNRURLFilter("||example.com", url: manyLabels))

        let repeatedWildcards = "||example.com" + String(repeating: "*a", count: 8) + "***end"
        let nonMatchingPath = "https://sub.example.com/" + String(repeating: "a", count: 60) + "x"
        #expect(!BrowserHeaders.matchesDNRURLFilter(repeatedWildcards, url: nonMatchingPath))
    }
}
