import XCTest

/// The search field's own controls.
final class SearchFieldTests: BrowserTestCase {
    // promise: #1243
    /// With a right-to-left keyboard, the empty field's "Search..." and caret sit at its right end. Its
    /// text area ran under the microphone and the incognito mask, so there they covered the mic: it
    /// now stops short of the mic's glyph while the field is empty.
    func testTheEmptyFieldsTextKeepsClearOfTheMic() {
        launch(["-AppleLanguages", "(ar)", "-AppleLocale", "ar_SA"])
        let field = app.textFields["search-field"]
        let mic = app.buttons["search-voice"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        sleep(1)
        keep("empty field, Arabic")
        let micFrame = mic.frame
        // The mic's glyph is about 16 pt wide in the middle of its 44 pt button.
        XCTAssertLessThanOrEqual(field.frame.maxX, micFrame.midX - 8,
                                 "the text area \(field.frame) runs under the mic \(micFrame)")
        XCTAssertLessThanOrEqual(field.frame.maxX, app.buttons["search-incognito"].frame.minX)
        // Typed, the clear button takes the end, and the text area reaches it again.
        field.typeText("abc")
        XCTAssertTrue(app.buttons["search-clear"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertGreaterThan(field.frame.maxX, micFrame.midX, "typed text gets the room back")
    }

    // promise: #654
    /// The incognito glyph has the same room to the field's right end off as on: off, it sat
    /// against the rim.
    func testTheIncognitoGlyphStaysPutWhenSwitchedOn() {
        launch()
        let toggle = app.buttons["search-incognito"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        sleep(1)
        let off = toggle.frame
        keep("incognito off")
        toggle.tap()
        waitForValue("On", of: toggle)
        sleep(1)
        let on = toggle.frame
        keep("incognito on")
        // The glyph is drawn at the toggle's right edge in both states.
        XCTAssertEqual(off.maxX, on.maxX, accuracy: 1, "the glyph moved: off \(off), on \(on)")
        XCTAssertGreaterThanOrEqual(app.frame.maxX - off.maxX, 16 + 13, "the field ends 16 pt from the screen; the glyph 13.5 pt before that")
    }

    /// The glyph keeps its place on every frame of a switch on or off, not only once settled: the toggle widening
    /// for its word around it took the glyph along on the way, its room to the field's end changing mid-change.
    func testTheIncognitoGlyphHoldsStillWhileItIsSwitched() {
        launch(["-CraTraceIncognitoToggle", "YES"])
        let toggle = app.buttons["search-incognito"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        waitUntilHittable(toggle)
        let trace = app.descendants(matching: .any)["incognito-toggle-trace"]
        toggle.tap()
        waitForValue("On", of: toggle)
        waitForValue("shift 0", of: trace)
        toggle.tap()
        waitForValue("Off", of: toggle)
        waitForValue("shift 0", of: trace)
    }

    /// Off, the mask is two hollow eggs with a pupil in each; on, the eggs fill in. A point inside
    /// the left egg, clear of its pupil and rim, shows the field around it off and takes the ink on.
    func testTheIncognitoMaskIsHollowUntilItIsOn() {
        launch()
        let toggle = app.buttons["search-incognito"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        sleep(1)
        // The glyph sits at the toggle's right edge; the left egg's centre is 7 pt into its
        // 28 pt width. The sample is up and to the right of the lower-left pupil, inside the rim;
        // 9.5 pt below the centre is the field's fill, past the bottom of the glyph.
        let centre = CGPoint(x: toggle.frame.maxX - 28 + 7, y: toggle.frame.midY)
        let sample = CGPoint(x: centre.x + 1.5, y: centre.y - 3.5)
        let field = CGPoint(x: centre.x, y: centre.y + 9.5)
        XCTAssertLessThan(abs(contrast(sample, field)), 12, "off, the egg is hollow and the field shows through it")
        toggle.tap()
        waitForValue("On", of: toggle)
        sleep(1)
        XCTAssertGreaterThan(abs(contrast(sample, field)), 15, "on, the egg fills in with the ink")
        toggle.tap()
        waitForValue("Off", of: toggle)
        sleep(1)
        XCTAssertLessThan(abs(contrast(sample, field)), 12, "off again, the lids lift and the field shows through")
    }

    /// The clear button's cross is cut out of its disc: at the cross's middle the field shows, as
    /// it does just left of the disc, while the disc itself takes the ink. It used to be painted in
    /// white, which no longer matched the field.
    func testTheClearButtonsCrossIsCutOut() {
        // Dark, where a cross painted white would stand out from the field.
        launch(["-CraAppearance", "dark"])
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("ovens")
        let clear = app.buttons["search-clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5))
        sleep(1)
        let middle = CGPoint(x: clear.frame.midX, y: clear.frame.midY)
        // Inside the disc, clear of the cross: 6 pt left of the middle, on its centre line.
        let disc = CGPoint(x: middle.x - 6, y: middle.y)
        // The field, between the typed text's end and the disc's left edge.
        let beside = CGPoint(x: middle.x - 15, y: middle.y)
        XCTAssertLessThan(abs(contrast(middle, beside)), 12, "the field shows through the cross")
        XCTAssertGreaterThan(abs(contrast(disc, beside)), 15, "the disc takes the ink")
        keep("clear button")
    }

    /// Typing swaps the mic and the incognito toggle for the clear button; clearing brings both
    /// back and the clear button goes.
    func testTypingSwapsTheMicAndMaskForTheClearButton() {
        launch()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let mic = app.buttons["search-voice"], mask = app.buttons["search-incognito"], clear = app.buttons["search-clear"]
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        XCTAssertTrue(mask.exists)
        field.typeText("ovens")
        XCTAssertTrue(clear.waitForExistence(timeout: 2), "the clear button comes in")
        XCTAssertTrue(mic.waitForNonExistence(timeout: 2), "the mic goes")
        XCTAssertTrue(mask.waitForNonExistence(timeout: 2), "the incognito toggle goes")
        clear.tap()
        XCTAssertTrue(mic.waitForExistence(timeout: 2), "the mic is back")
        XCTAssertTrue(mask.waitForExistence(timeout: 2), "the incognito toggle is back")
        XCTAssertTrue(clear.waitForNonExistence(timeout: 2), "the clear button goes")
    }

    /// In incognito, typing swaps only the mask for the clear button: the word stays beside it,
    /// and the typed text stops short of the word.
    func testTheIncognitoWordStaysWhileTyping() {
        launch()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        app.buttons["search-incognito"].tap()
        waitForValue("On", of: app.buttons["search-incognito"])
        field.typeText("a long query that runs on and on")
        XCTAssertTrue(app.buttons["search-clear"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["search-incognito"].waitForNonExistence(timeout: 2))
        let word = app.staticTexts["Incognito"]
        XCTAssertTrue(word.exists, "the word stays while there is text")
        XCTAssertLessThanOrEqual(field.frame.maxX, word.frame.minX, "the text stops short of the word")
        keep("incognito word with text")
    }

    // promise: #948
    /// What you type stands out from the field in either appearance: in light mode the drawer's frosted field is
    /// light, and the text was white on it (0.1.3), nearly unreadable while the suggestions below were black.
    func testTypedTextStandsOutFromTheField() {
        // The sheet at launch, then the drawer grown out of the bar over a light page and over a dark one.
        for appearance in ["light", "dark"] {
            for page in [nil, ("Light", "white"), ("Dark", "black")] as [(String, String)?] {
                let name = "\(appearance), " + (page.map { "over \($0.0)" } ?? "launch")
                if let page {
                    launch(["-CraOpenURL", Self.page(page.0, color: page.1), "-CraSearch", "NO", "-CraAppearance", appearance])
                    waitForPage(page.0)
                    let plus = app.buttons["bar-search"]
                    XCTAssertTrue(plus.waitForExistence(timeout: 5))
                    plus.tap()
                } else {
                    launch(["-CraAppearance", appearance])
                }
                let field = app.textFields["search-field"]
                XCTAssertTrue(field.waitForExistence(timeout: 10))
                XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
                field.typeText("WWWWWWWWWW")
                sleep(1)
                keep("typed text, \(name)")
                let (fill, ink) = fillAndInk(in: field.frame)
                XCTAssertGreaterThan(abs(ink - fill), 90, "\(name): the text (\(ink)) stands out from the field (\(fill))")
            }
        }
    }

    /// The new tab drawer's address field looks like the page menu's address capsule (asked for on 30 Nov 2026): the
    /// same fill over a light page and over a dark one, in either appearance. Before, it was a white lift over the
    /// drawer's frosted material, lighter than the capsule.
    func testTheDrawersFieldLooksLikeThePageMenusCapsule() {
        for appearance in ["light", "dark"] {
            for (title, colour) in [("Light", "white"), ("Dark", "black")] {
                let name = "\(appearance), over \(title)"
                launch(["-CraOpenURL", Self.page(title, color: colour), "-CraSearch", "NO", "-CraAppearance", appearance,
                        "-CraTraceNewTabDrawer", "YES"])
                waitForPage(title)
                app.buttons["bar-menu"].tap()
                let back = app.buttons["menu-back"], reload = app.buttons["menu-reload"]
                XCTAssertTrue(reload.waitForExistence(timeout: 5))
                waitForTrace("\(name): the menu is up") { (self.traceNumber("rise", in: $0) ?? 0) > 200 && $0.contains("material 1.00") }
                waitUntilHittable(reload)
                let capsule = fillColour(in: back.frame.union(reload.frame))
                app.otherElements["sheet-dim"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
                waitUntilHittable(app.buttons["bar-search"])
                app.buttons["bar-search"].tap()
                let field = app.textFields["search-field"]
                XCTAssertTrue(field.waitForExistence(timeout: 5))
                XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
                waitForTrace("\(name): the drawer is open") { $0.contains("field 1.00") && $0.contains("material 1.00") }
                keep("drawer field, \(name)")
                let drawer = fillColour(in: field.frame)
                for (a, b) in [(capsule.r, drawer.r), (capsule.g, drawer.g), (capsule.b, drawer.b)] {
                    XCTAssertEqual(a, b, accuracy: 8, "\(name): the drawer's field \(drawer) is the menu's capsule \(capsule)")
                }
            }
        }
    }

    /// The new tab drawer and the app's backdrop behind it match jefvel's screenshots over a light page and a dark one,
    /// in either appearance (30 Nov 2026): a drawer that lets the backdrop through, the address field a shade off it,
    /// and Arc Search's lavender behind the page pushed back. Before, the dark drawer was a purple-grey that let through
    /// about 14% (#545357 over the light page where the screenshot has #727272), the light one a grey that went dark
    /// over a dark page (#8e8e8e for #c6c6c6), and the backdrop off-white (#f4f2f0 for #aeaec2).
    func testTheDrawerMatchesTheScreenshots() {
        // The screenshots' colours under the field, in it, and at the top of the screen, over the dimmed white page and
        // the black one.
        let looks: [(appearance: String, title: String, colour: String, drawer: Int, field: Int, top: Int)] = [
            ("dark", "Light", "white", 0x727272, 0x828284, 0x161525), ("dark", "Dark", "black", 0x282928, 0x424242, 0x161525),
            ("light", "Light", "white", 0xeeeeee, 0xd6d8d8, 0xaeaec2), ("light", "Dark", "black", 0xc6c6c6, 0xb2b2b2, 0xaeaec2),
        ]
        for look in looks {
            let name = "\(look.appearance), over \(look.title)"
            launch(["-CraOpenURL", Self.page(look.title, color: look.colour), "-CraSearch", "NO",
                    "-CraAppearance", look.appearance, "-CraTraceNewTabDrawer", "YES"])
            waitForPage(look.title)
            app.buttons["bar-search"].tap()
            let search = app.textFields["search-field"]
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            waitForTrace("\(name): the drawer is open") { $0.contains("field 1.00") && $0.contains("material 1.00") }
            let frame = search.frame
            let regions = [CGRect(x: frame.minX, y: frame.maxY + 4, width: frame.width, height: 12), frame,
                           CGRect(x: app.frame.midX - 40, y: 4, width: 80, height: 12)]
            let wanted = [look.drawer, look.field, look.top]
            var seen: [(r: Int, g: Int, b: Int)] = []
            // Waits out the material's crossfade rather than sleeping through it.
            waitUntil("\(name): the drawer, field and backdrop \(seen) should be about "
                      + wanted.map { String(format: "#%06x", $0) }.joined(separator: ", ")) {
                seen = regions.map { self.fillColour(in: $0) }
                return zip(seen, wanted).allSatisfy { Self.near($0, $1) }
            }
            keep("drawer, \(name)")
        }
    }

    /// Turning incognito on in the drawer leaves the app's backdrop behind the page as it was, in either appearance
    /// (asked for on 30 Nov 2026); only the drawer darkens. It faded from the lavender back to the plain backdrop.
    func testTurningIncognitoOnLeavesTheBackdropAlone() {
        for (appearance, lavender) in [("light", 0xaeaec2), ("dark", 0x161525)] {
            launch(["-CraOpenURL", Self.page("Light", color: "white"), "-CraSearch", "NO", "-CraAppearance", appearance,
                    "-CraTraceNewTabDrawer", "YES"])
            waitForPage("Light")
            app.buttons["bar-search"].tap()
            let toggle = app.buttons["search-incognito"]
            XCTAssertTrue(toggle.waitForExistence(timeout: 5))
            waitForTrace("\(appearance): the drawer is open") { $0.contains("field 1.00") && $0.contains("material 1.00") }
            let top = CGRect(x: app.frame.midX - 40, y: 4, width: 80, height: 12)
            var before = (r: 0, g: 0, b: 0)
            // The lavender once the drawer has pushed the page back.
            waitUntil("\(appearance): the lavender came in: \(before)") {
                before = self.fillColour(in: top)
                return Self.near(before, lavender)
            }
            toggle.tap()
            waitForValue("On", of: toggle)
            // Long enough for a fade to show; the backdrop must hold the whole time.
            let changed = NSPredicate { _, _ in
                let now = self.fillColour(in: top)
                return abs(now.r - before.r) > 8 || abs(now.g - before.g) > 8 || abs(now.b - before.b) > 8
            }
            let waited = XCTWaiter().wait(for: [expectation(for: changed, evaluatedWith: nil)], timeout: 2)
            keep("incognito over the lavender, \(appearance)")
            XCTAssertEqual(waited, .timedOut,
                           "\(appearance): the backdrop changed with incognito: \(before) became \(self.fillColour(in: top))")
        }
    }

    /// Turning incognito on and off fades the drawer between its colour and incognito's (asked for on 30 Nov 2026).
    /// Incognito's black is opaque, so the drawer's material and haze swap only while it fully covers them: under it
    /// as it comes in, before it goes. Before, they swapped at once under a black that had only begun to fade, so the
    /// drawer jumped from about 238 to about 100. XCUITest waits out animations before it looks, so the trace reports
    /// how much black covered the swap; a screen recording shows the fade itself.
    func testTurningIncognitoOnAndOffFadesTheDrawersColour() {
        launch(["-CraOpenURL", Self.page("Light", color: "white"), "-CraSearch", "NO", "-CraAppearance", "light",
                "-CraTraceNewTabDrawer", "YES"])
        waitForPage("Light")
        app.buttons["bar-search"].tap()
        let toggle = app.buttons["search-incognito"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        waitForTrace("the drawer is open") { $0.contains("field 1.00") && $0.contains("material 1.00") }
        let field = app.textFields["search-field"].frame
        let below = CGRect(x: field.minX, y: field.maxY + 4, width: field.width, height: 12)
        for (state, dark) in [("on", true), ("off", false)] {
            toggle.tap()
            waitForTrace("incognito \(state): the drawer swaps under the whole black") {
                $0.contains("incognito \(state) under black 1.00")
            }
            waitUntil("incognito \(state): the drawer ends \(dark ? "dark" : "light")") {
                let g = self.fillColour(in: below).g
                return dark ? g < 0x40 : g > 0xe4
            }
        }
    }

    /// Whether `colour` is within 8 levels of `hex` in each channel.
    private static func near(_ colour: (r: Int, g: Int, b: Int), _ hex: Int) -> Bool {
        abs(colour.r - hex >> 16) <= 8 && abs(colour.g - (hex >> 8 & 0xff)) <= 8 && abs(colour.b - (hex & 0xff)) <= 8
    }

    /// Waits for `holds` to be true, checking it over and over.
    private func waitUntil(_ what: @autoclosure () -> String, timeout: TimeInterval = 5, file: StaticString = #filePath,
                           line: UInt = #line, _ holds: @escaping () -> Bool) {
        let met = NSPredicate { _, _ in holds() }
        let waited = XCTWaiter().wait(for: [expectation(for: met, evaluatedWith: nil)], timeout: timeout)
        XCTAssertEqual(waited, .completed, what(), file: file, line: line)
    }

    /// The closed bar follows the page, not the app's appearance, as in jefvel's screenshots in light mode (30 Nov
    /// 2026): dark over a dark page with its plus on a faint white glass, light over a light page with the plus on a
    /// faint dark one. Before, a light app gave a dark page a grey bar (#585858) with dark grey buttons.
    func testTheBarFollowsThePageInLightMode() {
        for (title, colour, dark) in [("Light", "white", false), ("Dark", "black", true)] {
            launch(["-CraOpenURL", Self.page(title, color: colour), "-CraSearch", "NO", "-CraAppearance", "light"])
            waitForPage(title)
            let plus = app.buttons["bar-search"]
            waitUntilHittable(plus)
            let pill = plus.frame
            let beside = CGRect(x: pill.minX - 60, y: pill.minY, width: 50, height: pill.height)
            var seen: (bar: Int, pill: Int) = (0, 0)
            waitUntil("over \(title): the bar \(seen.bar) and its plus \(seen.pill)") {
                seen = (self.fillColour(in: beside).g, self.fillColour(in: pill).g)
                let glass = seen.pill - seen.bar
                return dark ? seen.bar < 0x30 && (10...30).contains(glass) : seen.bar > 0xe8 && (-30 ... -10).contains(glass)
            }
            keep("bar over \(title) in light mode")
        }
    }

    /// The commonest colour in `rect`, to the nearest 4: a field's fill, past its few pixels of text and glyphs.
    private func fillColour(in rect: CGRect) -> (r: Int, g: Int, b: Int) {
        let shot = XCUIScreen.main.screenshot().image
        guard let cg = shot.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (0, 0, 0) }
        // Simulator screenshots are BGRA (`colour(_:at:)`).
        let bgra = cg.bitmapInfo.contains(.byteOrder32Little)
        var counts: [Int: Int] = [:]
        for y in stride(from: rect.minY + 4, through: rect.maxY - 4, by: 2) {
            for x in stride(from: rect.minX + 4, through: rect.maxX - 4, by: 2) {
                let i = Int(y * shot.scale) * cg.bytesPerRow + Int(x * shot.scale) * (cg.bitsPerPixel / 8)
                let r = Int(bytes[bgra ? i + 2 : i]), g = Int(bytes[i + 1]), b = Int(bytes[bgra ? i : i + 2])
                counts[(r / 4) << 16 | (g / 4) << 8 | b / 4, default: 0] += 1
            }
        }
        let key = counts.max { $0.value < $1.value }?.key ?? 0
        return ((key >> 16) * 4 + 2, (key >> 8 & 0xff) * 4 + 2, (key & 0xff) * 4 + 2)
    }

    /// The field's fill (its commonest brightness) and its text's ink (the brightness furthest from the fill) along
    /// the middle of `frame`'s left half, where the typed text is.
    private func fillAndInk(in frame: CGRect) -> (fill: Int, ink: Int) {
        let shot = XCUIScreen.main.screenshot().image
        guard let cg = shot.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (0, 0) }
        let scale = CGFloat(cg.width) / app.frame.width
        var values: [Int] = []
        for y in stride(from: frame.midY - 6, through: frame.midY + 6, by: 1) {
            for x in stride(from: frame.minX + 4, through: frame.midX, by: 1) {
                let i = Int(y * scale) * cg.bytesPerRow + Int(x * scale) * (cg.bitsPerPixel / 8)
                values.append((Int(bytes[i]) + Int(bytes[i + 1]) + Int(bytes[i + 2])) / 3)
            }
        }
        let counts = Dictionary(grouping: values) { $0 / 8 }.mapValues(\.count)
        let fill = (counts.max { $0.value < $1.value }?.key ?? 0) * 8 + 4
        let ink = values.max { abs($0 - fill) < abs($1 - fill) } ?? fill
        return (fill, ink)
    }

    /// How far apart two points of the screen are in brightness, in one screenshot.
    private func contrast(_ first: CGPoint, _ second: CGPoint) -> Int {
        func sample(_ point: CGPoint) -> Int {
            let colour = screenColour(x: (point.x - app.frame.minX) / app.frame.width,
                                      y: (point.y - app.frame.minY) / app.frame.height)
            return (colour.r + colour.g + colour.b) / 3
        }
        return sample(first) - sample(second)
    }
}
