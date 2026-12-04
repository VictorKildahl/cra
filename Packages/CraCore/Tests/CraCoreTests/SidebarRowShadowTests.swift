import Foundation
import Testing
@testable import CraCore

/// Arc's shadow under the open tab's row (GitHub #831), read from joodaloop's Arc screenshot at 2x, 4 Dec 2026: how
/// much the sidebar is darkened, by points outside each edge of the row, far from its corners.
struct SidebarRowShadowTests {
    static let below: [(Double, Double)] = [(0.25, 0.128), (0.75, 0.092), (1.25, 0.052), (1.75, 0.036), (2.25, 0.012)]
    static let beside: [(Double, Double)] = [(0.25, 0.060), (0.75, 0.028), (1.25, 0.006)]
    static let above: [(Double, Double)] = [(0.25, 0.010), (0.75, 0.006)]

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/831"))
    func matchesArcBelowBesideAndAbove() {
        for (edge, points) in [(SidebarRowShadow.Edge.below, Self.below), (.beside, Self.beside), (.above, Self.above)] {
            for (d, arc) in points {
                let cra = SidebarRowShadow.darkness(outside: d, edge: edge)
                #expect(abs(cra - arc) < 0.012, "\(edge) \(d) pt: Cra \(cra), Arc \(arc)")
            }
        }
    }

    /// The row reads as lifted, not inset: the shadow is far darker under it than over it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/831"))
    func liesBelowTheRowNotAbove() {
        let under = SidebarRowShadow.darkness(outside: 0.25, edge: .below)
        let over = SidebarRowShadow.darkness(outside: 0.25, edge: .above)
        #expect(under > 0.1)
        #expect(under > 10 * over)
    }

    /// The sidebar's rows are flipped views: there Core Animation's offset has to be positive to go down.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/831"))
    func theLayerOffsetPointsDownInFlippedAndUnflippedLayers() {
        #expect(SidebarRowShadow.layerOffsetHeight(contentsFlipped: true) == SidebarRowShadow.layerDrop)
        #expect(SidebarRowShadow.layerOffsetHeight(contentsFlipped: false) == -SidebarRowShadow.layerDrop)
        #expect(SidebarRowShadow.layerDrop > 0)
    }
}
