import CoreGraphics
import CraCore
import Testing

/// Arc's toast at the top right of the page, inside the window when the page runs past it (the Library open).
struct ToastPlacementTests {
    let toast = CGSize(width: 270, height: 42)
    let window = CGRect(x: 0, y: 0, width: 1280, height: 800)

    @Test func sitsAtThePagesTopRight() {
        // The tab sidebar at 328 pt, the card 10 pt in from the window's edges.
        let page = CGRect(x: 328, y: 10, width: 942, height: 780)
        #expect(ToastPlacement.frame(size: toast, page: page, window: window) == CGRect(x: 991, y: 740, width: 270, height: 42))
        // The sidebar on the right (#464): the page ends 328 pt short of the window's edge, and so does the toast.
        let left = CGRect(x: 10, y: 10, width: 942, height: 780)
        #expect(ToastPlacement.frame(size: toast, page: left, window: window).maxX == 943)
    }

    @Test func staysInsideTheWindowBesideTheLibrary() {
        // The Library at 417 pt; the page keeps the width it had beside a 328 pt tab sidebar and ends 79 pt past
        // the window's edge (LibraryWidth.page). The toast ends 9 pt in from the window's edge, not 70 pt past it.
        let width = LibraryWidth.page(window: 1280, library: 417, tabSidebar: 328, inset: 10)
        let page = CGRect(x: 417, y: 10, width: width, height: 780)
        #expect(page.maxX == 1359)
        let frame = ToastPlacement.frame(size: toast, page: page, window: window)
        #expect(frame == CGRect(x: 1001, y: 740, width: 270, height: 42))
        #expect(window.contains(frame))
    }
}
