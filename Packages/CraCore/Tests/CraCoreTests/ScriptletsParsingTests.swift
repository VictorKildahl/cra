import Foundation
import Testing
@testable import CraCore

@Suite struct ScriptletsParsingTests {
    @Test func markerPriorityAndSyntaxEdgeCases() throws {
        // #@#+js( wins over ##+js( even if ##+js( appears earlier.
        let priority = try #require(Scriptlets.parse("example.com,ignored##+js(a)#@#+js(set, foo, bar)"))
        #expect(priority.exception)
        #expect(priority.hosts == ["example.com"])
        #expect(priority.call == ["set-constant", "foo", "bar"])

        // Repeated same-priority marker matches the first occurrence.
        let repeated = try #require(Scriptlets.parse("example.com##+js(set, a, ##+js(b))"))
        #expect(!repeated.exception)
        #expect(repeated.hosts == ["example.com"])
        #expect(repeated.call == ["set-constant", "a", "##+js(b)"])

        // Missing closing ')' rejects uBO and AdGuard lines without falling through to #$#.
        #expect(Scriptlets.parse("example.com##+js(set, #$#, 1") == nil)
        #expect(Scriptlets.parse("example.com#%#//scriptlet('set', '#$#', '1'") == nil)
        #expect(Scriptlets.parse("example.com#@%#//scriptlet('set', 'a', '1'") == nil)

        // AdGuard exception syntax.
        let agEx = try #require(Scriptlets.parse("example.com#@%#//scriptlet('set-constant', 'ads', 'false')"))
        #expect(agEx.exception)
        #expect(agEx.hosts == ["example.com"])
        #expect(agEx.call == ["set-constant", "ads", "false"])

        // Adblock Plus chained calls keep only the first call; empty body returns nil.
        let abp = try #require(Scriptlets.parse("example.com#$#abort-on-property-read 'adFlag'; second-call x"))
        #expect(!abp.exception)
        #expect(abp.call == ["abort-on-property-read", "adFlag"])
        #expect(Scriptlets.parse("example.com#$#   ") == nil)

        // Too-short, oversized, and plain CSS lines return nil.
        #expect(Scriptlets.parse("##") == nil)
        #expect(Scriptlets.parse(String(repeating: "a", count: 16385) + "##+js(nowebrtc)") == nil)
        #expect(Scriptlets.parse("example.com##.ad-banner") == nil)

        // Bridged NSString exercises non-contiguous UTF-8 fallback.
        let bridged = NSString(string: "example.com##+js(nowebrtc)") as String
        let fromNSString = try #require(Scriptlets.parse(bridged))
        #expect(fromNSString.hosts == ["example.com"])
        #expect(fromNSString.call == ["nowebrtc"])
    }

    @Test func canonicalAndArgumentsHandleASCIIAndUnicode() {
        #expect(Scriptlets.canonical("  set.js\t") == "set-constant")
        #expect(Scriptlets.canonical("set") == "set-constant")
        #expect(Scriptlets.canonical("custom.js") == "custom")
        #expect(Scriptlets.canonical("") == "")

        // ASCII fast path with quotes, escapes, whitespace, and empty segments.
        #expect(Scriptlets.arguments("a, , b") == ["a", "", "b"])
        #expect(Scriptlets.arguments("  'x, y' , \"p\\\"q\", `r\\`s`  ") == ["x, y", "p\"q", "r`s"])
        #expect(Scriptlets.arguments(#"  foo\,bar , \d+ , trailing\ "#) == ["foo,bar", #"\d+"#, #"trailing\"#])
        #expect(Scriptlets.arguments("") == [""])

        // Non-ASCII fallback path.
        #expect(Scriptlets.arguments(#"'café, résumé', "naïve\"s", 日本語\,テスト, "a" b"#)
                == ["café, résumé", #"naïve"s"#, "日本語,テスト", #""a" b"#])
    }

    @Test func pageRuleDomainsHandlesASCIIAndUnicode() throws {
        let parsed = try #require(PageRuleDomains.parse(" Example.COM, , ~Sub.Example.COM , site.* , bad/path "))
        #expect(parsed.only == ["example.com", "site.*"])
        #expect(parsed.unless == ["sub.example.com"])

        // Invalid domain shapes are skipped; if nothing readable remains, returns nil.
        #expect(PageRuleDomains.parse(".leading.com") == nil)
        #expect(PageRuleDomains.parse("trailing.com.") == nil)
        #expect(PageRuleDomains.parse("double..dot.com") == nil)
        #expect(PageRuleDomains.parse("   ") == nil)
        #expect(PageRuleDomains.parse("bad/only") == nil)

        // Negation-only with no unreadable entries stays valid.
        let negatedOnly = try #require(PageRuleDomains.parse("~allowed.example"))
        #expect(negatedOnly.only.isEmpty)
        #expect(negatedOnly.unless == ["allowed.example"])

        // Non-ASCII domains use the Unicode path.
        let unicode = try #require(PageRuleDomains.parse("München.de, ~Sub.München.de, bad/path"))
        #expect(unicode.only == ["münchen.de"])
        #expect(unicode.unless == ["sub.münchen.de"])
        #expect(PageRuleDomains.parse("münchen/bad") == nil)
    }

    @Test func scriptletTableDeduplicatesLargeHostSetsAndEncodesJSON() throws {
        var table = ScriptletTable()
        var lines: [String] = []
        // Add 12 distinct calls and duplicates on one host to exercise Set promotion (>= 8 entries).
        for i in 0..<12 {
            lines.append("heavy.example,~skip.heavy.example##+js(set, var\(i), \"val/\(i)\")")
        }
        lines.append("heavy.example##+js(set, var0, \"val/0\")")
        lines.append("heavy.example##+js(set, var11, \"val/11\")")
        // Add 12 distinct exceptions and duplicates on one host.
        for i in 0..<12 {
            lines.append("heavy.example#@#+js(set, ex\(i), true)")
        }
        lines.append("heavy.example#@#+js(set, ex0, true)")
        lines.append("heavy.example#@#+js(set, ex11, true)")
        // Include control characters, quotes, backslashes, and slashes in arguments.
        let special = "escape.example##+js(set, a, \"line1\n\r\t\u{0008}\u{000C}\u{0001}\\\"\\\\/\")"
        lines.append(special)

        table.add(lines: lines, trusted: false)
        #expect(table.count == 13)
        #expect(table.calls["heavy.example"]?.count == 12)
        #expect(table.exceptions["heavy.example"]?.count == 12)

        let rawJSON = table.json(paused: ["paused.example"])
        let obj = try #require(try JSONSerialization.jsonObject(with: Data(rawJSON.utf8)) as? [String: Any])
        #expect(obj["p"] as? [String] == ["paused.example"])
        let h = try #require(obj["h"] as? String)
        #expect(h.contains("\nheavy.example\t"))
        #expect(h.contains("\nescape.example\t"))
        let e = try #require(obj["e"] as? String)
        #expect(e.contains("skip.heavy.example"))
        let x = try #require(obj["x"] as? String)
        #expect(x.contains("\nheavy.example\t"))

        // Verify the special-character call decodes back to the exact original Swift strings.
        // In uBO argument unescaping, \" becomes " while \\ stays \\ for regexes.
        let r = try #require(obj["r"] as? String)
        let rLines = r.split(separator: "\n")
        #expect(rLines.count == 13)
        let decodedCalls: [[String]] = try rLines.map { row in
            let tab = try #require(row.firstIndex(of: "\t"))
            let payload = String(row[row.index(after: tab)...])
            return try #require(try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String])
        }
        #expect(decodedCalls.contains(["set-constant", "a", "line1\n\r\t\u{0008}\u{000C}\u{0001}\"\\\\/"]))
    }
}
