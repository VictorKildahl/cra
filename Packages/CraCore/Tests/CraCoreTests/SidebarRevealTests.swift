import CoreGraphics
import CraCore
import Foundation
import Testing

struct SidebarRevealTests {
    /// The case measured on 11 Dec 2026: 100 tabs, the first one selected, the list scrolled to its end, then a ⌘-click
    /// in the page. The new tab is made behind the page, so the active row stays the first tab, and the list only
    /// scrolled when the active row changed: the new row came in 3,428 pt above what showed. Arc 1.177 and Dia 1.61
    /// scroll to it.
    @Test func aTabMadeBehindThePageIsBroughtIntoViewThoughTheSelectionStays() {
        let first = UUID(), new = UUID()
        #expect(SidebarReveal.row(active: first, lastActive: first, openedBehind: new, dragging: false) == new)
        #expect(SidebarReveal.row(active: first, lastActive: first, openedBehind: nil as UUID?, dragging: false) == nil)
    }

    /// A row that becomes active is brought into view as before, also when a tab was made behind the page in the
    /// same change.
    @Test func aNewActiveRowComesFirst() {
        let old = UUID(), now = UUID(), new = UUID()
        #expect(SidebarReveal.row(active: now, lastActive: old, openedBehind: nil, dragging: false) == now)
        #expect(SidebarReveal.row(active: now, lastActive: old, openedBehind: new, dragging: false) == now)
    }

    /// While a row is dragged, the list stays where the drag has it.
    @Test func nothingIsBroughtIntoViewWhileARowIsDragged() {
        let first = UUID(), other = UUID(), new = UUID()
        #expect(SidebarReveal.row(active: first, lastActive: first, openedBehind: new, dragging: true) == nil)
        #expect(SidebarReveal.row(active: other, lastActive: first, openedBehind: nil, dragging: true) == nil)
    }

    /// The scroll as Arc's: as little as shows the whole row. Above what shows, the row lands on the top edge (the
    /// measured case: the list at 3,490 pt, the new row at the top of Today, 0 to 41 pt); below, on the bottom edge.
    @Test func theListScrollsAsLittleAsShowsTheWholeRow() {
        let shown: CGFloat = 650, document: CGFloat = 4140
        #expect(SidebarReveal.origin(top: 62, bottom: 103, shownTop: 3490, shownHeight: shown, documentHeight: document) == 62)
        #expect(SidebarReveal.origin(top: 1000, bottom: 1041, shownTop: 0, shownHeight: shown, documentHeight: document) == 391)
    }

    /// A row that shows whole already never moves the list, also right at an edge.
    @Test func aRowThatShowsLeavesTheListAlone() {
        let shown: CGFloat = 650, document: CGFloat = 4140
        #expect(SidebarReveal.origin(top: 3490, bottom: 3531, shownTop: 3490, shownHeight: shown, documentHeight: document) == nil)
        #expect(SidebarReveal.origin(top: 4099, bottom: 4140, shownTop: 3490, shownHeight: shown, documentHeight: document) == nil)
        #expect(SidebarReveal.origin(top: 3700, bottom: 3741, shownTop: 3490, shownHeight: shown, documentHeight: document) == nil)
    }

    /// The origin stays within the document, and a list with no height yet does not scroll.
    @Test func theOriginStaysInTheDocument() {
        #expect(SidebarReveal.origin(top: 0, bottom: 41, shownTop: 120, shownHeight: 650, documentHeight: 4140) == 0)
        #expect(SidebarReveal.origin(top: 4100, bottom: 4141, shownTop: 0, shownHeight: 650, documentHeight: 4140) == 3490)
        #expect(SidebarReveal.origin(top: 62, bottom: 103, shownTop: 3490, shownHeight: 0, documentHeight: 4140) == nil)
    }

    /// With Settings ▸ Links ▸ "Group links you ⌘-click" on, the new tab goes into a group: its own row shows while the
    /// group is open, the group's row while it is closed. A tab with no row above it at all asks for nothing.
    @Test func aTabInAClosedGroupShowsTheGroupsRow() {
        let today = UUID(), group = UUID(), tab = UUID()
        let parents = [tab: group, group: today]
        let parent = { (id: UUID) in parents[id] }
        #expect(SidebarReveal.shownItem(for: tab, parent: parent, hasRow: { [group, tab].contains($0) }) == tab)
        #expect(SidebarReveal.shownItem(for: tab, parent: parent, hasRow: { $0 == group }) == group)
        #expect(SidebarReveal.shownItem(for: tab, parent: parent, hasRow: { _ in false }) == nil)
    }

    /// The list scrolls for a tab in the space the window shows while the sidebar is out. Hidden, or for another space,
    /// BackgroundTabToast's toast says it instead.
    @Test func onlyTheShownSpacesListWithTheSidebarOutScrolls() {
        let shown = UUID(), other = UUID()
        #expect(SidebarReveal.showsOpenedTab(sidebarVisible: true, tabSpace: shown, shownSpace: shown))
        #expect(!SidebarReveal.showsOpenedTab(sidebarVisible: false, tabSpace: shown, shownSpace: shown))
        #expect(!SidebarReveal.showsOpenedTab(sidebarVisible: true, tabSpace: other, shownSpace: shown))
        #expect(!SidebarReveal.showsOpenedTab(sidebarVisible: true, tabSpace: nil, shownSpace: shown))
    }
}
