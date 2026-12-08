import CraCore
import Foundation
import JavaScriptCore
import Testing

/// App Settings ▸ Dark Websites on the iPhone (Discussion #751): the page script, run in a JavaScript engine.
struct MobileDarkWebsitesTests {
    /// The script's rule alone, as `decide(facts)` gives it.
    private func decide(_ facts: String) throws -> Bool {
        let context = try #require(JSContext())
        context.exceptionHandler = { _, error in Issue.record("script threw: \(error?.toString() ?? "?")") }
        context.evaluateScript("var window = this;")
        context.evaluateScript(MobileDarkWebsites.script)
        return try #require(context.evaluateScript("window.__craDarkWebsites.decide(\(facts))")).toBool()
    }

    @Test func onlyALightOnlyPageIsDrawnDarkAndOnlyWhileTheIPhoneIsDark() throws {
        let white = "'rgb(255, 255, 255)'", none = "'rgba(0, 0, 0, 0)'"
        // A white page while the iPhone is dark.
        #expect(try decide("{ prefersDark: true, schemes: 'normal', backgrounds: [\(none), \(white)] }"))
        // Hacker News' off-white.
        #expect(try decide("{ prefersDark: true, schemes: '', backgrounds: ['rgb(246, 246, 239)'] }"))
        // A page that sets no colours shows WebKit's white canvas.
        #expect(try decide("{ prefersDark: true, schemes: 'normal', backgrounds: [\(none), \(none)] }"))
        // The iPhone is light: nothing changes.
        #expect(try !decide("{ prefersDark: false, schemes: 'normal', backgrounds: [\(white)] }"))
        // A page that is dark already, by its own `prefers-color-scheme` rules or always.
        #expect(try !decide("{ prefersDark: true, schemes: 'normal', backgrounds: [\(none), 'rgb(18, 18, 18)'] }"))
        #expect(try !decide("{ prefersDark: true, schemes: 'normal', backgrounds: ['rgb(30 58 95)'] }"))
        // The middle of the screen counts before the body: a dark app shell on a white body is dark.
        #expect(try !decide("{ prefersDark: true, schemes: '', backgrounds: ['rgb(20, 20, 24)', \(white)] }"))
        // A see-through layer doesn't decide; the one under it does.
        #expect(try decide("{ prefersDark: true, schemes: '', backgrounds: ['rgba(0, 0, 0, 0.2)', \(white)] }"))
        #expect(try !decide("{ prefersDark: true, schemes: '', backgrounds: ['color(srgb 0.1 0.1 0.1)'] }"))
        // A page that offers a dark look keeps its own, even while it shows light.
        #expect(try !decide("{ prefersDark: true, schemes: 'light dark', backgrounds: [\(white)] }"))
        #expect(try !decide("{ prefersDark: true, schemes: 'dark', backgrounds: [\(none)] }"))
        // `only light` asks to stay light.
        #expect(try !decide("{ prefersDark: true, schemes: 'only light', backgrounds: [\(white)] }"))
    }

    /// A page of stand-ins: a white body under a see-through root, the iPhone dark. `posted` holds what the app was told.
    private func page() throws -> JSContext {
        let context = try #require(JSContext())
        context.exceptionHandler = { _, error in Issue.record("script threw: \(error?.toString() ?? "?")") }
        context.evaluateScript("""
        var window = this; var posted = [];
        window.webkit = { messageHandlers: { \(MobileDarkWebsites.messageName): { postMessage: v => posted.push(v) } } };
        var query = { matches: true, addEventListener: (type, f) => { query.changed = f; } };
        function matchMedia() { return query; }
        var listeners = {};
        function addEventListener(type, f) { listeners[type] = f; }
        function setTimeout(f) { f(); }
        var innerWidth = 390, innerHeight = 844;
        var root = { nodeType: 1, bg: 'rgba(0, 0, 0, 0)', scheme: 'normal', parentElement: null, contains: () => true };
        var body = { nodeType: 1, bg: 'rgb(255, 255, 255)', parentElement: root };
        var head = { children: [], appendChild(n) { this.children.push(n); } };
        var meta = null;
        var document = {
          readyState: 'complete', documentElement: root, body, head,
          getElementById: id => head.children.find(n => n.id === id) || null,
          createElement: () => ({ remove() { head.children = head.children.filter(n => n !== this); } }),
          querySelector: () => meta,
          elementFromPoint: () => body,
        };
        function getComputedStyle(n) { return { backgroundColor: n.bg, colorScheme: n.scheme }; }
        function darkened() { return !!document.getElementById('\(MobileDarkWebsites.styleID)'); }
        """)
        context.evaluateScript(MobileDarkWebsites.script)
        return context
    }

    private func run(_ context: JSContext, _ script: String) throws -> String {
        try #require(context.evaluateScript(script)).toString()
    }

    @Test func theScriptDarkensAWhitePageAndTellsTheApp() throws {
        let context = try page()
        #expect(try run(context, "darkened()") == "true")
        #expect(try run(context, "posted.join()") == "true")
        // The iPhone turns light: the page goes back.
        _ = try run(context, "query.matches = false; query.changed()")
        #expect(try run(context, "darkened()") == "false")
        #expect(try run(context, "posted.join()") == "true,false")
        _ = try run(context, "query.matches = true; query.changed()")
        #expect(try run(context, "darkened()") == "true")
    }

    @Test func aPageThatTurnsDarkOrOffersDarkIsLeftAlone() throws {
        let context = try page()
        // Its own dark colours arrive after the first check.
        _ = try run(context, "body.bg = 'rgb(17, 17, 17)'; listeners.load()")
        #expect(try run(context, "darkened()") == "false")
        // A light page whose meta tag offers dark.
        _ = try run(context, "body.bg = 'rgb(255, 255, 255)'; meta = { content: 'light dark' }; window.__craDarkWebsites.check()")
        #expect(try run(context, "darkened()") == "false")
        // The root's `color-scheme` counts before the meta tag.
        _ = try run(context, "root.scheme = 'only light'; meta = null; window.__craDarkWebsites.check()")
        #expect(try run(context, "darkened()") == "false")
    }

    @Test func switchedOffThePageGoesBackAndSwitchedOnItDarkensAgain() throws {
        let context = try page()
        _ = try run(context, MobileDarkWebsites.offScript)
        #expect(try run(context, "darkened()") == "false")
        // Off stays off through the page's later checks.
        _ = try run(context, "listeners.load()")
        #expect(try run(context, "darkened()") == "false")
        // The app runs the script again on the page showing to turn it back on.
        context.evaluateScript(MobileDarkWebsites.script)
        #expect(try run(context, "darkened()") == "true")
        #expect(try run(context, "posted.join()") == "true,false,true")
    }

    /// The bar and the status band take a darkened page's colours as the filter draws them.
    @Test func theColoursTheBarReadsAreTheDrawnOnes() {
        #expect(MobileDarkWebsites.drawn(hex: "#FFFFFF") == "#000000")
        #expect(MobileDarkWebsites.drawn(hex: "#000000") == "#FFFFFF")
        #expect(MobileDarkWebsites.drawn(hex: "#808080") == "#7F7F7F")
        // Hacker News' off-white turns near-black, its orange header stays orange-ish (red over blue).
        let hn = try? #require(MobileDarkWebsites.drawn(hex: "#F6F6EF").flatMap(HexColor.luminance))
        #expect((hn ?? 1) < 0.06)
        let orange = try? #require(MobileDarkWebsites.drawn(hex: "#FF6600").flatMap(HexColor.components))
        #expect((orange?.r ?? 0) > (orange?.b ?? 1))
        #expect(MobileDarkWebsites.drawn(hex: "white") == nil)
    }

    @Test func offUntilSwitchedOnAndKeptInSettings() throws {
        #expect(!MobileSettings().darkWebsites)
        let old = try JSONDecoder().decode(MobileSettings.self, from: Data("{}".utf8))
        #expect(!old.darkWebsites)
        var on = MobileSettings()
        on.darkWebsites = true
        let again = try JSONDecoder().decode(MobileSettings.self, from: JSONEncoder().encode(on))
        #expect(again.darkWebsites)
    }
}
