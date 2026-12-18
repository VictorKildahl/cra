import CraCore
import Testing

/// The sidebar's rows hold still under a drag, as Arc's do (#1760).
struct SidebarDragStillTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1760"))
    func theRowsBesideArcsLineStayInPlace() {
        // Cra moved them 3 pt apart.
        #expect(SidebarDragStill.lineNudge == 0)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1760"))
    func noRowTakesTheHoverUnderADrag() {
        // The row under a dragged tab showed its fill and ✕, which cut its title shorter.
        #expect(!SidebarDragStill.hovers(dragging: true))
        #expect(SidebarDragStill.hovers(dragging: false))
    }
}
