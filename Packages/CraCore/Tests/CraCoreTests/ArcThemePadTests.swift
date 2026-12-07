import CraCore
import Foundation
import Testing

/// The theme editor's pad on a space imported from Arc (#1330). Arc's editor dots are the gradient's base colours,
/// and a third is the overlay's visible colour, all on the wheel Arc saved beside them. Cra draws the space from stops
/// baked out of them, which sit close together, and Edit Theme Color… put those stops on the pad: the dots came out
/// next to each other, and a press on one turned the whole set off the wheel, the big dot included. The pad now comes
/// from Arc's file, and the space is still drawn as it was imported.
struct ArcThemePadTests {
    static func space(_ name: String) -> [String: Any] { ArcThemeImportTests.spaces[name]! }

    /// Fixture spaces as Arc writes them (Victor's profile): a yellow, green and salmon set on Arc's analogous
    /// wheel, and an Auto pair on its complimentary wheel, lavender and pink on the light half.
    static let arcPads: [(name: String, pad: ThemePad)] = [
        ("gradientVibrantLight", ThemePad(key: ["#F8D558", "#A4F454", "#FF7567"], wheel: .analogous)),
        ("gradientAppearanceBasedDark", ThemePad(key: ["#C8CAFF", "#FFE5E5"], wheel: .complimentary)),
    ]

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1330"), arguments: arcPads.indices)
    func arcsDotsAndWheel(_ i: Int) throws {
        let (name, pad) = Self.arcPads[i]
        #expect(ArcThemeImport.pad(from: Self.space(name)) == pad)
        let imported = try #require(ArcThemeImport.theme(from: Self.space(name)))
        #expect(imported.pad != pad, "the imported stops are not Arc's dots")
        #expect(imported.key == nil, "the space is drawn as imported, not as an editor theme")
    }

    /// A click on a dot only takes it, as in Arc's editor: the colours move once the pointer does. On the imported
    /// stops, and on Arc's own pairs that aren't where Cra's wheel would put them (the lavender and pink pair here),
    /// placing the dot under the click rebuilt the set from it and moved the big one.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1330"))
    func clickOnADotOnlyTakesIt() {
        let knobs: [(centre: CGPoint, radius: CGFloat)] = [(CGPoint(x: 100, y: 100), 22), (CGPoint(x: 160, y: 140), 13.5)]
        let press = CGPoint(x: 165, y: 136)
        #expect(SpaceColorWheel.knobUnder(press, knobs: knobs) == 1)
        #expect(SpaceColorWheel.knobUnder(CGPoint(x: 20, y: 20), knobs: knobs) == nil)
        #expect(!SpaceColorWheel.pressMoves(onKnob: true, from: press, to: press))
        #expect(!SpaceColorWheel.pressMoves(onKnob: true, from: press, to: CGPoint(x: 166, y: 137)), "a click's jitter")
        #expect(SpaceColorWheel.pressMoves(onKnob: true, from: press, to: CGPoint(x: 169, y: 136)), "a drag")
        #expect(SpaceColorWheel.pressMoves(onKnob: false, from: CGPoint(x: 20, y: 20), to: CGPoint(x: 20, y: 20)),
                "a press on the empty pad brings the main knob at once (#754)")
        // The pair is off Cra's wheel: rebuilt from its second dot, its first would move.
        let pair = Self.arcPads[1].pad
        let p = SpaceColorWheel.padHSB(pair.key[1])
        #expect(SpaceColorWheel.placed(pair.key, handle: 1, hue: p.hue, saturation: p.saturation, wheel: pair.wheel)[0] != pair.key[0])
    }

    /// A set on Arc's wheel (its analogous swatches, + and −) rebuilds from any of its dots: a drag that starts on a
    /// small dot turns the set round it and leaves the big one where the wheel has it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1330"))
    func setOnTheWheelRebuildsFromAnyDot() {
        let pad = Self.arcPads[0].pad
        for handle in pad.key.indices {
            let p = SpaceColorWheel.padHSB(pad.key[handle])
            let after = SpaceColorWheel.placed(pad.key, handle: handle, hue: p.hue, saturation: p.saturation, wheel: pad.wheel)
            for (a, b) in zip(after, pad.key) {
                // Arc's salmon is a little past sRGB (red 1.019 in its file): 3/255 of clipping.
                #expect(Self.distance(a, b) <= 3.5 / 255, "from dot \(handle): \(a) for \(b)")
            }
        }
    }

    static func distance(_ a: String, _ b: String) -> Double {
        let x = HexColor.components(a)!, y = HexColor.components(b)!
        return max(abs(x.r - y.r), abs(x.g - y.g), abs(x.b - y.b))
    }

    /// A one-colour Arc theme has no gradient to read: its dot is its colour, as the imported theme already gives.
    /// A gradient saved without a wheel still has its dots, on the wheel Cra picks for them.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1330"))
    func solidAndWheellessThemes() throws {
        #expect(ArcThemeImport.pad(from: Self.space("solidBlueDark")) == nil)
        #expect(try #require(ArcThemeImport.theme(from: Self.space("solidBlueDark"))).pad.key == ["#2861B3"])
        var space = Self.space("gradientVibrantLight")
        var info = space["customInfo"] as! [String: Any], wt = info["windowTheme"] as! [String: Any]
        var bg = wt["background"] as! [String: Any], single = bg["single"] as! [String: Any]
        var v = single["_0"] as! [String: Any]
        ArcThemeImportTests.gradient(&v) { $0["wheel"] = nil }
        single["_0"] = v; bg["single"] = single; wt["background"] = bg; info["windowTheme"] = wt; space["customInfo"] = info
        let key = ["#F8D558", "#A4F454", "#FF7567"]
        #expect(ArcThemeImport.pad(from: space) == ThemePad(key: key, wheel: SpaceColorPresets.wheel(of: key)))
    }

    /// The editor finds an imported space's dots in Arc's file by its colours, whatever the sliders and the texture
    /// were moved to since. A theme with its own pad, a one-colour theme or another theme gets none.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1330"))
    func editorFindsTheDotsInArcsFile() throws {
        let file = try Self.sidebarFile()
        var saved = try #require(ArcThemeImport.theme(from: Self.space("gradientVibrantLight")))
        saved.intensity = 0.8
        saved.texture = .sand
        #expect(ArcThemeImport.pad(for: saved, inSidebar: file) == Self.arcPads[0].pad)
        let auto = try #require(ArcThemeImport.theme(from: Self.space("gradientAppearanceBasedDark")))
        #expect(ArcThemeImport.pad(for: auto, inSidebar: file) == Self.arcPads[1].pad, "found in the second container")

        var other = saved
        other.colors = ["#123456", "#654321"]
        #expect(ArcThemeImport.pad(for: other, inSidebar: file) == nil)
        var edited = saved
        edited.key = ["#F8D558"]
        #expect(ArcThemeImport.pad(for: edited, inSidebar: file) == nil, "a theme with its own pad keeps it")
        let solid = try #require(ArcThemeImport.theme(from: Self.space("solidBlueDark")))
        #expect(ArcThemeImport.pad(for: solid, inSidebar: file) == nil)
        #expect(ArcThemeImport.pad(for: saved, inSidebar: Data("{}".utf8)) == nil)
    }

    /// The fixture's spaces in a StorableSidebar.json's shape: a global container, then two holding spaces as
    /// Arc's id, value pairs.
    static func sidebarFile() throws -> Data {
        let names = ArcThemeImportTests.spaces.keys.sorted()
        func pairs(_ some: [String]) -> [Any] { some.flatMap { ["id-\($0)", ArcThemeImportTests.spaces[$0]!] as [Any] } }
        let root: [String: Any] = ["sidebar": ["containers": [
            ["global": [String: Any]()],
            ["spaces": pairs(names.filter { $0 != "gradientAppearanceBasedDark" }), "items": [Any]()],
            ["spaces": pairs(["gradientAppearanceBasedDark"]), "items": [Any]()],
        ]]]
        return try JSONSerialization.data(withJSONObject: root)
    }
}
