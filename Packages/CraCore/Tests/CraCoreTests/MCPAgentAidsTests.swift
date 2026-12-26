import CraCore
import Foundation
import Testing

struct MCPAgentAidsTests {
    typealias E = MCPChanges.Element

    @Test func changesByRef() {
        let before = [E(ref: "e1", role: "button", name: "Add"), E(ref: "e2", role: "checkbox", name: "Done", state: "checked=false"),
                      E(ref: "e3", role: "link", name: "Old")]
        let after = [E(ref: "e1", role: "button", name: "Add"), E(ref: "e2", role: "checkbox", name: "Done", state: "checked=true"),
                     E(ref: "e4", role: "textbox", name: "Title")]
        let diff = MCPChanges.diff(before: before, after: after)
        #expect(diff["added"] as? [String] == ["textbox \"Title\" e4"])
        #expect(diff["changed"] as? [String] == ["checkbox \"Done\" [checked=true] e2 (was [checked=false])"])
        #expect(diff["removed"] as? [String] == ["link \"Old\" e3"])
        #expect(MCPChanges.diff(before: before, after: before).isEmpty)
    }

    @Test func detectsOnlyRelativeReorderingOfSurvivors() {
        let a = E(ref: "a", role: "button", name: "A")
        let b = E(ref: "b", role: "button", name: "B")
        let c = E(ref: "c", role: "button", name: "C")
        #expect(MCPChanges.diff(before: [a, b], after: [b, a])["reordered"] as? Bool == true)
        #expect(MCPChanges.diff(before: [a, b], after: [a, c, b])["reordered"] == nil)
        #expect(MCPChanges.diff(before: [a, b, c], after: [a, c])["reordered"] == nil)
    }

    @Test func longRunsFold() {
        let options = (0..<48).map { E(ref: "o\($0)", role: "option", name: "Item \($0)", state: $0 == 3 ? "selected=true" : "") }
        let added = MCPChanges.diff(before: [], after: [E(ref: "b", role: "button", name: "Open")] + options)["added"] as? [String]
        #expect(added == ["button \"Open\" b", "48 option: Item 0 … Item 47 (o0 … o47)", "option \"Item 3\" [selected=true] o3"])
        let many = (0..<60).map { E(ref: "x\($0)", role: $0 % 2 == 0 ? "button" : "link", name: "\($0)") }
        let capped = MCPChanges.diff(before: [], after: many, limit: 40)["added"] as? [String]
        #expect(capped?.count == 41 && capped?.last?.hasPrefix("… 20 more") == true)
        let removed = MCPChanges.diff(before: many, after: [])["removed"] as? [String]
        #expect(removed?.first == "60 elements" && removed?.count == 4)
    }

    @Test func unavailableCapturesMarkDiffUnavailable() {
        let beforeFailed = MCPChanges.unavailable(.before)
        #expect(beforeFailed["diffUnavailable"] as? Bool == true)
        #expect(beforeFailed["error"] as? String == "The page's state before the action couldn't be read.")
        #expect(!beforeFailed.isEmpty)

        let afterFailed = MCPChanges.unavailable(.after)
        #expect(afterFailed["diffUnavailable"] as? Bool == true)
        #expect(afterFailed["error"] as? String == "The page's state after the action couldn't be read.")
        #expect(!afterFailed.isEmpty)
    }

    @Test func truncatedBeforeSuppressesFalseAdditions() {
        let before = [E(ref: "e1", role: "button", name: "Remove"), E(ref: "e2", role: "checkbox", name: "Keep", state: "checked=false")]
        let after = [E(ref: "e2", role: "checkbox", name: "Keep", state: "checked=true"), E(ref: "e3", role: "button", name: "Past cutoff")]
        let diff = MCPChanges.diff(before: before, after: after, beforeTruncated: true, afterTruncated: false)
        #expect(diff["added"] == nil)
        #expect(diff["changed"] as? [String] == ["checkbox \"Keep\" [checked=true] e2 (was [checked=false])"])
        #expect(diff["removed"] as? [String] == ["button \"Remove\" e1"])
        #expect(diff["diffUnavailable"] as? Bool == true)
        #expect(diff["truncated"] as? Bool == true)
        #expect((diff["note"] as? String)?.isEmpty == false)
    }

    @Test func truncatedAfterSuppressesFalseRemovals() {
        let before = [E(ref: "e1", role: "checkbox", name: "Keep", state: "checked=false"), E(ref: "e2", role: "button", name: "Pushed past cutoff")]
        let after = [E(ref: "e0", role: "button", name: "Inserted"), E(ref: "e1", role: "checkbox", name: "Keep", state: "checked=true")]
        let diff = MCPChanges.diff(before: before, after: after, beforeTruncated: false, afterTruncated: true)
        #expect(diff["added"] as? [String] == ["button \"Inserted\" e0"])
        #expect(diff["changed"] as? [String] == ["checkbox \"Keep\" [checked=true] e1 (was [checked=false])"])
        #expect(diff["removed"] == nil)
        #expect(diff["diffUnavailable"] as? Bool == true)
        #expect(diff["truncated"] as? Bool == true)
        #expect((diff["note"] as? String)?.isEmpty == false)
    }

    @Test func bothTruncatedSuppressesFalseAddsAndRemovalsWithoutClaimingNoChange() {
        let before = [E(ref: "e1", role: "button", name: "Shifted out"), E(ref: "e2", role: "button", name: "Same")]
        let after = [E(ref: "e2", role: "button", name: "Same"), E(ref: "e3", role: "button", name: "Shifted in")]
        let diff = MCPChanges.diff(before: before, after: after, beforeTruncated: true, afterTruncated: true)
        #expect(diff["added"] == nil)
        #expect(diff["removed"] == nil)
        #expect(diff["changed"] == nil)
        #expect(!diff.isEmpty)
        #expect(diff["diffUnavailable"] as? Bool == true)
        #expect(diff["truncated"] as? Bool == true)
        #expect((diff["note"] as? String)?.isEmpty == false)

        let changedAfter = [E(ref: "e2", role: "button", name: "Renamed"), E(ref: "e3", role: "button", name: "Shifted in")]
        let withChange = MCPChanges.diff(before: before, after: changedAfter, beforeTruncated: true, afterTruncated: true)
        #expect(withChange["added"] == nil)
        #expect(withChange["removed"] == nil)
        #expect(withChange["changed"] as? [String] == ["button \"Renamed\" e2 (name was \"Same\")"])
        #expect(withChange["diffUnavailable"] as? Bool == true)
        #expect(withChange["truncated"] as? Bool == true)

        let identicalTruncated = MCPChanges.diff(before: before, after: before, beforeTruncated: true, afterTruncated: true)
        #expect(!identicalTruncated.isEmpty)
        #expect(identicalTruncated["diffUnavailable"] as? Bool == true)
        #expect(identicalTruncated["truncated"] as? Bool == true)
    }

    @Test func newDocumentControlsKeepAdditionsAndMarkTruncationOnlyWhenAfterTruncated() {
        let controls = [E(ref: "n1", role: "button", name: "Submit"), E(ref: "n2", role: "link", name: "Help")]
        let complete = MCPChanges.diff(before: [], after: controls, limit: 150)
        #expect(complete["added"] as? [String] == ["button \"Submit\" n1", "link \"Help\" n2"])
        #expect(complete["diffUnavailable"] == nil)
        #expect(complete["truncated"] == nil)

        let truncated = MCPChanges.diff(before: [], after: controls, limit: 150, afterTruncated: true)
        #expect(truncated["added"] as? [String] == ["button \"Submit\" n1", "link \"Help\" n2"])
        #expect(truncated["removed"] == nil)
        #expect(truncated["diffUnavailable"] as? Bool == true)
        #expect(truncated["truncated"] as? Bool == true)
        #expect((truncated["note"] as? String)?.isEmpty == false)
    }

    @Test func redactedURLs() {
        #expect(MCPRedaction.url("https://user:pw@api.example.com/v1/items?id=42&token=abc#frag") == "https://api.example.com/v1/items?id=42&token=…")
        #expect(MCPRedaction.url("https://x.example/cb?code=1&state=2&page=3") == "https://x.example/cb?code=…&state=…&page=3")
        #expect(MCPRedaction.url("https://x.example/reset/a1b2c3d4e5f6g7h8i9j0k1/done") == "https://x.example/reset/…/done")
        #expect(MCPRedaction.url("https://x.example/p?a%20b=1") == "https://x.example/p?…=…")
        #expect(MCPRedaction.url("data:text/plain,secret") == "data:…")
        #expect(MCPRedaction.url("not a url") == "…")
    }

    @Test func redactedURLsMatchNetworkSecretKeys() {
        for key in ["csrf", "xsrf", "pwd", "pw", "mfa", "totp", "pin", "cvv", "cvc", "csc", "cvn", "ssn", "cookie", "cookies", "bearer", "oauth"] {
            #expect(MCPRedaction.url("https://x.example/p?\(key)=secret") == "https://x.example/p?\(key)=…")
        }
        // Compound, camelCase, delimited, and uppercase forms.
        for key in ["x-csrf-val", "XSRF", "userPin", "card_cvv", "my.pwd", "mfaChallenge", "myCookie", "user_pw", "bearerVal"] {
            #expect(MCPRedaction.url("https://x.example/p?\(key)=secret") == "https://x.example/p?\(key)=…")
        }
        // Preserves existing substring matching (state/pass are not standalone tokens in isSecretKey).
        #expect(MCPRedaction.url("https://x.example/p?state=2&userState=xyz&pass=abc") == "https://x.example/p?state=…&userState=…&pass=…")
        // Negative controls: substrings must not false-positive when tokenized.
        #expect(MCPRedaction.url("https://x.example/p?shipping=1&opinion=ok&upward=2&aspect=wide&page=3") == "https://x.example/p?shipping=1&opinion=ok&upward=2&aspect=wide&page=3")
        // Edge cases: empty value, value with '=', valueless flag, percent-encoded or bracketed keys (URLComponents encodes '['/']'), userinfo & fragment.
        #expect(MCPRedaction.url("https://x.example/p?csrf=") == "https://x.example/p?csrf=…")
        #expect(MCPRedaction.url("https://x.example/p?csrf=a=b==") == "https://x.example/p?csrf=…")
        #expect(MCPRedaction.url("https://x.example/p?csrf") == "https://x.example/p?csrf")
        for key in ["a%20csrf", "%63%73%72%66", "auth[totp]", "user[oauth]"] {
            #expect(MCPRedaction.url("https://x.example/p?\(key)=1") == "https://x.example/p?…=…")
        }
        #expect(MCPRedaction.url("https://u:p@x.example/p?pin=1234#sec") == "https://x.example/p?pin=…")
    }

    @Test func typedFieldValues() {
        #expect(MCPFieldValue.normalized(type: "date", value: "2026-11-09") == "2026-11-09")
        #expect(MCPFieldValue.normalized(type: "date", value: "2026-02-30") == nil)
        #expect(MCPFieldValue.normalized(type: "date", value: "09/11/2026") == nil)
        #expect(MCPFieldValue.normalized(type: "time", value: "2:30 PM") == "14:30")
        #expect(MCPFieldValue.normalized(type: "time", value: "12:05 am") == "00:05")
        #expect(MCPFieldValue.normalized(type: "time", value: "09:07:03.250") == "09:07:03.250")
        #expect(MCPFieldValue.normalized(type: "time", value: "24:00") == nil)
        #expect(MCPFieldValue.normalized(type: "datetime-local", value: "2026-11-09 2:30 PM") == "2026-11-09T14:30")
        #expect(MCPFieldValue.normalized(type: "month", value: "2026-13") == nil)
        #expect(MCPFieldValue.normalized(type: "week", value: "2026-w07") == "2026-W07")
        #expect(MCPFieldValue.normalized(type: "color", value: "#3B82F6") == "#3b82f6")
        #expect(MCPFieldValue.normalized(type: "color", value: "f0a") == "#ff00aa")
        #expect(MCPFieldValue.normalized(type: "color", value: "red") == nil)
        #expect(MCPFieldValue.normalized(type: "range", value: "42.5") == "42.5")
        #expect(MCPFieldValue.normalized(type: "range", value: "lots") == nil)
        #expect(MCPFieldValue.normalized(type: "date", value: "") == "")
    }

    @Test func rangeAcceptsOnlyFiniteHTMLDecimals() {
        for valid in ["0", "-3", "42.5", ".5", "-.5", "1e2", "1E-2", "1e+2", ".5e2", "00042", "-0", "1e-400", "1.7976931348623157e+308"] {
            #expect(MCPFieldValue.normalized(type: "range", value: valid) == valid, "expected \(valid.debugDescription) to be accepted")
        }
        #expect(MCPFieldValue.normalized(type: "range", value: " 42.5 ") == "42.5")
        #expect(MCPFieldValue.normalized(type: "range", value: "") == "")
        #expect(MCPFieldValue.normalized(type: "range", value: "   ") == "")

        for invalid in [
            "+5", "+0", "5.", "5.e2",
            "NaN", "nan", "Infinity", "-Infinity", "inf", "-inf",
            "0x1p4", "0x1.8p2", "0X1.8p2", "0x10",
            "1e400", "-1e400",
            "1_000", "1e", "1e+", "1e-", ".", "-", "+", "-.", "+.",
            "42\n", "\n42", "42\n0", "42 0", "٠١٢", "lots",
        ] {
            #expect(MCPFieldValue.normalized(type: "range", value: invalid) == nil, "expected \(invalid.debugDescription) to be rejected")
        }
    }

    @Test func siteKeys() {
        #expect(MCPSiteNotes.site("https://Mail.Google.com:443/u/0") == "mail.google.com")
        #expect(MCPSiteNotes.site("mail.google.com") == "mail.google.com")
        #expect(MCPSiteNotes.site("http://127.0.0.1:8792/x") == "127.0.0.1:8792")
        #expect(MCPSiteNotes.site("localhost:3000") == "localhost:3000")
        for bad in ["../../etc/passwd", "file:///etc/hosts", "a/b", "", "chrome://settings", "exa mple.com"] { #expect(MCPSiteNotes.site(bad) == nil) }
        #expect(MCPSiteNotes.fileName("127.0.0.1:8792") == "127.0.0.1_8792.md")
    }

    @Test func siteKeysRejectNonHostCharsAndInvalidPorts() {
        for bad in [
            // Bare userinfo, schemes, query, fragment, paths, percent-encoding.
            "alice@example.com", "user:pass@example.com", "mailto:a@b.com",
            "example.com?a=1", "example.com:3000?a=1",
            "example.com#frag", "example.com:3000#frag",
            "example.com/path", "example.com:3000/p", "example.com\\path", "//example.com",
            "example.com%2f", "example.com%2e", "a%2eb.com",
            "http:example.com", "javascript:alert(1)", "foo?https://evil.com", "foo@https://evil.com", "example.com:80/",
            // Internal whitespace, control chars, invisible format chars, non-ASCII digits.
            "example.com\n", "example.com\r", "exa\tmple.com",
            "exa\u{00AD}mple.com", "exa\u{200B}mple.com", "exa\u{00A0}mple.com",
            "exa\u{FEFF}mple.com", "exa\u{202E}mple.com", "example.com\0",
            "²example.com", "١٢٣.com",
            // Empty, malformed, or out-of-range ports.
            "example.com:", ":8080", "example.com:abc", "example.com:0",
            "example.com:65536", "example.com:99999", "example.com:80:80",
            "https://example.com:0/x", "https://example.com:65536/x", "http://127.0.0.1:99999/x",
            // IPv6 literals remain unsupported.
            "[::1]", "[::1]:8080", "::1", "https://[::1]:8080/x",
        ] {
            #expect(MCPSiteNotes.site(bad) == nil, "expected \(bad.debugDescription) to be rejected")
        }

        // Valid bare hosts, ports, and full http(s) URLs.
        #expect(MCPSiteNotes.site("example.com") == "example.com")
        #expect(MCPSiteNotes.site("  example.com  ") == "example.com")
        #expect(MCPSiteNotes.site("Mail.Google.com:443") == "mail.google.com")
        #expect(MCPSiteNotes.site("example.com:80") == "example.com:80")
        #expect(MCPSiteNotes.site("example.com:1") == "example.com:1")
        #expect(MCPSiteNotes.site("example.com:65535") == "example.com:65535")
        #expect(MCPSiteNotes.site("localhost") == "localhost")
        #expect(MCPSiteNotes.site("localhost:3000") == "localhost:3000")
        #expect(MCPSiteNotes.site("127.0.0.1:8792") == "127.0.0.1:8792")
        #expect(MCPSiteNotes.site("https://example.com/path?a=1#frag") == "example.com")
        #expect(MCPSiteNotes.site("http://example.com:443/x") == "example.com")
        #expect(MCPSiteNotes.site("https://example.com:80/x") == "example.com:80")
        #expect(MCPSiteNotes.site("https://example.com:65535/x") == "example.com:65535")
        #expect(MCPSiteNotes.site("https://xn--mnchen-3ya.de/path") == "münchen.de")
    }

    @Test func siteNotesWriteClassificationAndCrossOriginRefusal() {
        #expect(MCPSiteNotes.isWrite("set"))
        #expect(MCPSiteNotes.isWrite("append"))
        #expect(MCPSiteNotes.isWrite("delete"))
        #expect(!MCPSiteNotes.isWrite("get"))
        #expect(!MCPSiteNotes.isWrite("list"))

        #expect(MCPSiteNotes.crossOriginWriteRefusal(action: "set", requestedSite: "mail.google.com", tabURL: "https://evil.example/post") != nil)
        #expect(MCPSiteNotes.crossOriginWriteRefusal(action: "append", requestedSite: "mail.google.com", tabURL: "https://evil.example/post") != nil)
        #expect(MCPSiteNotes.crossOriginWriteRefusal(action: "delete", requestedSite: "mail.google.com", tabURL: "https://evil.example/post") != nil)
        #expect(MCPSiteNotes.crossOriginWriteRefusal(action: "get", requestedSite: "mail.google.com", tabURL: "https://evil.example/post") == nil)
        #expect(MCPSiteNotes.crossOriginWriteRefusal(action: "set", requestedSite: "mail.google.com", tabURL: "https://mail.google.com/mail/u/0/") == nil)
        #expect(MCPSiteNotes.crossOriginWriteRefusal(action: "set", requestedSite: "mail.google.com", tabURL: nil) == nil)
    }

    @Test func siteNotesWriteActivityLabel() {
        #expect(MCPAgentPresence.activity(agent: "Codex", tool: "site_notes", arguments: ["action": "set"], target: nil, site: "example.com") == "Codex is saving notes for example.com")
        #expect(MCPAgentPresence.activity(agent: "Codex", tool: "site_notes", arguments: ["action": "delete"], target: nil, site: "example.com") == "Codex is clearing notes for example.com")
        #expect(MCPAgentPresence.activity(agent: "Codex", tool: "site_notes", arguments: ["action": "set"], target: nil, site: nil) == "Codex is saving notes")
    }

    @Test func historyNewestFirstWithAllWords() {
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let entries = [HistoryEntry(url: "https://github.com/VictorKildahl/cra/issues", title: "Issues · cra", lastVisit: now.addingTimeInterval(-60), visitCount: 3),
                       HistoryEntry(url: "https://github.com/VictorKildahl/cra", title: "cra", lastVisit: now.addingTimeInterval(-10), visitCount: 9),
                       HistoryEntry(url: "https://old.example/cra", title: "Old", lastVisit: now.addingTimeInterval(-90 * 86400), visitCount: 1),
                       HistoryEntry(url: "file:///Users/x/cra.txt", title: "cra", lastVisit: now, visitCount: 1)]
        let since = now.addingTimeInterval(-7 * 86400)
        #expect(MCPHistory.search(entries, query: "CRA", since: since, limit: 10).map(\.title) == ["cra", "Issues · cra"])
        #expect(MCPHistory.search(entries, query: "cra issues", since: since, limit: 10).map(\.title) == ["Issues · cra"])
        #expect(MCPHistory.search(entries, query: nil, since: since, limit: 1).map(\.title) == ["cra"])
    }
}
