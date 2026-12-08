import CraCore
import Testing

struct SidebarHoverTests {
    /// A floating sidebar, brought out from the window's edge, shows its hover-only controls at once, with no second
    /// hover over it; a docked one only while the pointer is over it, as before (#942).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1331"))
    func aFloatingSidebarShowsItsControlsWithoutASecondHover() {
        #expect(SidebarHover.controlsShown(pointerInSidebar: false, floating: true))
        #expect(SidebarHover.controlsShown(pointerInSidebar: true, floating: true))
        #expect(SidebarHover.controlsShown(pointerInSidebar: true, floating: false))
        #expect(!SidebarHover.controlsShown(pointerInSidebar: false, floating: false))
    }
}
