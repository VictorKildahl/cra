import CoreGraphics
import CraCore
import Testing

struct SidebarListHeightTests {
    /// GitHub #1319: Arc's legacy scroller shows only while the list overflows (#48). Cra's list kept the document
    /// height it got when it was laid out, so after the sidebar got shorter (the window resized, the list laid out
    /// before its final height) a list of one tab overflowed by the difference and showed a knob nearly as tall as
    /// the sidebar. The document follows the list's height now: a short list fills it exactly and doesn't scroll.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1319"))
    func aShortListFitsWhateverHeightTheSidebarHad() {
        let bottom: CGFloat = 120
        #expect(SidebarListHeight.document(contentBottom: bottom, visible: 900) == 900)
        #expect(SidebarListHeight.document(contentBottom: bottom, visible: 600) == 600)
        #expect(!SidebarListHeight.overflows(contentBottom: bottom, visible: 600))
    }

    /// A long list keeps Arc's ~121 pt of empty space after its last row, and scrolls.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1319"))
    func aLongListKeepsArcsSpaceAfterItsLastRow() {
        #expect(SidebarListHeight.document(contentBottom: 1000, visible: 600) == 1000 + SidebarListHeight.spaceAfterLastRow)
        #expect(SidebarListHeight.overflows(contentBottom: 1000, visible: 600))
        #expect(!SidebarListHeight.overflows(contentBottom: 600 - SidebarListHeight.spaceAfterLastRow, visible: 600))
    }
}
