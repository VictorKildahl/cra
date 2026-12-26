import CoreGraphics
import CraCore
import Testing

struct SidebarListHeightTests {
    /// GitHub #1319: Arc's legacy scroller shows only while the list overflows (#48). Cra's list kept the document
    /// height it got when it was laid out, so after the sidebar got shorter (the window resized, the list laid out
    /// before its final height) a list of one tab overflowed by the difference and showed a knob nearly as tall as
    /// the sidebar. The document follows the list's height now: a short list fills it exactly and doesn't scroll.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1319"))
    func aShortListFitsWhateverHeightTheSidebarHad() {
        let bottom: CGFloat = 120
        #expect(SidebarListHeight.document(contentBottom: bottom, visible: 900) == 900)
        #expect(SidebarListHeight.document(contentBottom: bottom, visible: 600) == 600)
        #expect(!SidebarListHeight.overflows(contentBottom: bottom, visible: 600))
    }

    /// A long list keeps Arc's ~121 pt of empty space after its last row, and scrolls.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1319"))
    func aLongListKeepsArcsSpaceAfterItsLastRow() {
        #expect(SidebarListHeight.document(contentBottom: 1000, visible: 600) == 1000 + SidebarListHeight.spaceAfterLastRow)
        #expect(SidebarListHeight.overflows(contentBottom: 1000, visible: 600))
        #expect(!SidebarListHeight.overflows(contentBottom: 600 - SidebarListHeight.spaceAfterLastRow, visible: 600))
    }

    /// A group on cards that closes in a list scrolled to its end: its two other tabs and its card's room, 74 pt, leave.
    /// The document took them along, the clip view moved its origin up by as much to fit, and the header and every row
    /// above it jumped 74 pt down under the pointer while the rows below slid up. The document stays as tall as the
    /// bottom of what shows, so the origin fits where it is and only the rows below move.
    @Test func aGroupClosingAtTheEndLeavesTheRowsAboveItInPlace() {
        let visible: CGFloat = 500
        let before = SidebarListHeight.document(contentBottom: 600, visible: visible)
        let origin = before - visible
        let after = SidebarListHeight.document(contentBottom: 600 - 74, visible: visible, shownTop: origin, current: before)
        #expect(after == before)
        #expect(after - visible >= origin)
    }

    /// The room that holds the list goes as it scrolls back up, down to Arc's space after the last row.
    @Test func theRoomThatHoldsTheListGoesAsItScrollsUp() {
        let held: CGFloat = 721, bottom: CGFloat = 526
        #expect(SidebarListHeight.document(contentBottom: bottom, visible: 500, shownTop: 180, current: held) == 680)
        #expect(SidebarListHeight.document(contentBottom: bottom, visible: 500, shownTop: 100, current: 680)
                == bottom + SidebarListHeight.spaceAfterLastRow)
    }

    /// What shows never makes the document taller: a rubber band past the end springs back to it.
    @Test func aRubberBandPastTheEndSpringsBack() {
        #expect(SidebarListHeight.document(contentBottom: 600, visible: 500, shownTop: 260, current: 721) == 721)
    }

    /// The lines at the list's edges (#2839): only while rows are hidden there, the space after the last row aside.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2839"))
    func theLinesShowOnlyWhileRowsAreHiddenPastAnEdge() {
        func lines(_ bottom: CGFloat, _ top: CGFloat) -> [Bool] {
            let h = SidebarListHeight.hidesRows(contentBottom: bottom, visible: 500, shownTop: top)
            return [h.above, h.below]
        }
        // A folder opens past the end, then closes again.
        #expect(lines(300, 0) == [false, false])
        #expect(lines(900, 0) == [false, true])
        #expect(lines(500, 0) == [false, false])
        // Scrolled halfway, then to the last row, with only the empty space left under it.
        #expect(lines(900, 200) == [true, true])
        #expect(lines(900, 400) == [true, false])
    }

    /// When every row leaves what shows (Today cleared far down the list), the list moves up to its rows, as before,
    /// rather than keep an empty sidebar in place.
    @Test func aListWhoseRowsAllLeaveWhatShowsMovesUpToThem() {
        #expect(SidebarListHeight.document(contentBottom: 300, visible: 600, shownTop: 1000, current: 1600) == 600)
    }
}
