import CraCore
import Testing

/// The bar over each page's card, as Arc 1.177 draws it in a split with the toolbar on (#1829).
struct PaneBarTests {
    /// giladgd's recording looked like Arc's pane bars were about 34 pt; measured in Arc 1.177 itself they are 32,
    /// the same as the bar over a page shown alone, and the developer bar stays taller.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1829"))
    func eachPaneBarIsArcs32Points() {
        #expect(PaneBar.height == 32)
        #expect(PaneBar.developerHeight == 40)
        #expect(PaneBar.developerHeight > PaneBar.height)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2711"))
    func onlyASplitPanesBarExcludesTitlebarWindowDrag() {
        #expect(PaneBar.excludesTitlebarWindowDrag(inSplit: true))
        #expect(!PaneBar.excludesTitlebarWindowDrag(inSplit: false))
    }
}
