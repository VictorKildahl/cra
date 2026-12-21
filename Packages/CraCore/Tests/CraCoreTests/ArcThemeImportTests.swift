import CraCore
import Foundation
import Testing

/// Fixtures/arc-window-themes.json holds `customInfo.windowTheme` as Arc writes it (background and
/// primaryColorPalette only). The solid ones are the 22 test spaces Arc was measured with for #30;
/// the gradients come from a real Arc profile.
struct ArcThemeImportTests {
    static let spaces: [String: [String: Any]] = {
        let url = Bundle.module.url(forResource: "arc-window-themes", withExtension: "json", subdirectory: "Fixtures")!
        let data = try! Data(contentsOf: url)
        return try! JSONSerialization.jsonObject(with: data) as! [String: [String: Any]]
    }()

    static func theme(_ name: String) -> SpaceTheme? {
        ArcThemeImport.theme(from: spaces[name]!)
    }

    /// A one-colour Arc theme (blendedSingleColor) stays that colour, flat, whatever its vibrancy
    /// and text appearance (0.1.22 imported it as a gradient of another colour, #30).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/30"), arguments: [
        ("solidRedDark", "#E63333", 1.0, "dark"),
        ("solidWhiteDark", "#FFFFFF", 1.0, "dark"),
        ("solidWhiteLight", "#FFFFFF", 1.0, "light"),
        ("solidBlueDark", "#2861B3", 1.0, "dark"),
        ("solidBlueHalfIntensity", "#2861B3", 0.5, "dark"),
        ("solidBlueZeroIntensity", "#2861B3", 0.0, "dark"),
        ("solidBlueVibrantLight", "#2861B3", 1.0, "light"),
    ])
    func solidThemeKeepsItsColour(name: String, hex: String, intensity: Double, appearance: String) throws {
        let theme = try #require(Self.theme(name))
        #expect(theme.solid)
        #expect(theme.colors == [hex, hex])
        #expect(theme.accent == hex)
        #expect(theme.intensity == intensity)
        #expect(theme.appearance == appearance)
        #expect(!theme.vibrant, "Arc draws a solid colour the same with or without vibrancy")
    }

    /// Fitted to Arc's rendering in 0.1.23; a change here changes how imported spaces look. This space has three
    /// colours: until #1581 its salmon overlay was baked into the second stop (#FBC67D); now the base keeps its own
    /// two stops and the overlay comes over as the third colour, drawn over them from the top down as Arc does.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1581"))
    func vibrantLightGradient() throws {
        let theme = try #require(Self.theme("gradientVibrantLight"))
        #expect(theme == SpaceTheme(colors: ["#F1E58A", "#E5E579", "#FF9185"], intensity: 0.25217215013901756, noise: 0.35,
                                    appearance: "light", vibrant: true, accent: "#F8D558"))
    }

    /// Arc's Auto theme keeps both halves and follows macOS (#155; until 0.1.28 only the dark half came over).
    @Test func appearanceBasedGradientKeepsBothHalves() throws {
        let theme = try #require(Self.theme("gradientAppearanceBasedDark"))
        #expect(theme.appearance == "auto" && theme.followsSystem)
        #expect(theme.resolved(systemDark: true) == SpaceTheme(colors: ["#2C273B", "#32263A"], intensity: 1, noise: 0,
                                                               appearance: "dark", accent: "#010220"))
        #expect(theme.resolved(systemDark: false) == SpaceTheme(colors: ["#CDCDFC", "#FFE5E5"], intensity: 0.5, noise: 0,
                                                                appearance: "light", accent: "#C8CAFF"))
    }

    /// Arc's `single` theme never follows macOS: one without `contentOverBackgroundAppearance` takes
    /// the side its colours suit instead of Auto, so it is never swapped for a derived half (#171).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/171"), arguments: [("solidRedDark", "dark"), ("solidWhiteLight", "light"), ("gradientVibrantLight", "light")])
    func singleWithoutAppearanceKeepsItsSide(name: String, appearance: String) throws {
        let theme = try #require(ArcThemeImport.theme(from: Self.withoutAppearanceKey(Self.spaces[name]!)))
        #expect(theme.appearance == appearance && !theme.followsSystem)
        #expect(theme.resolved(systemDark: true) == theme && theme.resolved(systemDark: false) == theme)
    }

    static func withoutAppearanceKey(_ space: [String: Any]) -> [String: Any] {
        var space = space
        var info = space["customInfo"] as! [String: Any], wt = info["windowTheme"] as! [String: Any]
        var bg = wt["background"] as! [String: Any], single = bg["single"] as! [String: Any]
        var v = single["_0"] as! [String: Any]
        v["contentOverBackgroundAppearance"] = nil
        single["_0"] = v; bg["single"] = single; wt["background"] = bg; info["windowTheme"] = wt; space["customInfo"] = info
        return space
    }

    /// An appearance-based theme with one half shows that half whatever macOS shows.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/171"))
    func appearanceBasedWithOneHalfKeepsIt() throws {
        var space = Self.spaces["gradientAppearanceBasedDark"]!
        var info = space["customInfo"] as! [String: Any], wt = info["windowTheme"] as! [String: Any]
        var bg = wt["background"] as! [String: Any], ab = bg["appearanceBased"] as! [String: Any]
        ab["light"] = nil
        bg["appearanceBased"] = ab; wt["background"] = bg; info["windowTheme"] = wt; space["customInfo"] = info
        let theme = try #require(ArcThemeImport.theme(from: space))
        #expect(theme == SpaceTheme(colors: ["#2C273B", "#32263A"], intensity: 1, noise: 0, appearance: "dark", accent: "#010220"))
    }

    /// A style Cra can't read falls back to the mid tone of Arc's derived palette, which keeps the hue.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/30"))
    func unknownStyleFallsBackToThePalettesMidTone() throws {
        let theme = try #require(Self.theme("unknownStyleWithPalette"))
        #expect(theme.solid && theme.colors == ["#8389FF", "#8389FF"])
    }

    @Test func spaceWithoutAThemeImportsNone() {
        #expect(Self.theme("noWindowTheme") == nil)
    }

    /// A fixture space with its background variant (single, or an appearance-based theme's dark
    /// half) changed: the same file, one field different. Returns the half that changed.
    static func theme(_ name: String, changing change: (inout [String: Any]) -> Void) -> SpaceTheme? {
        var space = spaces[name]!
        var systemDark = false
        var info = space["customInfo"] as! [String: Any]
        var wt = info["windowTheme"] as! [String: Any]
        var bg = wt["background"] as! [String: Any]
        if var single = bg["single"] as? [String: Any] {
            var v = single["_0"] as! [String: Any]
            change(&v)
            single["_0"] = v
            bg["single"] = single
        } else {
            var ab = bg["appearanceBased"] as! [String: Any]
            let key = ab["dark"] != nil ? "dark" : "light"
            systemDark = key == "dark"
            var v = ab[key] as! [String: Any]
            change(&v)
            ab[key] = v
            bg["appearanceBased"] = ab
        }
        wt["background"] = bg
        info["windowTheme"] = wt
        space["customInfo"] = info
        return ArcThemeImport.theme(from: space)?.resolved(systemDark: systemDark)
    }

    static func gradient(_ v: inout [String: Any], _ change: (inout [String: Any]) -> Void) {
        var style = v["style"] as! [String: Any], color = style["color"] as! [String: Any], c0 = color["_0"] as! [String: Any]
        var bg = c0["blendedGradient"] as! [String: Any], g = bg["_0"] as! [String: Any]
        change(&g)
        bg["_0"] = g; c0["blendedGradient"] = bg; color["_0"] = c0; style["color"] = color; v["style"] = style
    }

    /// Arc lets a gradient have one base colour; both stops then come from it.
    @Test(arguments: ["gradientVibrantLight", "gradientAppearanceBasedDark"])
    func oneBaseColourGradient(name: String) throws {
        let full = try #require(Self.theme(name) { _ in })
        let theme = try #require(Self.theme(name) { v in
            Self.gradient(&v) { g in g["baseColors"] = [(g["baseColors"] as! [[String: Any]])[0]] }
        })
        #expect(SpaceGradient.layers(theme.colors).base.count == 2 && theme.accent == full.accent, "the first base colour stays the accent")
    }

    /// Only a vibrant light theme gets the over-the-desktop fit; the same gradient opaque keeps its stops.
    @Test func opaqueLightGradientSkipsTheVibrantFit() throws {
        let vibrant = try #require(Self.theme("gradientVibrantLight"))
        let opaque = try #require(Self.theme("gradientVibrantLight") { $0["isVibrant"] = false })
        #expect(!opaque.vibrant && opaque.colors != vibrant.colors && opaque.intensity == vibrant.intensity)
    }

    /// Only an opaque dark theme is darkened over Arc's #2B2632; a vibrant dark one keeps its stops.
    @Test func vibrantDarkGradientIsNotDarkened() throws {
        let opaque = try #require(Self.theme("gradientAppearanceBasedDark") { _ in })
        let vibrant = try #require(Self.theme("gradientAppearanceBasedDark") { $0["isVibrant"] = true })
        #expect(vibrant.vibrant && vibrant.colors != opaque.colors && vibrant.intensity != 1)
    }

    /// Out-of-gamut Display P3 channels (`< -0.002` or `> 1.002`) populate `extendedColors` and stay
    /// outside `[0, 1]` through signed Oklab mixing in `SpaceGradient`.
    @Test func extendedSRGBChannelsSurviveImportAndOklabMixing() throws {
        let wideGrad = try #require(Self.theme("gradientAppearanceBasedDark") { v in
            v["isVibrant"] = true
            Self.gradient(&v) { g in
                g["baseColors"] = [
                    ["red": 1.08, "green": -0.06, "blue": 0.12, "alpha": 1.0],
                    ["red": 0.92, "green": -0.08, "blue": 0.35, "alpha": 1.0],
                ]
            }
        })
        let ext = try #require(wideGrad.extendedColors)
        #expect(ext.count == 2)
        #expect(ext[0] == [1.08, -0.06, 0.12])
        #expect(ext[1] == [0.92, -0.08, 0.35])

        let wideSolid = try #require(Self.theme("solidBlueDark") { v in
            var style = v["style"] as! [String: Any], color = style["color"] as! [String: Any], c0 = color["_0"] as! [String: Any]
            var single = c0["blendedSingleColor"] as! [String: Any], s = single["_0"] as! [String: Any]
            s["color"] = ["red": 1.09, "green": -0.05, "blue": 0.2, "alpha": 1.0]
            single["_0"] = s; c0["blendedSingleColor"] = single; color["_0"] = c0; style["color"] = color; v["style"] = style
        })
        #expect(wideSolid.extendedColors == [[1.09, -0.05, 0.2], [1.09, -0.05, 0.2]])

        let a = SpaceGradient.RGBA(r: ext[0][0], g: ext[0][1], b: ext[0][2])
        let b = SpaceGradient.RGBA(r: ext[1][0], g: ext[1][1], b: ext[1][2])
        let mid = SpaceGradient.mix(a, b, 0.5)
        #expect(!mid.r.isNaN && !mid.g.isNaN && !mid.b.isNaN)
        #expect(mid.r > 1.0 || mid.g < 0.0, "signed Oklab preserves wide-gamut channels without clamping")
        #expect(mid.g < 0.0)
    }

    /// Vibrant dark Arc imports with `translucencyStyle: "light"` carry `lightTranslucency` so they draw over
    /// `solidActive` / `solidInactive` on macOS Dark, while non-vibrant dark solid imports (`#876`) stay nil.
    @Test func lightTranslucencyPreservedOnlyOnVibrantDarkLightStyle() throws {
        let nonVibrantSolid = try #require(Self.theme("solidBlueDark"))
        #expect(nonVibrantSolid.solid && nonVibrantSolid.lightTranslucency == nil)

        let vibrantSolid = try #require(Self.theme("solidBlueDark") { $0["isVibrant"] = true })
        #expect(vibrantSolid.solid && vibrantSolid.lightTranslucency == true)

        let darkStyleSolid = try #require(Self.theme("solidBlueDark") { v in
            v["isVibrant"] = true
            var style = v["style"] as! [String: Any], color = style["color"] as! [String: Any], c0 = color["_0"] as! [String: Any]
            var single = c0["blendedSingleColor"] as! [String: Any], s = single["_0"] as! [String: Any]
            s["translucencyStyle"] = "dark"
            single["_0"] = s; c0["blendedSingleColor"] = single; color["_0"] = c0; style["color"] = color; v["style"] = style
        })
        #expect(darkStyleSolid.solid && darkStyleSolid.lightTranslucency == nil)

        var lightGrad = try #require(Self.theme("gradientAppearanceBasedDark") { v in
            v["isVibrant"] = true
            Self.gradient(&v) { $0["translucencyStyle"] = "light" }
        })
        #expect(lightGrad.lightTranslucency == true)
        lightGrad.key = lightGrad.colors
        #expect(!lightGrad.drawnOverDarkGradientMaterial)

        var darkGrad = try #require(Self.theme("gradientAppearanceBasedDark") { v in
            v["isVibrant"] = true
            Self.gradient(&v) { $0["translucencyStyle"] = "dark" }
        })
        #expect(darkGrad.lightTranslucency == nil)
        darkGrad.key = darkGrad.colors
        #expect(darkGrad.drawnOverDarkGradientMaterial)
    }
}

struct SpaceThemeTests {
    /// sidebar.json written by older versions lacks the newer keys.
    @Test func decodingFillsMissingKeys() throws {
        let theme = try JSONDecoder().decode(SpaceTheme.self, from: Data(##"{"colors":["#112233","#445566"]}"##.utf8))
        #expect(theme == SpaceTheme(colors: ["#112233", "#445566"], intensity: 0.8, noise: 0.15, appearance: "auto"))
    }

    @Test func roundTrips() throws {
        var theme = SpaceTheme(colors: ["#2861B3", "#2861B3"], intensity: 0.5, noise: 0, appearance: "light",
                               vibrant: true, accent: "#2861B3", solid: true)
        #expect(try JSONDecoder().decode(SpaceTheme.self, from: JSONEncoder().encode(theme)) == theme)
        theme.extendedColors = [[1.08, -0.05, 0.2], [1.08, -0.05, 0.2]]
        theme.lightTranslucency = true
        #expect(try JSONDecoder().decode(SpaceTheme.self, from: JSONEncoder().encode(theme)) == theme)
    }

    @Test func editingColorsClearsExtendedColors() throws {
        var imported = try #require(ArcThemeImportTests.theme("solidBlueDark") { v in
            v["isVibrant"] = true
            var style = v["style"] as! [String: Any], color = style["color"] as! [String: Any], c0 = color["_0"] as! [String: Any]
            var single = c0["blendedSingleColor"] as! [String: Any], s = single["_0"] as! [String: Any]
            s["color"] = ["red": 1.09, "green": -0.05, "blue": 0.2, "alpha": 1.0]
            single["_0"] = s; c0["blendedSingleColor"] = single; color["_0"] = c0; style["color"] = color; v["style"] = style
        })
        #expect(imported.extendedColors == [[1.09, -0.05, 0.2], [1.09, -0.05, 0.2]])
        #expect(imported.lightTranslucency == true)

        // Changing colors drops extendedColors and lightTranslucency so edits are never shadowed by old imported metadata.
        imported.colors = ["#112233", "#445566"]
        #expect(imported.extendedColors == nil && imported.lightTranslucency == nil)
        let saved = try JSONDecoder().decode(SpaceTheme.self, from: JSONEncoder().encode(imported))
        #expect(saved.extendedColors == nil && saved.lightTranslucency == nil && saved.colors == ["#112233", "#445566"])

        // Editing an Auto theme's dark half clears that half's extendedColors and lightTranslucency too.
        var auto = SpaceTheme(light: imported, dark: SpaceTheme(colors: ["#FF0033", "#FF0033"], intensity: 0.9, noise: 0.1, appearance: "dark"))
        auto.dark?.extendedColors = [[1.09, -0.05, 0.2], [1.09, -0.05, 0.2]]
        auto.dark?.lightTranslucency = true
        auto.dark?.colors = ["#223344", "#223344"]
        #expect(auto.dark?.extendedColors == nil && auto.dark?.lightTranslucency == nil)
        #expect(auto.resolved(systemDark: true).extendedColors == nil && auto.resolved(systemDark: true).lightTranslucency == nil)
        #expect(auto.resolved(systemDark: true).colors == ["#223344", "#223344"])
    }

    @Test func editorSliderAndTextureEditsPreserveImportedMetadata() throws {
        let imported = try #require(ArcThemeImportTests.theme("solidBlueDark") { v in
            v["isVibrant"] = true
            var style = v["style"] as! [String: Any], color = style["color"] as! [String: Any], c0 = color["_0"] as! [String: Any]
            var single = c0["blendedSingleColor"] as! [String: Any], s = single["_0"] as! [String: Any]
            s["color"] = ["red": 0.1326, "green": 0.1354, "blue": -0.0207, "alpha": 1.0]
            single["_0"] = s; c0["blendedSingleColor"] = single; color["_0"] = c0; style["color"] = color; v["style"] = style
        })
        let key = ["#222300"]

        let grainEdited = SpaceThemeVariants.edited(from: imported, previousKey: key, previousAppearance: "dark",
                                                    previousWheel: .analogous, key: key, intensity: 0.68, noise: 0.8,
                                                    appearance: "dark", wheel: .analogous, texture: .sand)
        #expect(grainEdited.extendedColors == imported.extendedColors)
        #expect(grainEdited.lightTranslucency == true)
        #expect(grainEdited.noise == 0.8 && grainEdited.texture == .sand)

        let colorEdited = SpaceThemeVariants.edited(from: imported, previousKey: key, previousAppearance: "dark",
                                                    previousWheel: .analogous, key: ["#334455"], intensity: 0.68, noise: 0.8,
                                                    appearance: "dark", wheel: .analogous, texture: .grain)
        #expect(colorEdited.extendedColors == nil && colorEdited.lightTranslucency == nil)

        let appearanceEdited = SpaceThemeVariants.edited(from: imported, previousKey: key, previousAppearance: "dark",
                                                         previousWheel: .analogous, key: key, intensity: 0.68, noise: 0.8,
                                                         appearance: "light", wheel: .analogous, texture: .grain)
        #expect(appearanceEdited.extendedColors == nil && appearanceEdited.lightTranslucency == nil)

        var auto = SpaceTheme(light: imported, dark: imported)
        auto.dark?.extendedColors = [[0.1326, 0.1354, -0.0207], [0.1326, 0.1354, -0.0207]]
        auto.dark?.lightTranslucency = true
        let autoGrain = SpaceThemeVariants.edited(from: auto, previousKey: key, previousAppearance: "auto",
                                                  previousWheel: .analogous, key: key, intensity: 0.7, noise: 0.5,
                                                  appearance: "auto", wheel: .analogous, texture: .grain)
        #expect(autoGrain.extendedColors == auto.extendedColors && autoGrain.lightTranslucency == true)
        #expect(autoGrain.dark?.extendedColors == auto.dark?.extendedColors && autoGrain.dark?.lightTranslucency == true)
    }

    /// A theme that says its appearance keeps it, whatever its colours.
    @Test func explicitAppearanceWinsOverTheColours() {
        #expect(SpaceTheme(colors: ["#FFFFFF", "#FFFFFF"], intensity: 1, noise: 0, appearance: "dark").isDark)
        #expect(!SpaceTheme(colors: ["#000000", "#000000"], intensity: 1, noise: 0, appearance: "light").isDark)
    }

    @Test(arguments: [("#000000", true), ("#FFFFFF", false), ("#2861B3", true), ("#F8D558", false)])
    func autoAppearanceFollowsTheFirstColour(hex: String, dark: Bool) {
        #expect(SpaceTheme(colors: [hex, hex], intensity: 1, noise: 0, appearance: "auto").isDark == dark)
    }
}

/// An Auto theme follows macOS (Arc: background.appearanceBased), issue #155.
struct SpaceThemeAppearanceTests {
    static let light = SpaceTheme(colors: ["#CDCDFC", "#FFE5E5"], intensity: 0.5, noise: 0, appearance: "light", accent: "#C8CAFF")
    static let dark = SpaceTheme(colors: ["#2C273B", "#32263A"], intensity: 1, noise: 0, appearance: "dark", accent: "#010220")

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/155"))
    func autoShowsTheHalfMacOSAsksFor() {
        let theme = SpaceTheme(light: Self.light, dark: Self.dark)
        #expect(theme.followsSystem)
        #expect(theme.resolved(systemDark: false) == Self.light)
        #expect(theme.resolved(systemDark: true) == Self.dark)
    }

    @Test(arguments: [false, true])
    func lightAndDarkKeepTheirLook(systemDark: Bool) {
        #expect(Self.light.resolved(systemDark: systemDark) == Self.light)
        #expect(Self.dark.resolved(systemDark: systemDark) == Self.dark)
    }

    /// An Auto theme with one set of colours (saved before 0.1.29, or an import that had no second
    /// half) stays on the side its colours suit while macOS changes: no derived half (#171).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/171"), arguments: ["#F8D558", "#2861B3", "#F25E6B"])
    func autoThemeWithOneHalfKeepsItsLook(hex: String) {
        let theme = SpaceTheme(colors: [hex, hex], intensity: 0.8, noise: 0.1, appearance: "auto")
        var own = theme
        own.appearance = theme.isDark ? "dark" : "light"
        #expect(theme.resolved(systemDark: false) == own)
        #expect(theme.resolved(systemDark: true) == own)
    }

    /// Every swatch the editor offers, with one, two or three colours on the pad, picked on Auto
    /// follows macOS: a light half while macOS is light, a dark half while it is dark, both kept
    /// through a save, and the editor reopens on Auto. 0.1.30–0.1.32 saved one colour on Auto (the
    /// editor's default) as a fixed light or dark theme, and the space stopped following macOS (#155).
    /// The dark half is the pad's colours over the dark material, as Arc on Automatic draws a picked colour
    /// while macOS is dark, the same as Cra's Dark (#677, Victor 22 Nov 2026). It darkened a light colour
    /// nearly to black before, which Arc never does.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/155"), arguments: SpaceColorPresets.pages.flatMap(\.swatches), 1...3)
    func everySwatchOnAutoFollowsMacOS(swatch: [String], colours: Int) throws {
        // The pad's + adds colours round the wheel from the first (SpaceColorWheel).
        let first = SpaceColorWheel.hsb(swatch[0])
        let key = (0..<colours).map { i in
            swatch.indices.contains(i) ? swatch[i]
                : SpaceColorWheel.hex(hue: (first.hue + SpaceColorWheel.offset(i) + 360).truncatingRemainder(dividingBy: 360),
                                      saturation: first.saturation, brightness: first.brightness)
        }
        let theme = SpaceThemeVariants.theme(key: key, intensity: 0.5, noise: 0.2, appearance: "auto")
        // The editor reads its Auto / Light / Dark back from `appearance` (SpaceStyleEditor).
        #expect(theme.appearance == "auto" && theme.followsSystem && theme.key == key)
        let saved = try JSONDecoder().decode(SpaceTheme.self, from: JSONEncoder().encode(theme))
        #expect(saved == theme)
        let light = saved.resolved(systemDark: false), dark = saved.resolved(systemDark: true)
        // The light half is the editor's Light over the light material, the colours as they are (#677's light side).
        #expect(light.appearance == "light" && light.usesLightMaterial(systemDark: false))
        #expect(light == SpaceThemeVariants.theme(key: key, intensity: 0.5, noise: 0.2, appearance: "light"))
        #expect(dark.appearance == "dark" && !dark.usesLightMaterial(systemDark: true))
        #expect(dark == SpaceThemeVariants.theme(key: key, intensity: 0.5, noise: 0.2, appearance: "dark"))
    }

    /// An Auto space saved before #677 still had the darkened dark half; loading it swaps in today's (the pad's colours
    /// as they are), so it looks as Arc would without being edited again. An Arc import's own halves, a half already
    /// current, and Light or Dark themes are left as they are.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/677"))
    func autoSpacesSavedBeforeKeepTheirColoursInTheDark() throws {
        let key = ["#F2C4CE", "#9DC3E6"]
        var saved = SpaceThemeVariants.theme(key: key, intensity: 0.6, noise: 0.1, appearance: "auto")
        let old = SpaceThemeVariants.darkenedHalf(key: key, intensity: 0.6, noise: 0.1)
        saved.dark = SpaceTheme.Variant(colors: old.colors, intensity: old.intensity, noise: old.noise, vibrant: old.vibrant, accent: old.accent, solid: old.solid)
        #expect(saved.resolved(systemDark: true).isDark, "the old half was nearly black")
        let upgraded = try #require(SpaceThemeVariants.upgradedDarkHalf(saved))
        #expect(upgraded.resolved(systemDark: true) == SpaceThemeVariants.theme(key: key, intensity: 0.6, noise: 0.1, appearance: "dark"))
        #expect(upgraded.resolved(systemDark: false) == saved.resolved(systemDark: false), "the light half stays")
        #expect(SpaceThemeVariants.upgradedDarkHalf(upgraded) == nil, "once only")
        // Not an Arc import's halves (no pad colours), nor a half that doesn't match the old rule, nor Light/Dark.
        #expect(SpaceThemeVariants.upgradedDarkHalf(SpaceTheme(light: Self.light, dark: Self.dark)) == nil)
        var edited = saved
        edited.dark?.intensity = 0.9
        #expect(SpaceThemeVariants.upgradedDarkHalf(edited) == nil)
        #expect(SpaceThemeVariants.upgradedDarkHalf(SpaceThemeVariants.theme(key: key, intensity: 0.6, noise: 0.1, appearance: "dark")) == nil)
    }

    /// Auto on a light Mac is the editor's Light (its sun): the pad's colours as they are over the light material, as
    /// Arc on Automatic draws a picked colour (saved as itself, the appearance changing only the material under it), and
    /// as Auto's dark half is the editor's Dark since #677. A colour that read dark was lifted to HSL lightness 0.9
    /// before, so purple, green and olive on Auto came out a pale lavender grey on a light Mac while the sun showed
    /// them (#677, 0.1.63).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/677"), arguments: SpaceColorPresets.pages.flatMap(\.swatches))
    func autoOnALightMacIsTheEditorsLight(swatch: [String]) {
        let auto = SpaceThemeVariants.theme(key: swatch, intensity: 0.5, noise: 0.2, appearance: "auto")
        let light = SpaceThemeVariants.theme(key: swatch, intensity: 0.5, noise: 0.2, appearance: "light")
        #expect(auto.followsSystem)
        #expect(auto.resolved(systemDark: false) == light)
        #expect(auto.resolved(systemDark: false).isDark == light.isDark)
    }

    /// An Auto space saved with the lifted light half gets today's (the pad's colours as they are) when it loads, so it
    /// looks as the sun shows it without being edited again; its dark half, an Arc import's halves, a light half edited
    /// since, and Light or Dark themes are left as they are (#677).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/677"))
    func autoSpacesSavedWithTheLiftedLightHalfKeepTheirColours() throws {
        let key = ["#5B3F8C", "#2F6B3A", "#6B6B2A"]
        let old = SpaceThemeVariants.liftedHalf(key: key, intensity: 0.6, noise: 0.1)
        var saved = SpaceThemeVariants.theme(key: key, intensity: 0.6, noise: 0.1, appearance: "auto")
        let dark = saved.dark
        saved.colors = old.colors; saved.accent = old.accent; saved.vibrant = old.vibrant; saved.solid = old.solid
        #expect(!saved.resolved(systemDark: false).isDark, "the old half was a pale lift")
        let upgraded = try #require(SpaceThemeVariants.upgradedLightHalf(saved))
        #expect(upgraded.resolved(systemDark: false) == SpaceThemeVariants.theme(key: key, intensity: 0.6, noise: 0.1, appearance: "light"))
        #expect(upgraded.dark == dark, "the dark half stays")
        #expect(SpaceThemeVariants.upgradedLightHalf(upgraded) == nil, "once only")
        #expect(SpaceThemeVariants.upgradedLightHalf(SpaceTheme(light: Self.light, dark: Self.dark)) == nil)
        var edited = saved
        edited.colors[0] = "#EEE8F6"
        #expect(SpaceThemeVariants.upgradedLightHalf(edited) == nil)
        #expect(SpaceThemeVariants.upgradedLightHalf(SpaceThemeVariants.theme(key: key, intensity: 0.6, noise: 0.1, appearance: "light")) == nil)
        // A light pad colour was never lifted: nothing to upgrade.
        #expect(SpaceThemeVariants.upgradedLightHalf(SpaceThemeVariants.theme(key: ["#F2C4CE", "#9DC3E6"], intensity: 0.6, noise: 0.1, appearance: "auto")) == nil)
    }

    /// Light and Dark keep one look whatever macOS shows, for every swatch (#155).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/155"), arguments: SpaceColorPresets.pages.flatMap(\.swatches), ["light", "dark"])
    func everySwatchOnLightOrDarkKeepsOneLook(swatch: [String], appearance: String) {
        let theme = SpaceThemeVariants.theme(key: swatch, intensity: 0.5, noise: 0.2, appearance: appearance)
        #expect(!theme.followsSystem && theme.dark == nil && theme.appearance == appearance)
        #expect(theme.resolved(systemDark: false) == theme.resolved(systemDark: true))
        // Light and Dark keep the colour as Arc does, so its own lightness picks the look (#392).
        #expect(theme.isDark == ((HexColor.luminance(swatch[0]) ?? 0) < 0.45))
    }

    /// A dark half written without its optional fields loads with them off, and one that can't be
    /// read at all is dropped: before, either set the whole sidebar.json aside as corrupt.
    @Test func unreadableDarkHalfDropsOnlyTheHalf() throws {
        let partial = ##"{"colors":["#AA0000","#AA0000"],"intensity":1,"noise":0,"appearance":"auto","dark":{"colors":["#110000","#110000"],"intensity":1}}"##
        let theme = try JSONDecoder().decode(SpaceTheme.self, from: Data(partial.utf8))
        #expect(theme.dark == SpaceTheme.Variant(colors: ["#110000", "#110000"], intensity: 1, noise: 0))
        let broken = ##"{"colors":["#AA0000","#AA0000"],"intensity":1,"noise":0,"appearance":"auto","dark":{"colors":5}}"##
        let kept = try JSONDecoder().decode(SpaceTheme.self, from: Data(broken.utf8))
        #expect(kept.dark == nil && kept.colors == ["#AA0000", "#AA0000"])
    }

    /// Both halves and the editor's colours are saved; a theme without them saves as before.
    @Test func roundTripsBothHalves() throws {
        var theme = SpaceTheme(light: Self.light, dark: Self.dark)
        theme.key = ["#8389FF"]
        #expect(try JSONDecoder().decode(SpaceTheme.self, from: JSONEncoder().encode(theme)) == theme)
        let plain = String(decoding: try JSONEncoder().encode(Self.light), as: UTF8.self)
        #expect(!plain.contains("\"dark\"") && !plain.contains("\"key\""))
    }

    /// The editor's Auto: the light half is the pad's colour (Arc saved the #7FB8D6 swatch picked in
    /// Light as itself); the dark half is the pad's colour too, over the dark material, as Arc keeps a picked
    /// colour while macOS is dark (#677; it darkened toward Arc's default dark half, #01021F, before).
    @Test func editorHalves() throws {
        let theme = SpaceThemeVariants.theme(key: ["#8389FF", "#FF83C8"], intensity: 0.5, noise: 0, appearance: "auto")
        #expect(theme.followsSystem && theme.key == ["#8389FF", "#FF83C8"])
        let light = theme.resolved(systemDark: false), dark = theme.resolved(systemDark: true)
        #expect(light.colors == ["#8389FF", "#FF83C8"] && !light.isDark && light.vibrant)
        #expect(dark.colors == ["#8389FF", "#FF83C8"] && dark.appearance == "dark" && !dark.usesLightMaterial(systemDark: true))
        // One colour on Auto is a flat fill on both halves, the colour over the light material while macOS is
        // light and over the dark one while it is dark (#155, #677; not Arc's fixed `single`).
        let one = SpaceThemeVariants.theme(key: ["#8389FF"], intensity: 0.5, noise: 0, appearance: "auto")
        #expect(one.followsSystem && one.key == ["#8389FF"])
        #expect(one.resolved(systemDark: false).colors == ["#8389FF", "#8389FF"] && one.resolved(systemDark: false).solid)
        #expect(one.resolved(systemDark: true).colors == ["#8389FF", "#8389FF"] && one.resolved(systemDark: true).solid)
        #expect(!one.resolved(systemDark: true).usesLightMaterial(systemDark: true))
        // In Light it is the same flat colour; in Dark too, as Arc keeps it, with dark text (#392).
        #expect(SpaceThemeVariants.theme(key: ["#8389FF"], intensity: 0.5, noise: 0, appearance: "light").solid)
        let darkOne = SpaceThemeVariants.theme(key: ["#8389FF"], intensity: 0.5, noise: 0, appearance: "dark")
        #expect(!darkOne.isDark && darkOne.colors == ["#8389FF", "#8389FF"] && darkOne.solid)
        #expect(SpaceThemeVariants.theme(key: ["#8389FF"], intensity: 0.5, noise: 0, appearance: "dark").dark == nil)
        // A colour that reads dark stays itself on a light Mac, a dark sidebar over the light material, as in Light and
        // Arc (#677; it was lifted to Arc's default light half before, #0000F2 to #CCCCFF).
        let kept = SpaceThemeVariants.theme(key: ["#0000F2"], intensity: 0.5, noise: 0, appearance: "auto").resolved(systemDark: false)
        #expect(kept.isDark && kept.colors == ["#0000F2", "#0000F2"] && kept.usesLightMaterial(systemDark: false))
    }

    /// A grey or black picked on Auto or Dark stays a neutral grey or black while macOS is dark, as
    /// Arc keeps it (offline Arc 1.172, 12 Nov 2026: black, #1A1A1A and #333333 saved as themselves and
    /// drawn neutral). Cra drew every dark half ~73 % over a purple grey (#2B2632), so black came out
    /// #2F2A36 and nothing could reach a neutral dark shade (#392).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/392"), arguments: SpaceColorPresets.pages[4].swatches, ["auto", "dark"])
    func greysStayNeutralInTheDark(swatch: [String], appearance: String) throws {
        for colours in [swatch, swatch + ["#000000"]] {
            let dark = SpaceThemeVariants.theme(key: colours, intensity: 0.5, noise: 0, appearance: appearance).resolved(systemDark: true)
            for hex in dark.colors + [try #require(dark.accent)] {
                let c = try #require(HexColor.components(hex))
                #expect(max(c.r, c.g, c.b) - min(c.r, c.g, c.b) < 1.5 / 255, "\(colours) → \(hex)")
            }
        }
    }

    /// A colour that already reads dark is the dark half's colour itself, one dot a flat fill at the
    /// slider's intensity like Arc's: black at full intensity is black over the dark material, and
    /// the slider takes it lighter or darker. Before, the dark half ignored the slider (#392).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/392"), arguments: ["#000000", "#26456B", "#226149", "#4E3A5A"])
    func darkColoursKeepTheirOwnTone(hex: String) {
        for appearance in ["auto", "dark"] {
            let dark = SpaceThemeVariants.theme(key: [hex], intensity: 1, noise: 0, appearance: appearance).resolved(systemDark: true)
            #expect(dark.colors == [hex, hex] && dark.solid && dark.intensity == 1 && dark.accent == hex)
            let faint = SpaceThemeVariants.theme(key: [hex], intensity: 0.2, noise: 0, appearance: appearance).resolved(systemDark: true)
            #expect(faint.intensity == 0.2)
        }
    }

    /// Auto's dark half follows the slider: a gradient there is see-through at the slider's intensity,
    /// its colours the pad's dark tones (black stays black, navy stays navy). Before #392 the dark half
    /// ignored the slider; until #643 it baked it into opaque stops over grey, so the slider only took
    /// the colours toward grey instead of letting the desktop through (changed with Victor, 20 Nov 2026).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/392"), arguments: [0.0, 0.3, 0.5, 0.8, 1.0])
    func darkGradientFollowsTheSlider(intensity: Double) throws {
        let key = ["#000000", "#26456B"]
        let dark = SpaceThemeVariants.theme(key: key, intensity: intensity, noise: 0, appearance: "auto").resolved(systemDark: true)
        #expect(dark.isDark && dark.vibrant && !dark.solid)
        #expect(dark.intensity == intensity, "the slider is the gradient's opacity over the desktop")
        #expect(dark.colors == key, "dark colours stay themselves")
        #expect(dark.drawnOverMaterial, "drawn as Arc draws an editor theme: at solidAlpha over its material")
    }

    /// Two or three colours make a see-through gradient in every mode, at the slider's intensity, as
    /// Arc's editor saves every pick (`single`, `isVibrant`: its preset pairs, Victor's own space).
    /// Cra drew them opaque, so the slider only took the colours toward white (#596, #643). Arc draws
    /// one like its one-colour themes, the picked colours at solidAlpha over its material (measured on
    /// Arc 1.174, 20 Nov 2026), so Cra does: drawnOverMaterial. An imported vibrant theme keeps the
    /// stops its fit baked in and its own drawing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/643"), .bug("https://github.com/VictorKildahl/cra/issues/596"),
          arguments: ["light", "dark", "auto"])
    func gradientsAreSeeThroughAtTheSlidersIntensity(appearance: String) throws {
        let keys = SpaceColorPresets.pages.flatMap(\.swatches).filter { $0.count == 2 } + [["#F8D558", "#A4F454", "#FF7567"]]
        for key in keys {
            for intensity in [0.1, 0.5, 0.9] {
                let theme = SpaceThemeVariants.theme(key: key, intensity: intensity, noise: 0, appearance: appearance)
                for half in [theme.resolved(systemDark: false), theme.resolved(systemDark: true)] {
                    #expect(half.vibrant && !half.solid && half.intensity == intensity, "\(key) on \(appearance)")
                    #expect(half.drawnOverMaterial, "\(key) on \(appearance)")
                    // Colours that read dark take Arc's darker material for those (translucencyStyle dark).
                    #expect(half.drawnOverDarkGradientMaterial == half.isDark, "\(key) on \(appearance)")
                }
            }
        }
        // One colour stays Arc's flat one-dot fill, over the one-colour material.
        let one = SpaceThemeVariants.theme(key: ["#6CBAD9"], intensity: 0.5, noise: 0, appearance: appearance)
        #expect(one.resolved(systemDark: false).solid && one.resolved(systemDark: true).solid)
        #expect(!one.resolved(systemDark: true).drawnOverDarkGradientMaterial)

        // Arc's measured materials (Arc 1.174, 20 Nov 2026, under Dark): a light pair over 63 + 0.53 · backdrop,
        // a dark pair over 40 + 0.35 · backdrop. Each is lift · 255 + (1 − lift)(1 − dim) · backdrop.
        func material(_ b: SidebarBackdrop) -> (grey: Double, passes: Double) { (b.liftTop * 255, (1 - b.liftTop) * (1 - b.dim)) }
        let lightPair = material(.resolve(solid: true, active: true, fullscreen: false, reduceTransparency: false, tintAvailable: false,
                                          vibrant: .init(dim: 0, liftTop: 0, liftBottom: 0, dimInactive: 1, liftInactive: 0)))
        let darkPair = material(.resolve(solid: true, active: true, fullscreen: false, reduceTransparency: false, tintAvailable: false,
                                         vibrant: .init(dim: 0, liftTop: 0, liftBottom: 0, dimInactive: 1, liftInactive: 0), darkGradient: true))
        #expect(abs(lightPair.grey - 66) <= 4 && abs(lightPair.passes - 0.52) <= 0.02)
        #expect(abs(darkPair.grey - 40) <= 2 && abs(darkPair.passes - 0.35) <= 0.02)

        guard appearance == "light" else { return }
        let picked = SpaceThemeVariants.theme(key: ["#6cbad9", "#7F7EDC"], intensity: 0.8, noise: 0, appearance: "light")
        #expect(picked.colors == ["#6CBAD9", "#7F7EDC"], "the pad's colours are saved and drawn as picked (#392)")
        let arc = try #require(ArcThemeImportTests.theme("gradientVibrantLight"))
        #expect(arc.vibrant && !arc.drawnOverMaterial, "an imported vibrant theme keeps its own drawing")
    }

    /// Light and Dark keep every swatch as it is, as Arc does with its appearance set either way
    /// (offline Arc 1.172, 12 Nov 2026: on Dark, white, red #F25E6B and pastel #F1D1EC were saved as
    /// themselves and drawn as light sidebars with dark text; on Light, black stayed black with white
    /// text). Cra darkened every colour on Dark and lifted dark ones to a pale shade on Light (#392).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/392"), arguments: SpaceColorPresets.pages.flatMap(\.swatches), ["light", "dark"])
    func lightAndDarkKeepThePickedColourAsArcDoes(swatch: [String], appearance: String) {
        let theme = SpaceThemeVariants.theme(key: swatch, intensity: 0.4, noise: 0, appearance: appearance)
        let colours = swatch.map { $0.uppercased() }
        #expect(theme.colors == (colours.count == 1 ? colours + colours : colours) && theme.solid == (colours.count == 1))
        #expect(theme.intensity == 0.4 && theme.appearance == appearance && !theme.followsSystem)
        #expect(theme.isDark == ((HexColor.luminance(colours[0]) ?? 0) < 0.45))
        #expect(theme.resolved(systemDark: false) == theme.resolved(systemDark: true))
    }

    /// No colour on the pad (the pad's − took the last one) is Arc's colourless theme: on Auto the
    /// purple light half and the dark half Arc's own default space has, following macOS, as Cra
    /// imports them; Light or Dark keeps that one half. It is saved with an empty pad, so the editor
    /// reopens on "Tap to pick a color for this space". Before, it drew a flat grey (#300).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/300"), arguments: ["auto", "light", "dark"])
    func noColourIsArcsColourlessTheme(appearance: String) throws {
        let arc = try #require(ArcThemeImportTests.theme("gradientAppearanceBasedDark"))
        let theme = SpaceThemeVariants.theme(key: [], intensity: 0.5, noise: 0, appearance: appearance)
        #expect(theme.key == [] && theme.appearance == appearance)
        let saved = try JSONDecoder().decode(SpaceTheme.self, from: JSONEncoder().encode(theme))
        #expect(saved == theme)
        for systemDark in [false, true] {
            let shownDark = appearance == "auto" ? systemDark : appearance == "dark"
            var shown = saved.resolved(systemDark: systemDark)
            shown.key = nil
            #expect(shown == arc.resolved(systemDark: shownDark))
        }
    }
}
