import CraCore
import Foundation
import Testing

/// Add Split View's empty pane goes with its command bar when nothing was picked (GitHub #1226).
struct EmptyPaneBarTests {
    static let empty = UUID()

    /// Esc, the bar's ✕ and a click on another pane (Arc 1.175) are all a dismissal.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1226"))
    func dismissingTheBarClosesTheEmptyPane() {
        #expect(EmptyPaneBar.paneToClose(openedFor: Self.empty, closing: .dismissed, stillEmpty: true) == Self.empty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1226"))
    func aPickLeavesThePaneToBeFilled() {
        #expect(EmptyPaneBar.paneToClose(openedFor: Self.empty, closing: .pick, stillEmpty: true) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1226"))
    func aPaneThatHasAPageStays() {
        #expect(EmptyPaneBar.paneToClose(openedFor: Self.empty, closing: .dismissed, stillEmpty: false) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1226"))
    func aBarNotOpenedForAnEmptyPaneClosesNothing() {
        #expect(EmptyPaneBar.paneToClose(openedFor: nil, closing: .dismissed, stillEmpty: true) == nil)
    }
}
