import CoreGraphics
import Testing
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif
import CraCore

/// PeekLayout's page script, run on a stand-in page: which link a Peek grows out of, and where that link is in the top
/// page's view (#1771: a ⇧-click on a link in a frame grew the Peek from the whole area, because the script looked only in
/// the top page, where the pointer and the focus both meet the frame, never its link).
@Suite struct PeekSourceScriptTests {
    #if canImport(JavaScriptCore)
    /// One row: a page built by `build` (stand-in elements, rects in their own page's view, CSS px), the pointer (fractions
    /// of a 1000 × 800 view, y down; nil: none), and the rect the script answers (fractions too; nil: no link).
    struct Row: Sendable, CustomTestStringConvertible {
        let name: String
        let build: String
        let pointer: CGPoint?
        let expected: CGRect?
        var testDescription: String { name }
    }

    /// The stand-in page: `page(frameElement, parent)` is a window with its document, `el(w, [x, y, w, h], extra)` an
    /// element of that window's page, its box at x, y and its layout size (`offsetWidth`, `offsetHeight`) w × h unless
    /// `extra` gives another; a `frame` element shows another `page`. A frame's CSS border is its `clientLeft` and
    /// `clientTop`, its CSS padding `padLeft` and `padTop`, as a real frame gives them. `querySelectorAll` knows
    /// two selectors: a frame's ('iframe, frame') and a link's (any other). `shadow(host)` gives `host` an open shadow
    /// root, and `el(w, r, extra, root)` puts an element in it, in w's page.
    static let standIn = """
        var window = globalThis;
        var visualViewport = {width: 1000, height: 800, offsetLeft: 0, offsetTop: 0};
        var getComputedStyle = e => ({paddingLeft: (e.padLeft || 0) + 'px', paddingTop: (e.padTop || 0) + 'px'});
        function page(frameElement, parent) {
          const w = {frameElement, parent, children: []};
          w.parent = parent || w;
          w.document = {defaultView: w, activeElement: null, querySelectorAll: s => w.children.filter(c => c.matches(s)),
            elementFromPoint: (x, y) => w.children.find(c => x >= c.r[0] && y >= c.r[1] && x < c.r[0] + c.r[2] && y < c.r[1] + c.r[3]) || null};
          return w;
        }
        function el(w, r, extra, root) {
          const e = Object.assign({r, ownerDocument: w.document, parentElement: null, parentNode: root || null, isConnected: true,
            clientLeft: 0, clientTop: 0, offsetWidth: r[2], offsetHeight: r[3],
            matches: s => s.includes('iframe') ? 'contentDocument' in e : !!e.href, getBoundingClientRect: () => ({left: r[0], top: r[1], width: r[2], height: r[3]})}, extra);
          (root || w).children.push(e);
          return e;
        }
        function frame(w, r, extra) { const f = el(w, r, extra); const inner = page(f, w); f.contentDocument = inner.document; return inner; }
        function shadow(host) {
          const root = {host, children: [], activeElement: null};
          root.elementFromPoint = (x, y) => root.children.find(c => x >= c.r[0] && y >= c.r[1] && x < c.r[0] + c.r[2] && y < c.r[1] + c.r[3]) || null;
          return host.shadowRoot = root;
        }
        var top = page(null, null);
        var document = top.document;
        """

    /// A frame at 100, 50 with a border of 4 px left and 2 px top, and a padding of 7 px left and 3 px top, so its page
    /// starts at 100 + 4 + 7 = 111, 50 + 2 + 3 = 55; its link at 10, 20, 80 × 30 in that page. Each side and each part
    /// differs, so a border or padding left out, or taken from the other side, gives another place.
    static let frameLink = "var inner = frame(top, [100, 50, 400, 300], {clientLeft: 4, clientTop: 2, padLeft: 7, padTop: 3}); var a = el(inner, [10, 20, 80, 30], {href: 'https://example.com/framed'});"
    /// The same link in the top page, by hand: 111 + 10 = 121, 55 + 20 = 75, 80 × 30, of the 1000 × 800 view.
    static let frameLinkInPage = CGRect(x: 121.0 / 1000, y: 75.0 / 800, width: 80.0 / 1000, height: 30.0 / 800)

    static let rows: [Row] = [
        Row(name: "a link in the page", build: "el(top, [200, 100, 50, 20], {href: 'https://example.com/top'});",
            pointer: CGPoint(x: 0.21, y: 0.13), expected: CGRect(x: 0.2, y: 0.125, width: 0.05, height: 0.025)),
        // The pointer at 130, 80 is 19, 25 in the frame's page, on its link.
        Row(name: "a link in a frame, under the pointer", build: frameLink,
            pointer: CGPoint(x: 0.13, y: 0.1), expected: frameLinkInPage),
        Row(name: "a link in a frame, focused (Return, no pointer)",
            build: frameLink + " document.activeElement = inner.frameElement; inner.document.activeElement = a;",
            pointer: nil, expected: frameLinkInPage),
        // A frame at 100, 100 with a 1 px border in the first frame's page, which starts at 111, 55: its page starts at
        // 111 + 101 = 212, 55 + 101 = 156, and its link at 5, 5 is at 217, 161 in the top page. The pointer at 220, 165 is
        // 109, 110 in the first frame's page and 8, 9 in the second's.
        Row(name: "a link in a frame in a frame",
            build: frameLink + " var deeper = frame(inner, [100, 100, 200, 100], {clientLeft: 1, clientTop: 1}); el(deeper, [5, 5, 40, 10], {href: 'https://example.com/deeper'});",
            pointer: CGPoint(x: 0.22, y: 0.20625),
            expected: CGRect(x: 217.0 / 1000, y: 161.0 / 800, width: 40.0 / 1000, height: 10.0 / 800)),
        // A frame's page built from a web component: an element over the frame's page holds the link in its open shadow
        // root, at 10, 20 as in frameLink, and the pointer at 130, 80, 19, 25 in the frame's page, is on it.
        Row(name: "a link in an open shadow root in a frame",
            build: "var inner = frame(top, [100, 50, 400, 300], {clientLeft: 4, clientTop: 2, padLeft: 7, padTop: 3}); el(inner, [10, 20, 80, 30], {href: 'https://example.com/framed'}, shadow(el(inner, [0, 0, 400, 300])));",
            pointer: CGPoint(x: 0.13, y: 0.1), expected: frameLinkInPage),
        // The pointer at 160, 110 is 49, 55 in the frame's page, off its link at 150, 100: the frame's point, not the top
        // page's, picks the link.
        Row(name: "a frame's link where the top page's point would be",
            build: "var inner = frame(top, [100, 50, 400, 300], {clientLeft: 4, clientTop: 2, padLeft: 7, padTop: 3}); el(inner, [150, 100, 80, 30], {href: 'https://example.com/framed'});",
            pointer: CGPoint(x: 0.16, y: 0.1375), expected: nil),
        // A frame of another origin: the page can't read it (no contentDocument), so no link; origin() then grows the Peek
        // from the click (#359).
        Row(name: "a frame of another origin", build: frameLink + " inner.frameElement.contentDocument = null;",
            pointer: CGPoint(x: 0.13, y: 0.1), expected: nil),
        // A frame laid out 400 × 300 and scaled to half by a CSS transform: its box at 100, 50 is 200 × 150. Adding where
        // its box starts would move the pointer at 130, 80 to 19, 25 in its page, on its link, but the frame shows that
        // point elsewhere and the link at half its size: the frame can't be placed by adding, so no link, and origin()
        // grows the Peek from the click (#359).
        Row(name: "a scaled frame",
            build: "var inner = frame(top, [100, 50, 200, 150], {offsetWidth: 400, offsetHeight: 300, clientLeft: 4, clientTop: 2, padLeft: 7, padTop: 3}); el(inner, [10, 20, 80, 30], {href: 'https://example.com/framed'});",
            pointer: CGPoint(x: 0.13, y: 0.1), expected: nil),
    ]

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"), arguments: rows)
    func aLinkInAFrameIsFoundWhereTheFrameShowsIt(_ row: Row) throws {
        try Self.check(PeekLayout.sourceScript(pointer: row.pointer), on: row.build, answers: row.expected, row.name)
    }

    /// One close: a page built by `build`, with what `sourceScript` kept, the place the Peek grew from (`near`, fractions;
    /// nil: none), and the rect the script answers (fractions; nil: no link).
    struct AgainRow: Sendable, CustomTestStringConvertible {
        let name: String
        let build: String
        let near: CGRect?
        let expected: CGRect?
        var testDescription: String { name }
    }

    /// The page drew the frame's link again while the Peek was open: the kept element is gone, a new one has its address.
    static let drawnAgain = " window.__craPeekSource = {isConnected: false}; window.__craPeekHref = 'https://example.com/framed';"

    static let againRows: [AgainRow] = [
        AgainRow(name: "the same link, still on the page", build: frameLink + " window.__craPeekSource = a;",
                 near: nil, expected: frameLinkInPage),
        // The link drawn again where the Peek grew from: the place's middle is on the frame, and in the frame's page on
        // the link.
        AgainRow(name: "a link drawn again at the place it grew from", build: frameLink + drawnAgain,
                 near: frameLinkInPage, expected: frameLinkInPage),
        // The place the Peek grew from at 600, 480, 50 × 40, off the frame: the nearest link to that address, the frame's.
        AgainRow(name: "a link drawn again elsewhere, found by its address", build: frameLink + drawnAgain,
                 near: CGRect(x: 0.6, y: 0.6, width: 0.05, height: 0.05), expected: frameLinkInPage),
    ]

    /// As the Peek closes it asks for the same link again: a link in a frame is measured where the frame shows it, and a
    /// link the page drew again is looked for in the frame too, so the card closes back into it, not into the whole area.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"), arguments: againRows)
    func aFramesLinkIsMeasuredAgainWhereTheFrameShowsIt(_ row: AgainRow) throws {
        try Self.check(PeekLayout.sourceAgainScript(near: row.near), on: row.build, answers: row.expected, row.name)
    }

    /// Runs `script` on the stand-in page with `build` and expects its answer to be `expected` (nil: null).
    static func check(_ script: String, on build: String, answers expected: CGRect?, _ name: String) throws {
        let context = try #require(JSContext())
        context.exceptionHandler = { _, e in Issue.record("\(name): \(e?.toString() ?? "a script error")") }
        context.evaluateScript(standIn + build)
        let answer = try #require(context.evaluateScript(script))
        guard let expected else {
            #expect(answer.isNull, "\(name): \(answer.toString() ?? "")")
            return
        }
        let dict = answer.toDictionary() as? [String: Any] ?? [:]
        let rect = try #require(PeekLayout.fraction(fromScript: dict), "\(name): \(answer.toString() ?? "")")
        #expect(abs(rect.minX - expected.minX) < 1e-9 && abs(rect.minY - expected.minY) < 1e-9, "\(name): \(rect)")
        #expect(abs(rect.width - expected.width) < 1e-9 && abs(rect.height - expected.height) < 1e-9, "\(name): \(rect)")
    }
    #endif
}
