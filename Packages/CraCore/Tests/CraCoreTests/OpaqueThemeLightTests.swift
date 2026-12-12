import Testing
@testable import CraCore

/// An opaque theme on Light shows its gradient over Arc's grey, as much grey as the intensity leaves (#1401).
struct OpaqueThemeLightTests {
    private func shown(_ hex: (Double, Double, Double), intensity: Double) -> [Int] {
        [hex.0, hex.1, hex.2].map { Int((OpaqueThemeLight.channel($0 / 255, intensity: intensity) * 255).rounded()) }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func theColourlessThemeReadsAsArcs() {
        // The colourless theme's stops (#CDCDFC → #FFE5E5 at 0.5). Arc 1.177.0 at the top of the sidebar: 219 219 242,
        // near the first stop; Cra pulled 30 % toward white and drew 220 220 253, 9 bluer.
        let top = shown((205, 205, 252), intensity: 0.5)
        #expect(abs(top[0] - 219) <= 3 && abs(top[1] - 219) <= 3 && abs(top[2] - 242) <= 3, "\(top)")
        #expect(top[2] < 252, "below the theme's own blue: a grey, not white")
        let bottom = shown((255, 229, 229), intensity: 0.5)
        #expect(bottom == [246, 231, 231], "\(bottom)")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func theGreysShareIsTheInactiveLiftOverItsRise() {
        #expect(abs(OpaqueThemeLight.weight(intensity: 0.5) - 0.4) < 0.001)
        // Faint themes are mostly grey, full ones mostly colour; the share only falls as intensity rises.
        let shares = stride(from: 0.0, through: 1.0, by: 0.05).map { OpaqueThemeLight.weight(intensity: $0) }
        #expect(zip(shares, shares.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(shares.first! > 0.9 && shares.last! < 0.2)
    }
}
