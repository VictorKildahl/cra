import Foundation
import Testing
@testable import CraCore

/// Arc 1.175's command bar shadow (GitHub #1049), measured 1 Dec 2026 over a white page at 1x: how much the
/// page is darkened, by points outside each edge of the bar, far from its corners.
struct CommandBarShadowTests {
    static let beside: [(Double, Double)] = [(1, 0.204), (9, 0.176), (21, 0.133), (33, 0.102), (45, 0.071), (61, 0.043), (77, 0.020), (97, 0.008)]
    static let below: [(Double, Double)] = [(1, 0.290), (10, 0.259), (26, 0.200), (46, 0.133), (56, 0.102), (76, 0.055), (96, 0.031)]
    static let above: [(Double, Double)] = [(1, 0.125), (16, 0.082), (36, 0.043), (56, 0.020)]

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1049"))
    func matchesArcBesideBelowAndAbove() {
        for (edge, points) in [(CommandBarShadow.Edge.beside, Self.beside), (.below, Self.below), (.above, Self.above)] {
            for (d, arc) in points {
                let cra = CommandBarShadow.darkness(outside: d, edge: edge)
                #expect(abs(cra - arc) < 0.02, "\(edge) \(d) pt: Cra \(cra), Arc \(arc)")
            }
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1049"))
    func theRoomAroundTheBarHoldsTheWholeShadow() {
        let m = CommandBarShadow.margin
        #expect(CommandBarShadow.darkness(outside: m, edge: .beside) < 0.002)
        #expect(CommandBarShadow.darkness(outside: m, edge: .below) < 0.004)
        #expect(m < 200, "a panel no bigger than it has to be")
    }
}
