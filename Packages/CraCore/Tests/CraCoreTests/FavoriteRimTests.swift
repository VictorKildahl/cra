import Foundation
import Testing
@testable import CraCore

/// The open favorite's rim, as Arc 1.175 draws it (GitHub #1048, measured 1 Dec 2026): 2 pt in the
/// icon's main colour at half strength over the tile's fill; an icon without colour keeps the neutral rim.
struct FavoriteRimTests {
    /// A 16 × 16 icon: a disc of `disc` with three dark bands across it (Spotify's shape), or a plain square.
    static func icon(disc: (UInt8, UInt8, UInt8), bands: Bool = true, square: (UInt8, UInt8, UInt8)? = nil) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: 16 * 16 * 4)
        for y in 0..<16 {
            for x in 0..<16 {
                let dx = Double(x) - 7.5, dy = Double(y) - 7.5
                var c: (UInt8, UInt8, UInt8)?
                if let square, abs(dx) < 6, abs(dy) < 6 { c = square }
                if square == nil, dx * dx + dy * dy <= 56 { c = bands && [5, 8, 11].contains(y) && abs(dx) < 5 ? (25, 20, 20) : disc }
                guard let c else { continue }
                let i = (y * 16 + x) * 4
                px[i] = c.0; px[i + 1] = c.1; px[i + 2] = c.2; px[i + 3] = 255
            }
        }
        return px
    }

    /// Over `fill` at the rim's opacity, as the screen shows it.
    static func shown(_ rim: FavoriteRim, over fill: (Double, Double, Double)) -> (Double, Double, Double) {
        let c = HexColor.components(rim.colors[0])!
        func mix(_ a: Double, _ b: Double) -> Double { a * rim.opacity + b * (1 - rim.opacity) }
        return (mix(c.r * 255, fill.0), mix(c.g * 255, fill.1), mix(c.b * 255, fill.2))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1048"))
    func spotifyGreenRimMatchesArc() throws {
        let main = try #require(FavoriteSelectionTint.mainColor(rgba: Self.icon(disc: (0x1E, 0xD7, 0x60)), width: 16, height: 16))
        #expect(main == "#1ED760", "the bands don't darken the logo's colour")
        let rim = FavoriteRim.arc(mainColor: main, dark: false)
        #expect(Set(rim.colors) == Set([main]))
        // Arc 1.175 shows #90EAA6 on the #F3F3F3 tile.
        let s = Self.shown(rim, over: (0xF3, 0xF3, 0xF3))
        #expect(abs(s.0 - 0x90) < 12 && abs(s.1 - 0xEA) < 12 && abs(s.2 - 0xA6) < 12, "\(s)")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1048"))
    func theLargestHueWins() {
        // Red over most of the icon, a blue square inside it: red.
        var px = Self.icon(disc: (0xEA, 0x43, 0x35), bands: false)
        for y in 6..<10 { for x in 6..<10 { let i = (y * 16 + x) * 4; px[i] = 0x18; px[i + 1] = 0x77; px[i + 2] = 0xF2 } }
        #expect(FavoriteSelectionTint.mainColor(rgba: px, width: 16, height: 16) == "#EA4335")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1048"), arguments: [(0x10, 0x10, 0x10), (0xFF, 0xFF, 0xFF), (0x80, 0x80, 0x80)] as [(UInt8, UInt8, UInt8)])
    func iconsWithoutColourKeepTheNeutralRim(grey: (UInt8, UInt8, UInt8)) {
        let main = FavoriteSelectionTint.mainColor(rgba: Self.icon(disc: (0, 0, 0), square: grey), width: 16, height: 16)
        #expect(main == nil)
        #expect(FavoriteRim.arc(mainColor: main, dark: false) == FavoriteRim(colors: ["#000000", "#000000"], opacity: 0.17))
        #expect(FavoriteRim.arc(mainColor: main, dark: true) == FavoriteRim(colors: ["#FFFFFF", "#FFFFFF"], opacity: 0.14))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1048"))
    func aDotOfColourOnAGlyphIsNotTheIconsColour() {
        // A black glyph with a small red dot (a notification badge): no hue of its own.
        var px = Self.icon(disc: (0, 0, 0), square: (0x10, 0x10, 0x10))
        for y in 2..<4 { for x in 12..<14 { let i = (y * 16 + x) * 4; px[i] = 0xEA; px[i + 1] = 0x43; px[i + 2] = 0x35 } }
        #expect(FavoriteSelectionTint.mainColor(rgba: px, width: 16, height: 16) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1048"))
    func emptyOrBrokenPixelsHaveNoColour() {
        #expect(FavoriteSelectionTint.mainColor(rgba: [], width: 0, height: 0) == nil)
        #expect(FavoriteSelectionTint.mainColor(rgba: [UInt8](repeating: 0, count: 16 * 16 * 4), width: 16, height: 16) == nil)
        #expect(FavoriteSelectionTint.mainColor(rgba: [1, 2, 3], width: 16, height: 16) == nil)
    }
}
