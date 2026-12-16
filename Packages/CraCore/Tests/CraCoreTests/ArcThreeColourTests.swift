import CraCore
import Foundation
import Testing

/// #1581: Arc draws three colours as a two-colour gradient on its 45° axis with the third laid over it from the top down,
/// clear at the top. Cra spread all three along the diagonal, so the second and third looked swapped, and its Arc import
/// baked the third into two stops.
struct ArcThreeColourTests {

    /// Fixtures/arc-three-colours-samples.txt: offline Arc 1.177, a 1280×1084 pt window, light and not vibrant at
    /// intensity 1, the same point of a red → blue theme without (duo) and with (tri) the overlay [clear, green].
    struct Sample { let y: Double; let duo: SpaceGradient.RGBA; let tri: SpaceGradient.RGBA }

    static let samples: [Sample] = {
        let url = Bundle.module.url(forResource: "arc-three-colours-samples", withExtension: "txt", subdirectory: "Fixtures")!
        return try! String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap { line in
            let n = line.split(whereSeparator: { " ,|".contains($0) }).compactMap { Double($0) }
            guard n.count == 8 else { return nil }
            func c(_ i: Int) -> SpaceGradient.RGBA { .init(r: n[i] / 255, g: n[i + 1] / 255, b: n[i + 2] / 255) }
            return Sample(y: n[1], duo: c(2), tri: c(5))
        }
    }()

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1581"))
    func theOverlayFitsArcsPixels() throws {
        // Rows at y 360 and 740 sit in the command bar's shadow in both captures.
        let points = Self.samples.filter { $0.y != 360 && $0.y != 740 }
        try #require(points.count == 64)
        // Arc's green over its light ground, as the capture shows it where the overlay is strongest.
        let green = SpaceGradient.RGBA(r: 148 / 255, g: 249 / 255, b: 168 / 255)
        var squares = 0.0, worst = 0.0
        for p in points {
            let drawn = SpaceGradient.composite(base: p.duo, overlay: green, at: p.y / 1084)
            for (a, b) in [(drawn.r, p.tri.r), (drawn.g, p.tri.g), (drawn.b, p.tri.b)] {
                squares += (a - b) * (a - b)
                worst = max(worst, abs(a - b))
            }
        }
        let rms = (squares / Double(points.count * 3)).squareRoot() * 255
        #expect(rms < 5, "within 5/255 rms of Arc, \(rms)")
        #expect(worst * 255 < 16, "no point further than 16/255, \(worst * 255)")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1581"))
    func theOverlayIsClearAtTheTopAndStrongestAtTheBottom() {
        #expect(SpaceGradient.overlayOpacity(at: 0) == 0)
        #expect(abs(SpaceGradient.overlayOpacity(at: 1) - 0.92) < 1e-9)
        let ramp = SpaceGradient.overlayOpacities(count: 9)
        #expect(ramp.count == 9 && ramp.first == 0)
        #expect(zip(ramp, ramp.dropFirst()).allSatisfy { $0 < $1 })
        // Nine stops blended straight stay within 1.5 % of the curve.
        for i in 0..<64 {
            let t = Double(i) / 63, p = t * 8, k = min(7, Int(p))
            let straight = ramp[k] + (ramp[k + 1] - ramp[k]) * (p - Double(k))
            #expect(abs(straight - SpaceGradient.overlayOpacity(at: t)) < 0.015 || t < 1.0 / 8)
        }
    }

    /// Over a see-through base the overlay keeps its share of the tint: its contribution against the base's is what
    /// it is over an opaque base. Over an opaque base the layer is the curve itself.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1581"))
    func overASeeThroughBaseTheOverlayKeepsItsShare() {
        for t in [0.25, 0.5, 1.0] {
            let r = SpaceGradient.overlayOpacity(at: t)
            #expect(abs(SpaceGradient.overlayLayerOpacity(at: t, baseOpacity: 1) - r) < 1e-12)
            for a in [0.3, 0.5, 0.8] {
                let b = SpaceGradient.overlayLayerOpacity(at: t, baseOpacity: a)
                // Layered: material·(1-a)(1-b) + base·a(1-b) + overlay·b; the overlay against the base as r against 1-r.
                #expect(abs(b / (a * (1 - b)) - r / (1 - r)) < 1e-9)
                #expect(b <= r)
            }
        }
        #expect(SpaceGradient.overlayLayerOpacity(at: 0, baseOpacity: 0.5) == 0)
    }

    /// The pad's first two colours are the base, the third the overlay, the order Arc's editor shows its dots in
    /// (ArcThemeImport.pad, #1330).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1581"))
    func threeColoursAreABaseAndAnOverlay() {
        #expect(SpaceGradient.layers(["#F5A3C7", "#8EE07A", "#4FD1C5"]) == (["#F5A3C7", "#8EE07A"], "#4FD1C5"))
        #expect(SpaceGradient.layers(["#F5A3C7", "#4FD1C5"]) == (["#F5A3C7", "#4FD1C5"], nil))
        #expect(SpaceGradient.layers(["#F5A3C7"]) == (["#F5A3C7"], nil))
    }

    /// An Arc space with three colours comes over with all three: its base as a two-colour space of the same base
    /// imports, and the overlay's colour third.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1581"))
    func importKeepsTheThirdColour() throws {
        func space(_ overlays: [[String: Any]]) -> [String: Any] {
            func col(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> [String: Any] {
                ["red": r, "green": g, "blue": b, "alpha": a, "colorSpace": "extendedSRGB"]
            }
            let gradient: [String: Any] = ["baseColors": [col(1, 0, 0), col(0, 0, 1)], "overlayColors": overlays,
                                           "modifiers": ["intensityFactor": 1.0, "noiseFactor": 0.0, "overlay": "grain"],
                                           "translucencyStyle": "light", "wheel": ["analogous": [:]]]
            let half: [String: Any] = ["contentOverBackgroundAppearance": "light", "isVibrant": false,
                                       "style": ["color": ["_0": ["blendedGradient": ["_0": gradient]]]]]
            return ["customInfo": ["windowTheme": ["background": ["single": ["_0": half]]]]]
        }
        let clear: [String: Any] = ["red": 0.0, "green": 0.0, "blue": 0.0, "alpha": 0.0, "colorSpace": "extendedSRGB"]
        let green: [String: Any] = ["red": 0.0, "green": 1.0, "blue": 0.0, "alpha": 1.0, "colorSpace": "extendedSRGB"]
        let two = try #require(ArcThemeImport.theme(from: space([])))
        let three = try #require(ArcThemeImport.theme(from: space([clear, green])))
        #expect(three.colors == two.colors + ["#00FF00"])
        #expect(three.colors == ["#E6001A", "#0000FF", "#00FF00"])
        #expect(SpaceGradient.layers(three.colors).overlay == "#00FF00")
        #expect(ArcThemeImport.pad(from: space([clear, green]))?.key == ["#FF0000", "#0000FF", "#00FF00"],
                "the editor's dots in the same order")
    }

    /// A space imported before #1581 has its overlay baked into two stops; the editor still finds its dots in Arc's file.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1581"))
    func anImportFromBeforeStillFindsItsDots() throws {
        let file = try ArcThemePadTests.sidebarFile()
        var before = try #require(ArcThemeImport.theme(from: ArcThemePadTests.space("gradientVibrantLight")))
        before.colors = ["#F1E58A", "#FBC67D"]
        #expect(ArcThemeImport.pad(for: before, inSidebar: file) == ArcThemePadTests.arcPads[0].pad)
    }
}
