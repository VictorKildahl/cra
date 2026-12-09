import CraCore
import Foundation
import Testing

/// Arc's grain dial has a texture as well as an amount: a click on its centre goes fine grain → sand → denim, and Arc
/// saves it as the theme's `modifiers.overlay` beside `noiseFactor`. Cra had the grain only (GitHub #1293).
struct ThemeOverlayTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1293"))
    func theDialsCentreGoesThroughArcsThreeTextures() {
        #expect(ThemeOverlay.grain.next == .sand)
        #expect(ThemeOverlay.sand.next == .denim)
        #expect(ThemeOverlay.denim.next == .grain)
        // Tweed (in Arc's files, not on its dial) goes on to grain like the last one.
        #expect(ThemeOverlay.tweed.next == .grain)
        #expect(ThemeOverlay.dial == [.grain, .sand, .denim])
    }

    /// A theme saved before has no overlay and reads as grain; grain is saved as nothing, so every existing file
    /// reads and saves as it did (CLAUDE.md rule 4), and only a sand, denim or tweed theme carries the key.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1293"))
    func grainIsWhatAThemeWithoutOneHasAndIsntWritten() throws {
        let old = try JSONDecoder().decode(SpaceTheme.self, from: Data(##"{"colors":["#111111","#222222"],"intensity":0.5,"noise":0.3,"appearance":"dark"}"##.utf8))
        #expect(old.texture == .grain)
        var t = old
        t.texture = .grain
        let saved = String(decoding: try JSONEncoder().encode(t), as: UTF8.self)
        #expect(!saved.contains("overlay"))
        t.texture = .denim
        let denim = try JSONEncoder().encode(t)
        #expect(String(decoding: denim, as: UTF8.self).contains(#""overlay":"denim""#))
        #expect(try JSONDecoder().decode(SpaceTheme.self, from: denim).texture == .denim)
        // One this Cra doesn't know reads as grain, not a failed sidebar.json.
        let unknown = ##"{"colors":["#111111"],"intensity":0.5,"noise":0.3,"appearance":"dark","overlay":"velvet"}"##
        #expect(try JSONDecoder().decode(SpaceTheme.self, from: Data(unknown.utf8)).texture == .grain)
    }

    /// An Arc import keeps the space's texture, on a one-colour theme, a gradient and both halves of an Auto one.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1293"), arguments: ["grain", "sand", "denim", "tweed"])
    func anArcImportKeepsItsTexture(overlay: String) throws {
        let mods: [String: Any] = ["noiseFactor": 0.4, "intensityFactor": 1, "overlay": overlay]
        let solid: [String: Any] = ["blendedSingleColor": ["_0": ["color": ["red": 0.2, "green": 0.4, "blue": 0.7, "alpha": 1], "modifiers": mods]]]
        let gradient: [String: Any] = ["blendedGradient": ["_0": ["baseColors": [["red": 0.9, "green": 0.8, "blue": 0.3, "alpha": 1]], "modifiers": mods]]]
        func space(_ background: [String: Any]) -> [String: Any] { ["customInfo": ["windowTheme": ["background": background]]] }
        func variant(_ color: [String: Any], _ appearance: String) -> [String: Any] {
            ["style": ["color": ["_0": color]], "contentOverBackgroundAppearance": appearance]
        }
        let want = try #require(ThemeOverlay(rawValue: overlay))
        #expect(ArcThemeImport.theme(from: space(["single": ["_0": variant(solid, "dark")]]))?.texture == want)
        #expect(ArcThemeImport.theme(from: space(["single": ["_0": variant(gradient, "light")]]))?.texture == want)
        let auto = try #require(ArcThemeImport.theme(from: space(["appearanceBased": ["light": variant(gradient, "light"), "dark": variant(solid, "dark")]])))
        #expect(auto.texture == want && auto.resolved(systemDark: true).texture == want)
    }

    /// A grain layer under one 8-bit step changes no pixel but still costs a full-window blend every frame (#1068).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func grainUnderOneStepIsntDrawn() {
        #expect(!ThemeOverlay.isVisible(opacity: 0))
        #expect(!ThemeOverlay.isVisible(opacity: 0.5 / 255))
        #expect(ThemeOverlay.isVisible(opacity: 1.0 / 255))
        #expect(ThemeOverlay.isVisible(opacity: 0.1))
    }
}
