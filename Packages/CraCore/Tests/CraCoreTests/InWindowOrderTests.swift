import CoreGraphics
import Testing
@testable import CraCore

@Suite struct InWindowOrderTests {
    private let page: CGFloat = 0, dim: CGFloat = 800, card: CGFloat = 801, sidebar: CGFloat = 900, bar: CGFloat = 1000

    /// The order the views end up in when each goes in by its level.
    private func order(_ levels: [CGFloat]) -> [CGFloat] {
        levels.reduce(into: []) { all, level in all.insert(level, at: InWindowOrder.under(level, siblings: all) ?? all.count) }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2594"))
    func clicksGoWhereTheViewsAreDrawn() {
        // The ⌘T bar was open once, so its view is there when the Peek opens and the hidden sidebar comes out.
        #expect(order([page, bar, dim, card, sidebar]) == [page, dim, card, sidebar, bar])
        // The sidebar was out already.
        #expect(order([page, sidebar, dim, card]) == [page, dim, card, sidebar])
        #expect(order([page, dim, card, sidebar, bar]) == [page, dim, card, sidebar, bar])
    }

    @Test func aViewGoesOverThoseOfItsOwnLevel() {
        // The sidebar's shadow, then the sidebar.
        #expect(InWindowOrder.under(sidebar, siblings: [page, dim, sidebar]) == nil)
        #expect(InWindowOrder.under(sidebar, siblings: [page, dim, sidebar, bar]) == 3)
        #expect(InWindowOrder.under(dim, siblings: []) == nil)
    }
}
