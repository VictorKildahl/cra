import Testing
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif
import CraCore

/// The page-side link collector shared by `page_read`: drops empty/whitespace and `javascript:` hrefs,
/// deduplicates emitted `(text, url)` pairs in first-seen order, and caps at `MCPReadLinks.limit` after filtering.
@Suite struct MCPReadLinksTests {
    #if canImport(JavaScriptCore)
    private struct Link: Equatable {
        let text: String
        let url: String
    }

    private func collect(_ anchors: [[String: Any]]) -> [Link] {
        let context = JSContext()!
        context.exceptionHandler = { _, exception in
            Issue.record("JS exception: \(exception?.toString() ?? "unknown")")
        }
        context.evaluateScript("""
        class HTMLAnchorElement {
          constructor(spec) {
            this._raw = Object.prototype.hasOwnProperty.call(spec, 'raw') ? spec.raw : null;
            this.href = spec.href !== undefined ? spec.href : 'https://example.com/page';
            this.protocol = spec.protocol !== undefined ? spec.protocol : 'https:';
            this.innerText = spec.text !== undefined ? spec.text : '';
          }
          getAttribute(name) { return name === 'href' ? this._raw : null; }
        }
        class SVGAElement {
          constructor(spec) {
            this._raw = spec.raw;
            this.href = spec.href || 'https://example.com/svg';
            this.protocol = 'https:';
            this.innerText = spec.text || '';
          }
          getAttribute(name) { return name === 'href' ? this._raw : null; }
        }
        const cut = (s, n) => {
          let end = Math.min(s.length, n);
          if (end < s.length && /[\\uD800-\\uDBFF]/.test(s[end - 1])) end--;
          return s.slice(0, end);
        };
        function run(specs) {
          let links = [];
          \(MCPReadLinks.script)
          for (const spec of specs) {
            if (links.length >= \(MCPReadLinks.limit)) break;
            const node = spec.svg ? new SVGAElement(spec) : new HTMLAnchorElement(spec);
            pushLink(node);
          }
          return links;
        }
        """)
        let result = context.objectForKeyedSubscript("run").call(withArguments: [anchors])!
        let rows = result.toArray() as? [[String: Any]] ?? []
        return rows.map { Link(text: $0["text"] as? String ?? "", url: $0["url"] as? String ?? "") }
    }

    @Test func dropsEmptyWhitespaceAndMissingHrefsEvenWhenResolvedHrefExists() {
        let links = collect([
            ["raw": "", "href": "https://example.com/page", "text": "Empty"],
            ["raw": "   \t\n", "href": "https://example.com/page", "text": "Whitespace"],
            ["raw": "\u{0001}\u{0002}", "href": "https://example.com/page", "text": "C0Only"],
            ["raw": "\u{00A0}", "href": "https://example.com/page", "text": "NBSP"],
            ["href": "https://example.com/page", "text": "MissingAttr"],
            ["raw": "/valid", "href": "https://example.com/valid", "text": "Valid"],
        ])
        #expect(links == [Link(text: "Valid", url: "https://example.com/valid")])
    }

    @Test func dropsJavascriptLinksAcrossCaseAndObfuscation() {
        let links = collect([
            ["raw": "javascript:void(0)", "href": "javascript:void(0)", "protocol": "javascript:", "text": "Void"],
            ["raw": "javascript:", "href": "javascript:", "protocol": "javascript:", "text": "Bare"],
            ["raw": "  JaVa\tScRiPt:\nalert(1)", "href": "javascript:alert(1)", "protocol": "javascript:", "text": "Mixed"],
            ["raw": "\u{0001}javascript:void(0)", "href": "javascript:void(0)", "protocol": "javascript:", "text": "C0Prefix"],
            // Even if protocol is spoofed or missing, raw/resolved javascript: checks still drop it.
            ["raw": "  JaVa\tScRiPt:alert(2)", "href": "https://example.com/x", "protocol": "https:", "text": "RawOnly"],
            ["raw": "javascript-encoded", "href": "  JavaScript:alert(3)", "protocol": "https:", "text": "UrlOnly"],
            ["raw": "/ok", "href": "https://example.com/ok", "text": "OK"],
        ])
        #expect(links == [Link(text: "OK", url: "https://example.com/ok")])
    }

    @Test func preservesRelativeFragmentMailtoTelSlashJavascriptAndIconOnlyLinks() {
        let links = collect([
            ["raw": "/about", "href": "https://example.com/about", "text": "About"],
            ["raw": "#section", "href": "https://example.com/page#section", "text": "Jump"],
            ["raw": "#", "href": "https://example.com/page#", "text": "Top"],
            ["raw": "mailto:hi@example.com", "href": "mailto:hi@example.com", "protocol": "mailto:", "text": "Email"],
            ["raw": "tel:+1234", "href": "tel:+1234", "protocol": "tel:", "text": "Call"],
            ["raw": "/javascript:guide", "href": "https://example.com/javascript:guide", "text": "Guide"],
            ["raw": "https://example.com/?q=javascript:1", "href": "https://example.com/?q=javascript:1", "text": "Query"],
            ["raw": "/icon", "href": "https://example.com/icon", "text": ""],
            ["raw": "/svg", "href": "https://example.com/svg", "text": "SVG", "svg": true],
        ])
        #expect(links == [
            Link(text: "About", url: "https://example.com/about"),
            Link(text: "Jump", url: "https://example.com/page#section"),
            Link(text: "Top", url: "https://example.com/page#"),
            Link(text: "Email", url: "mailto:hi@example.com"),
            Link(text: "Call", url: "tel:+1234"),
            Link(text: "Guide", url: "https://example.com/javascript:guide"),
            Link(text: "Query", url: "https://example.com/?q=javascript:1"),
            Link(text: "", url: "https://example.com/icon"),
        ])
    }

    @Test func deduplicatesExactPairsWithoutKeyCollisionsWhileKeepingSameUrlOrSameText() {
        let links = collect([
            ["raw": "/a", "href": "https://example.com/a", "text": "First"],
            ["raw": "/b", "href": "https://example.com/b", "text": "Other"],
            ["raw": "/a", "href": "https://example.com/a", "text": "First"],
            ["raw": "/a", "href": "https://example.com/a", "text": "Second"],
            ["raw": "/c", "href": "https://example.com/c", "text": "First"],
            // Delimiter-collision regression: must remain distinct.
            ["raw": "/col1", "href": "c", "text": "a\0b"],
            ["raw": "/col2", "href": "b\0c", "text": "a"],
            ["raw": "/col3", "href": "x:y", "text": "2:ab"],
            ["raw": "/col4", "href": "y", "text": "2:ab\0x"],
        ])
        #expect(links == [
            Link(text: "First", url: "https://example.com/a"),
            Link(text: "Other", url: "https://example.com/b"),
            Link(text: "Second", url: "https://example.com/a"),
            Link(text: "First", url: "https://example.com/c"),
            Link(text: "a\0b", url: "c"),
            Link(text: "a", url: "b\0c"),
            Link(text: "2:ab", url: "x:y"),
            Link(text: "2:ab\0x", url: "y"),
        ])
    }

    @Test func deduplicatesAfterTruncationAndPreservesSurrogatePairSafety() {
        let textPrefix = String(repeating: "t", count: 150)
        let urlPrefix = "https://example.com/" + String(repeating: "u", count: 980)
        let emojiText = String(repeating: "x", count: 149) + "🦊"
        let links = collect([
            ["raw": "/t1", "href": "https://example.com/t", "text": textPrefix + "ONE"],
            ["raw": "/t2", "href": "https://example.com/t", "text": textPrefix + "TWO"],
            ["raw": "/u1", "href": urlPrefix + "11111", "text": "LongURL"],
            ["raw": "/u2", "href": urlPrefix + "22222", "text": "LongURL"],
            ["raw": "/emoji", "href": "https://example.com/emoji", "text": emojiText],
            ["raw": "/emoji2", "href": "https://example.com/emoji", "text": String(repeating: "x", count: 149)],
        ])
        #expect(links == [
            Link(text: textPrefix, url: "https://example.com/t"),
            Link(text: "LongURL", url: urlPrefix),
            Link(text: String(repeating: "x", count: 149), url: "https://example.com/emoji"),
        ])
    }

    @Test func filtersAndDeduplicatesBeforeApplyingFiftyLinkCap() {
        var specs: [[String: Any]] = []
        for i in 0..<20 {
            specs.append(["raw": "", "href": "https://example.com/page", "text": "Empty \(i)"])
            specs.append(["raw": "javascript:void(\(i))", "href": "javascript:void(\(i))", "protocol": "javascript:", "text": "JS \(i)"])
            specs.append(["raw": "/dup", "href": "https://example.com/dup", "text": "Dup"])
        }
        for i in 0..<60 {
            specs.append(["raw": "/item-\(i)", "href": "https://example.com/item-\(i)", "text": "Item \(i)"])
        }
        let links = collect(specs)
        #expect(links.count == MCPReadLinks.limit)
        #expect(links.first == Link(text: "Dup", url: "https://example.com/dup"))
        #expect(links.last == Link(text: "Item 48", url: "https://example.com/item-48"))
    }
    #endif
}
