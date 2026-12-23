import CraCore
import Foundation
import JavaScriptCore
import Testing

/// Arc's Boosts (Arc 1.172.1): per-site restyles from the editor's controls.
struct BoostTests {
    @Test func aNewBoostChangesNothing() {
        let b = Boost(host: "www.Example.com")
        #expect(b.host == "example.com" && b.name == "My Boost" && b.enabled)
        #expect(b.colorsUntouched && b.stylesheet.isEmpty)
    }

    @Test func aLibraryRowOpensTheSiteWithTheEditor() {
        let b = Boost(host: "www.YouTube.com")
        #expect(b.libraryOpen == Boost.LibraryOpen(url: "https://youtube.com/", editor: true))
        #expect(BuiltInBoosts.webStore.libraryOpen == Boost.LibraryOpen(url: "https://chromewebstore.google.com/", editor: false))
    }

    @Test func appliesToItsSiteAndSubdomains() {
        let b = Boost(host: "example.com")
        var off = Boost(host: "other.org"); off.enabled = false
        #expect(Boost.applying(to: "https://www.example.com/a", from: [b, off]).map(\.id) == [b.id])
        #expect(Boost.applying(to: "https://docs.example.com/", from: [b]).count == 1)
        #expect(Boost.applying(to: "https://notexample.com/", from: [b]).isEmpty)
        #expect(Boost.applying(to: "https://other.org/", from: [off]).isEmpty, "a disabled boost does nothing")
    }

    /// A site may have several Boosts of its own, one on at a time (Victor, 17 Dec 2026, on #1857): turning one on
    /// turns off the site's others; Cra's built-in Boosts and other sites' Boosts keep their switches. Turning one
    /// off leaves the rest as they are.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1857"))
    func aSiteHasOneBoostOnAtATime() {
        var first = Boost(host: "example.com")
        var second = Boost(host: "www.example.com", name: "My Boost 2"); second.enabled = false
        let docs = Boost(host: "docs.example.com")
        let other = Boost(host: "other.org")
        var builtIn = BuiltInBoosts.webStore; builtIn.host = "example.com"
        let all = [first, second, docs, other, builtIn]
        let on = Boost.turningOn(second.id, in: all, keeping: Set(BuiltInBoosts.all.map(\.id)))
        #expect(on.map(\.enabled) == [false, true, true, true, true],
                "the site's other Boost goes off; a subdomain's, another site's and a built-in keep theirs: \(on.map(\.enabled))")
        first.enabled = false
        #expect(Boost.turningOn(UUID(), in: [first]) == [first], "an id that isn't there changes nothing")
        #expect(Boost.newName(forHost: "example.com", in: all) == "My Boost 3", "a new Boost takes the next free number")
        #expect(Boost.newName(forHost: "fresh.org", in: all) == "My Boost", "the first on a site is My Boost")

        // New Boost pressed and closed untouched: the new one goes, the one it turned off comes back.
        var mine = Boost(host: "example.com"); mine.css = "body { color: red }"
        let fresh = Boost(host: "example.com", name: "My Boost 2")
        let made = Boost.turningOn(fresh.id, in: [mine, fresh])
        var switchedOff = fresh; switchedOff.enabled = false
        #expect(fresh.isUntouched && switchedOff.isUntouched && !mine.isUntouched, "untouched whatever its switch")
        #expect(Boost.droppingUntouched(fresh.id, restoring: [mine.id], in: made) == [mine], "untouched: gone, and mine on again")
        var styled = made; styled[1].hue = 120
        #expect(Boost.droppingUntouched(fresh.id, restoring: [mine.id], in: styled) == styled, "changed: it stays, the only one on")
    }

    /// The editor open on a Boost that is off shows its look, as Arc does, in place of the site's own Boost that is on
    /// (one at a time, #1857). Its JavaScript doesn't run, and what is on keeps its own.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func aSwitchedOffBoostShowsItsLookButRunsNoScriptWhileItIsEdited() throws {
        var off = Boost(host: "example.com"); off.enabled = false
        off.css = "body { color: red }"; off.js = "offRan()"; off.hue = 0.7; off.strength = 0.6
        var on = Boost(host: "example.com", name: "My Boost 2")
        on.css = "body { color: blue }"; on.js = "onRan()"
        var builtIn = BuiltInBoosts.webStore; builtIn.host = "example.com"
        let page = "https://www.example.com/a", all = [off, on, builtIn]
        func shown(_ url: String, _ id: UUID?) -> [UUID] { Boost.showing(on: url, from: all, previewing: id).map(\.id) }
        #expect(shown(page, nil) == [on.id, builtIn.id])
        #expect(shown(page, off.id) == [off.id, builtIn.id], "in place of the one that is on; a built-in stays")
        #expect(shown(page, on.id) == [on.id, builtIn.id], "one that is on looks the same with the editor open")
        #expect(shown("https://other.org/", off.id).isEmpty, "only on its own site")
        #expect(shown(page, UUID()) == [on.id, builtIn.id], "a Boost deleted from the editor shows nothing")

        let edited = try #require(Boost.onPage(at: page, from: [off, on], previewing: off.id, engineTints: true))
        #expect(edited.css.contains("color: red") && !edited.css.contains("color: blue"))
        #expect(edited.js == "onRan()", "the script of the one that is on, not the previewed one's")
        #expect(edited.tint != nil && edited.tint == off.tint?.engineString)
        let after = try #require(Boost.onPage(at: page, from: [off, on], previewing: nil, engineTints: true))
        #expect(after.css.contains("color: blue") && !after.css.contains("color: red") && after.tint == nil && after.js == "onRan()")

        let alone = try #require(Boost.onPage(at: page, from: [off], previewing: off.id, engineTints: true))
        #expect(alone.css.contains("color: red") && alone.js.isEmpty)
        #expect(Boost.onPage(at: page, from: [off], previewing: nil, engineTints: true) == nil, "off and not open: nothing")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/478"))
    func theSiteControlCenterListsTheSitesBoostsOnOrOff() {
        let b = Boost(host: "example.com")
        var off = Boost(host: "docs.example.com"); off.enabled = false
        let other = Boost(host: "other.org")
        #expect(Boost.onSite(of: "https://docs.example.com/a", from: [b, off, other]).map(\.id) == [b.id, off.id])
        #expect(Boost.onSite(of: "cra://settings", from: [b]).isEmpty)
    }

    /// A Boost's colours leave the page's images alone, as in Arc (#602; Arc 1.174, 20 Nov 2026: Wikipedia's
    /// photos kept their pixels under a strong tint), in Arc's own colours: a colorize by lightness between the
    /// two handles' hues (21 Nov 2026). On Cra's Chromium engine the engine draws every colour but images
    /// through it; the stylesheet then leaves the tint out and keeps the other controls.
    /// On a page Cra shows with WebKit (DRM sites, #1016) nothing draws the colorize around images: WebKit on macOS 26
    /// has no colour filter that spares pictures (its -apple-color-filter doesn't parse, even with ColorFilterEnabled
    /// on), and the CSS tint can't be undone on them. So the tint stays the stylesheet's filter there, images
    /// included, and the boost still recolours the page; only Cra's Chromium engine leaves images alone (#602).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1016"))
    func onlyTheChromiumEngineDrawsTheTintAroundImages() {
        #expect(Boost.engineDrawsTint(webKitPage: false))
        #expect(!Boost.engineDrawsTint(webKitPage: true), "a WebKit tab keeps the stylesheet's tint")
        var b = Boost(host: "netflix.com")
        b.hue = 0.3
        b.strength = 0.5
        #expect(b.stylesheet(engineTints: Boost.engineDrawsTint(webKitPage: true)).contains("sepia("),
                "the WebKit tab's page still takes the tint")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/602"))
    func theTintIsArcsColorizeTheEngineDrawsAroundImages() throws {
        var b = Boost(host: "example.com")
        #expect(b.tint == nil, "no tint, nothing for the engine")
        b.hue = 0.7
        b.strength = 0.6
        b.contrast = 60
        let tint = try #require(b.tint)
        #expect(tint.engineString.split(separator: ",").count == 6)
        #expect(b.stylesheet.contains("sepia(") && b.stylesheet.contains("contrast("))
        let engine = b.stylesheet(engineTints: true)
        #expect(!engine.contains("sepia(") && !engine.contains("hue-rotate(") && !engine.contains("contrast("),
                "the engine draws the tint, and the sliders with it (#1857)")

        // Arc 1.174's own pixels (offline Arc, 21 Nov 2026), the handle at three places: the swatch's sRGB colour in,
        // Arc's out, within 4/255.
        let arc: [(hue: Double, strength: Double, in: [Double], out: [Double])] = [
            (0.5, 20.0 / 56, [0, 0, 0], [13, 14, 18]), (0.5, 20.0 / 56, [255, 255, 255], [246, 248, 248]),
            (0.5, 20.0 / 56, [255, 0, 0], [51, 154, 211]), (0.5, 20.0 / 56, [128, 128, 0], [26, 70, 122]),
            (0, 39.0 / 56, [128, 128, 128], [175, 127, 97]), (0, 39.0 / 56, [153, 255, 255], [245, 164, 150]),
            (0, 39.0 / 56, [0, 0, 0], [45, 40, 23]), (0.8342, 1, [255, 255, 255], [242, 216, 242]),
            (0.8342, 1, [0, 0, 0], [76, 26, 38]), (0.8342, 1, [128, 128, 128], [198, 83, 155]),
            (0.8342, 1, [255, 0, 0], [255, 24, 167]), (0.8342, 1, [128, 128, 0], [192, 0, 83]),
        ]
        for c in arc {
            var boost = Boost(host: "example.com")
            boost.hue = c.hue
            boost.strength = c.strength
            let t = try #require(boost.tint)
            let o = t.apply(c.in[0] / 255, c.in[1] / 255, c.in[2] / 255)
            for (got, want) in zip([o.r, o.g, o.b], c.out) {
                #expect(abs(got * 255 - want) <= 4, "\(c.hue) \(c.strength) \(c.in): \(got * 255) for Arc's \(want)")
            }
        }
        // Every saturated colour of one lightness comes out the same, as in Arc.
        let red = tint.apply(1, 0, 0), blue = tint.apply(0, 0, 1)
        #expect(abs(red.r - blue.r) < 1e-9 && abs(red.g - blue.g) < 1e-9 && abs(red.b - blue.b) < 1e-9)
    }

    /// The small wheel handle is the dark half of the tint (#478): moving it changes what happens to
    /// dark pixels but not light ones, and a boost saved before it was movable keeps Arc's eighth turn.
    @Test(.bug("https://github.com/crabrowser/cra/issues/478"))
    func theDarkHueIsTheSmallHandle() throws {
        var b = Boost(host: "example.com")
        b.hue = 0.2; b.strength = 0.6
        let original = try #require(b.tint)
        #expect(abs(original.darkHue - BoostWheel.accentOffset) < 1e-9)
        b.darkHue = 0.4
        let tint = try #require(b.tint)
        #expect(abs(tint.darkHue - 0.4) < 1e-9)
        let white = tint.apply(1, 1, 1), black = tint.apply(0, 0, 0)
        let oldWhite = original.apply(1, 1, 1), oldBlack = original.apply(0, 0, 0)
        #expect(max(abs(white.r - oldWhite.r), abs(white.g - oldWhite.g), abs(white.b - oldWhite.b)) < 1e-9,
                "light pixels keep the big handle's hue")
        #expect(max(abs(black.r - oldBlack.r), abs(black.g - oldBlack.g), abs(black.b - oldBlack.b)) > 0.01,
                "dark pixels follow the small handle")

        let old = """
        {"id":"6E4C0D40-CDBA-4F0D-9E4B-5A2D8E4B0001","host":"example.com","name":"My Boost","enabled":true,
         "hue":0.3,"strength":0.5,"invert":false,"contrast":50,"brightness":50,"saturation":50,"font":null,
         "textScale":1,"textCase":"none","zapped":[],"css":"","js":""}
        """
        let decoded = try JSONDecoder().decode(Boost.self, from: Data(old.utf8))
        #expect(decoded.darkHue == BoostWheel.accentOffset)
        let saved = try JSONEncoder().encode(b)
        #expect(String(data: saved, encoding: .utf8)?.contains("\"darkHue\":0.4") == true)
    }

    @Test func eachControlWritesItsRule() {
        var b = Boost(host: "example.com")
        b.invert = true
        b.contrast = 75
        b.font = 2
        b.textCase = .upper
        b.zapped = [".ad", "#banner"]
        b.css = "h1 { color: red }"
        let css = b.stylesheet
        #expect(css.contains("invert(1) hue-rotate(180deg)") && css.contains("contrast(1.14)"))
        #expect(css.contains("img, video") , "pictures are flipped back under an inverted page")
        #expect(css.contains("\"ui-serif\"") && css.contains("uppercase"))
        #expect(css.contains(".ad, #banner { display: none !important; }") && css.hasSuffix("h1 { color: red }"))
    }

    @Test func aTintNeedsStrength() {
        var b = Boost(host: "example.com")
        b.hue = 0.5
        #expect(b.stylesheet.isEmpty, "a hue alone, with the handle in the middle, tints nothing")
        b.strength = 0.6
        #expect(b.stylesheet.contains("sepia(0.6)"))
    }

    @Test func twentyFontsFiveToARow() {
        let grid = Boost.editorFontIndices.map { Boost.fonts[$0] }
        #expect(grid.count == 20 && Set(grid).count == 20)
        #expect(grid.first == "-apple-system" && grid.last == "Wingdings")
        #expect(Set(Boost.fonts).count == Boost.fonts.count)
        #expect(Boost.fonts[2] == "ui-serif" && Boost.fonts[19] == "Marker Felt")
    }
}

/// Arc's Boost editor motion, from 60 fps recordings of Arc 1.172.1.
struct BoostEditorMotionTests {
    @Test func opensByGrowingFromItsRightEdge() {
        #expect(BoostEditorMotion.openScale == 0.85 && BoostEditorMotion.openDuration == 0.28)
        #expect(BoostEditorMotion.openAnchor.x == 1 && BoostEditorMotion.openAnchor.y == 0.5)
    }

    @Test func codeWidensSlowlyAndBackNarrowsQuickly() {
        #expect(BoostEditorMotion.resizeDuration(fromWidth: 183, to: 480) == 0.35)
        #expect(BoostEditorMotion.resizeDuration(fromWidth: 480, to: 183) == 0.13)
        #expect(BoostEditorMotion.resizeDuration(fromWidth: 183, to: 183) == 0)
    }
}

/// A boost's JavaScript runs only on its own site (`Boost.script(_:forPageAt:)`, GitHub #1740), checked by running it.
struct BoostScriptSiteTests {
    /// Runs `script` as a page at `hostname` would, and says whether the boost's own line ran.
    private func runs(_ script: String, onPageAt hostname: String) -> Bool {
        let context = JSContext()!
        context.evaluateScript("var location = { hostname: \(String(data: try! JSONEncoder().encode(hostname), encoding: .utf8)!) }; var ran = false;")
        context.evaluateScript(script)
        return context.objectForKeyedSubscript("ran").toBool()
    }

    /// A redirect from the boosted site to another one commits while Cra still holds the boosted site's address: the
    /// script Cra hands the new page doesn't run there.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1740")) func theScriptStaysOffAnotherSite() {
        let script = Boost.script("ran = true", forPageAt: "https://x.com/i/redirect?to=nitter")
        #expect(!runs(script, onPageAt: "nitter.net"))
        #expect(!runs(script, onPageAt: "notx.com"))
    }

    /// On its own site it runs, with or without "www.", in any case.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1740")) func theScriptRunsOnItsSite() {
        let script = Boost.script("ran = true", forPageAt: "https://www.x.com/home")
        #expect(runs(script, onPageAt: "x.com"))
        #expect(runs(script, onPageAt: "www.x.com"))
        #expect(runs(script, onPageAt: "X.com"))
        #expect(runs(Boost.script("ran = true", forPageAt: "http://127.0.0.1:8080/page.html"), onPageAt: "127.0.0.1"))
    }

    /// The boost's own top-level declarations stay top-level: a later run of another script still sees them.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1740")) func theScriptKeepsItsTopLevel() {
        let context = JSContext()!
        context.evaluateScript("var location = { hostname: \"x.com\" };")
        context.evaluateScript(Boost.script("var kept = 1; function helper() { return 2 }", forPageAt: "https://x.com/"))
        #expect(context.evaluateScript("kept + helper()").toInt32() == 3)
    }

    /// Capture Full Page on a page in Safari's engine: where WebKit's PDF leaves the stylesheet's filter out, Cra lays
    /// the same filter over the picture as one matrix. The boost-tint page's grey 128 takes what the screen shows.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1857")) func theFilterAsOneMatrixMatchesTheStylesheet() {
        var tint = Boost(host: "example.com")
        tint.hue = 0.7
        tint.strength = 0.6
        #expect(tint.filterSteps(engineTints: false).count == 3)
        #expect(tint.stylesheet(engineTints: false).contains("html { filter: sepia(0.6) hue-rotate(214deg) saturate(2.2) !important; }"))
        let m = tint.filterMatrix(engineTints: false)!
        let grey = 128.0 / 255
        let shown = m.map { row in Int((max(0, min(1, row[0] * grey + row[1] * grey + row[2] * grey + row[3])) * 255).rounded()) }
        #expect(shown == [152, 137, 196])
        // The engine draws the tint on Chromium: no filter to lay over anything.
        #expect(tint.filterMatrix(engineTints: true) == nil)
        #expect(Boost(host: "example.com").filterMatrix(engineTints: false) == nil, "no filter, nothing to lay over")
        // Invert, then contrast: white goes black, then contrast pulls it toward the middle.
        var dark = Boost(host: "example.com")
        dark.invert = true
        dark.contrast = 25
        #expect(dark.stylesheet(engineTints: false).contains("html { filter: invert(1) hue-rotate(180deg) contrast(0.865) !important; }"))
        let d = dark.filterMatrix(engineTints: false)!
        let white = d.map { row in row[0] + row[1] + row[2] + row[3] }
        #expect(white.allSatisfy { abs($0 - 0.0675) < 0.001 })
    }

    /// Arc's three sliders at their ends and together, over its colour wheel's tint: Arc 1.178.2's own pixels (22 Dec
    /// 2026, a page of known colours, the handle at rest). They are part of the tint's lightness and saturation, so the
    /// far left never takes the page to black or to one grey.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1857")) func theSlidersUnderATintAreArcs() throws {
        let arc: [(contrast: Double, brightness: Double, saturation: Double, in: [Double], out: [Double])] = [
            (0, 50, 50, [0, 0, 0], [96, 84, 46]),
            (0, 50, 50, [128, 128, 128], [184, 136, 108]),
            (0, 50, 50, [255, 255, 255], [231, 206, 206]),
            (0, 50, 50, [255, 0, 0], [238, 122, 52]),
            (100, 50, 50, [0, 0, 0], [0, 0, 0]),
            (100, 50, 50, [128, 128, 128], [172, 117, 84]),
            (100, 50, 50, [255, 255, 255], [254, 254, 254]),
            (100, 50, 50, [255, 0, 0], [235, 101, 19]),
            (50, 0, 50, [0, 0, 0], [0, 0, 0]),
            (50, 0, 50, [128, 128, 128], [116, 78, 55]),
            (50, 0, 50, [255, 255, 255], [210, 161, 161]),
            (50, 0, 50, [255, 0, 0], [157, 68, 13]),
            (50, 100, 50, [0, 0, 0], [118, 101, 57]),
            (50, 100, 50, [128, 128, 128], [212, 182, 165]),
            (50, 100, 50, [255, 255, 255], [255, 255, 255]),
            (50, 100, 50, [255, 0, 0], [245, 173, 129]),
            (50, 50, 0, [0, 0, 0], [61, 48, 11]),
            (50, 50, 0, [128, 128, 128], [220, 116, 54]),
            (50, 50, 0, [255, 255, 255], [249, 223, 224]),
            (50, 50, 0, [255, 0, 0], [220, 116, 52]),
            (50, 50, 100, [0, 0, 0], [36, 36, 36]),
            (50, 50, 100, [128, 128, 128], [137, 137, 137]),
            (50, 50, 100, [255, 255, 255], [236, 236, 236]),
            (50, 50, 100, [255, 0, 0], [255, 107, 18]),
            (0, 0, 50, [0, 0, 0], [28, 24, 14]),
            (0, 0, 50, [128, 128, 128], [128, 86, 61]),
            (0, 0, 50, [255, 255, 255], [198, 137, 138]),
            (0, 0, 50, [255, 0, 0], [174, 74, 13]),
            (100, 100, 50, [0, 0, 0], [68, 60, 34]),
            (100, 100, 50, [128, 128, 128], [205, 173, 152]),
            (100, 100, 50, [255, 255, 255], [255, 255, 255]),
            (100, 100, 50, [255, 0, 0], [244, 161, 113]),
            (50, 30, 0, [0, 0, 0], [26, 21, 5]),
            (50, 30, 0, [128, 128, 128], [198, 95, 35]),
            (50, 30, 0, [255, 255, 255], [244, 189, 189]),
            (50, 30, 0, [255, 0, 0], [197, 95, 35])
        ]
        for c in arc {
            var b = Boost(host: "example.com")
            b.hue = 0; b.strength = 0.743
            b.contrast = c.contrast; b.brightness = c.brightness; b.saturation = c.saturation
            let o = try #require(b.tint).apply(c.in[0] / 255, c.in[1] / 255, c.in[2] / 255)
            for (got, want) in zip([o.r, o.g, o.b], c.out) {
                #expect(abs(got * 255 - want) <= 3, "\(c.contrast) \(c.brightness) \(c.saturation) \(c.in): \(got * 255) for Arc's \(want)")
            }
            #expect(!b.stylesheet(engineTints: true).contains("filter:"), "the engine draws them, so pictures keep their colours")
        }
        // Under Invert lightness the page turns over after the tint: brighter still means a lighter page.
        var dark = Boost(host: "example.com")
        dark.strength = 0.743; dark.invert = true
        let before = 1 - (try #require(dark.tint).apply(1, 1, 1).r)
        dark.brightness = 100
        #expect(1 - (try #require(dark.tint).apply(1, 1, 1).r) > before)
    }

    /// Without a tint the sliders keep the site's own hues and reach as far as Arc's do: all three to the left is a
    /// dimmer, flatter page that can still be read, not a black one.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1857")) func theSlidersNeverTakeThePageAway() throws {
        func shown(_ b: Boost, _ v: Double) -> Double { b.filterMatrix(engineTints: true).map { m in m[0][0] * v + m[0][1] * v + m[0][2] * v + m[0][3] } ?? v }
        for engine in [true, false] { #expect(Boost(host: "example.com").filterSteps(engineTints: engine).isEmpty) }
        var b = Boost(host: "example.com")
        b.contrast = 0; b.brightness = 0; b.saturation = 0
        #expect(shown(b, 1) - shown(b, 0) > 0.5, "black text on white can still be read")
        #expect(shown(b, 1) > 0.65)
        b.contrast = 50; b.saturation = 50
        #expect(abs(shown(b, 1) - 0.8) < 0.001, "Arc takes a fifth of the lightness at the left end")
        b.brightness = 100
        #expect(b.filterSteps(engineTints: true) == [.brightness(1.2)])
        b.brightness = 50; b.contrast = 100
        #expect(shown(b, 1) > 1 && shown(b, 0) < 0 && shown(b, 1) - shown(b, 0) < 1.3)
    }
}
