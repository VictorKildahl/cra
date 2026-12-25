import CraCore
import Foundation
import Testing

/// A tab picked in the command bar with the Library open stayed out of sight: the Library covers the tab list.
struct LibraryCommandBarPickTests {
    private let home = UUID(), work = UUID(), first = UUID(), second = UUID()

    private func closes(_ before: (UUID, UUID?), _ now: (UUID, UUID?), picked: UUID? = nil) -> Bool {
        LibraryCommandBarPick.closesLibrary(shownBefore: .init(space: before.0, tab: before.1), now: .init(space: now.0, tab: now.1),
                                            picked: picked)
    }

    /// A tab or an archived one picked, a page in a new tab, Restore Last Closed Tab.
    @Test func anotherTabInFrontClosesTheLibrary() {
        #expect(closes((home, first), (home, second)))
        #expect(closes((home, nil), (home, first)))
    }

    /// "Focus on Work", also with no tab open there; "Move Tab to Work" and "Pin to Work / Plans" take the tab along.
    @Test func anotherSpaceClosesTheLibrary() {
        #expect(closes((home, first), (work, second)))
        #expect(closes((home, first), (work, nil)))
        #expect(closes((home, first), (work, first)))
    }

    /// The tab in front picked by its row, or an empty one that the page filled.
    @Test func thePickedTabAlreadyInFrontClosesTheLibrary() {
        #expect(closes((home, first), (home, first), picked: first))
    }

    /// A command such as View Downloads, a page in a Little Window, ⌘L in the tab in front, a pick that came to nothing.
    @Test func theSameTabInFrontLeavesTheLibraryAlone() {
        #expect(!closes((home, first), (home, first)))
        #expect(!closes((home, first), (home, first), picked: second))
        #expect(!closes((home, nil), (home, nil)))
    }

    /// Close Tab on the last one: no tab shows.
    @Test func noTabLeftLeavesTheLibraryAlone() {
        #expect(!closes((home, first), (home, nil)))
    }
}
