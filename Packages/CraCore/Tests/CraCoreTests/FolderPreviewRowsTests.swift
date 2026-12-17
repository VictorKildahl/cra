import CraCore
import CoreGraphics
import Testing

struct FolderPreviewRowsTests {
    /// The shown part of a scrolling preview: six rows and a bit (320 pt less the search field).
    let height: CGFloat = 271

    @Test func thePointerHoversTheRowItIsOn() {
        #expect(FolderPreviewRows.row(atY: 2, offset: 0, height: height, count: 10) == nil)
        #expect(FolderPreviewRows.row(atY: 4, offset: 0, height: height, count: 10) == 0)
        #expect(FolderPreviewRows.row(atY: 48.9, offset: 0, height: height, count: 10) == 0)
        #expect(FolderPreviewRows.row(atY: 49, offset: 0, height: height, count: 10) == 1)
        #expect(FolderPreviewRows.row(atY: 120, offset: 0, height: height, count: 10) == 2)
    }

    /// The list scrolls under a pointer that stays put: the row now under it is the hovered one,
    /// and only that one (#544).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/544"))
    func aScrollMovesTheHoverToTheRowNowUnderThePointer() {
        let still: CGFloat = 120
        #expect(FolderPreviewRows.row(atY: still, offset: 0, height: height, count: 10) == 2)
        #expect(FolderPreviewRows.row(atY: still, offset: 3 * FolderPreviewRows.rowPitch, height: height, count: 10) == 5)
        #expect(FolderPreviewRows.row(atY: still, offset: 100, height: height, count: 10) == 4)
    }

    @Test func nothingIsHoveredPastTheRowsOrOffTheList() {
        // Four rows end at 184 pt; the panel is taller than that only while filtering keeps it.
        #expect(FolderPreviewRows.row(atY: 190, offset: 0, height: height, count: 4) == nil)
        #expect(FolderPreviewRows.row(atY: -1, offset: 90, height: height, count: 10) == nil)
        #expect(FolderPreviewRows.row(atY: height, offset: 0, height: height, count: 10) == nil)
        #expect(FolderPreviewRows.row(atY: 10, offset: 0, height: height, count: 0) == nil)
    }

    /// A group's preview ends in Dia's + row: the selection reaches it as the last row, and ↩ there opens a new tab.
    @Test func theKeysReachTheNewTabRowAfterTheTabs() {
        #expect(FolderPreviewRows.keyboardRow(1 + 1, tabs: 2, adds: true) == 2)
        #expect(FolderPreviewRows.keyboardRow(2 + 1, tabs: 2, adds: true) == 2)
        #expect(FolderPreviewRows.keyboardRow(2 - 1, tabs: 2, adds: true) == 1)
        #expect(FolderPreviewRows.pick(1, tabs: 2, adds: true) == .tab(1))
        #expect(FolderPreviewRows.pick(2, tabs: 2, adds: true) == .newTab)
    }

    /// A search that finds no tab leaves the + row as the only row: it is the selection, and ↩ opens a new tab.
    @Test func withNoTabFoundTheNewTabRowIsTheSelection() {
        #expect(FolderPreviewRows.keyboardRow(0, tabs: 0, adds: true) == 0)
        #expect(FolderPreviewRows.keyboardRow(0 + 1, tabs: 0, adds: true) == 0)
        #expect(FolderPreviewRows.pick(0, tabs: 0, adds: true) == .newTab)
    }

    /// A folder's or a live folder's preview has no + row: the last tab is the last row, and with no tab found ↩ does
    /// nothing.
    @Test func withoutTheNewTabRowTheKeysStopOnTheLastTab() {
        #expect(FolderPreviewRows.keyboardRow(1 + 1, tabs: 2, adds: false) == 1)
        #expect(FolderPreviewRows.pick(2, tabs: 2, adds: false) == nil)
        #expect(FolderPreviewRows.keyboardRow(0, tabs: 0, adds: false) == nil)
        #expect(FolderPreviewRows.pick(0, tabs: 0, adds: false) == nil)
    }

    /// ↓ on the last row goes round to the first and ↑ on the first to the last (#1879), the + row counted as the last.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1879"))
    func theArrowsGoRoundPastEitherEnd() {
        #expect(FolderPreviewRows.step(from: 0, by: 1, tabs: 3, adds: false) == 1)
        #expect(FolderPreviewRows.step(from: 2, by: 1, tabs: 3, adds: false) == 0)
        #expect(FolderPreviewRows.step(from: 0, by: -1, tabs: 3, adds: false) == 2)
        #expect(FolderPreviewRows.step(from: 2, by: -1, tabs: 3, adds: false) == 1)
        #expect(FolderPreviewRows.step(from: 2, by: 1, tabs: 2, adds: true) == 0)
        #expect(FolderPreviewRows.step(from: 0, by: -1, tabs: 2, adds: true) == 2)
    }

    /// One row stays put either way, no row gives none, and a row past the end (a search that shortened the list) steps
    /// from the last.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1879"))
    func oneRowOrNoneAndARowPastTheEnd() {
        #expect(FolderPreviewRows.step(from: 0, by: 1, tabs: 1, adds: false) == 0)
        #expect(FolderPreviewRows.step(from: 0, by: -1, tabs: 0, adds: true) == 0)
        #expect(FolderPreviewRows.step(from: 0, by: 1, tabs: 0, adds: false) == nil)
        #expect(FolderPreviewRows.step(from: 7, by: -1, tabs: 3, adds: false) == 1)
    }
}
