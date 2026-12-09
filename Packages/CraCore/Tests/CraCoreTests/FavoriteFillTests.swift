import Foundation
import Testing
@testable import CraCore

/// The open favorite's fill on a dark space (GitHub #1396), measured from the reporter's capture of an active Arc
/// window (9 Dec 2026): the tiles sit on a sidebar of about #1C1C1C, and Arc fills the open one far lighter than Cra
/// did (white 0.13), tinted toward its icon's colour.
struct FavoriteFillTests {
    /// Over the sidebar, as the screen shows it.
    static func shown(_ fill: FavoriteFill, over ground: Double = 28) -> (Double, Double, Double) {
        let c = HexColor.components(fill.color)!
        func mix(_ x: Double) -> Double { x * 255 * fill.alpha + ground * (1 - fill.alpha) }
        return (mix(c.r), mix(c.g), mix(c.b))
    }

    static func near(_ s: (Double, Double, Double), _ arc: (Double, Double, Double), within: Double = 8) -> Bool {
        abs(s.0 - arc.0) <= within && abs(s.1 - arc.1) <= within && abs(s.2 - arc.2) <= within
    }

    /// GitHub's black glyph has no colour: Arc's open tile is a plain grey, #909090 on the dark sidebar.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1396"))
    func anIconWithoutColourGetsALightGreyFill() {
        let fill = FavoriteFill.arc(mainColor: nil, dark: true)
        #expect(Self.near(Self.shown(fill), (144, 144, 144), within: 3), "\(Self.shown(fill))")
    }

    /// YouTube's and Gmail's open tiles take a soft tint of the icon: #9A8283 and #948286 in Arc.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1396"), arguments: [
        ("#FF0033", 154.0, 130.0, 131.0), ("#EA4335", 148.0, 130.0, 134.0),
    ])
    func aColouredIconTintsTheFill(main: String, r: Double, g: Double, b: Double) {
        let s = Self.shown(FavoriteFill.arc(mainColor: main, dark: true))
        #expect(Self.near(s, (r, g, b)), "\(s)")
        #expect(s.0 > s.1, "it leans to the icon's red")
    }

    /// A light space keeps Arc 1.175's plain white at 38 %, untinted (#1048).
    @Test func aLightSpaceKeepsThePlainWhiteFill() {
        #expect(FavoriteFill.arc(mainColor: "#FF0033", dark: false) == FavoriteFill(color: "#FFFFFF", alpha: 0.38))
        #expect(FavoriteFill.arc(mainColor: nil, dark: false) == FavoriteFill(color: "#FFFFFF", alpha: 0.38))
    }
}
