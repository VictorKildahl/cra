import CoreGraphics
import CraCore
import Testing

/// Where the sidebar's + menu opens (Arc's ArcMenu from PlusMenuIcon). Screen points, y up.
struct SidebarCreationMenuLayoutTests {
    let size = CGSize(width: 210, height: 296)
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)

    /// A wide window: the button's centre 194 pt into the menu, the tail 3.5 pt left of it, the tail's
    /// tip 10 pt above the button (Arc 1.172.1).
    @Test func hangsFromTheButtonInAWideWindow() {
        let window = CGRect(x: 100, y: 100, width: 1200, height: 800)
        let button = CGRect(x: 380, y: 110, width: 28, height: 28)
        let place = SidebarCreationMenuLayout.place(size: size, button: button, window: window, screen: screen)
        #expect(place.frame.origin == CGPoint(x: 394 - 194, y: 148))
        #expect(place.frame.size == size)
        #expect(place.arrowX == 190.5)
    }

    /// A window near the screen's left edge with the + about 140 pt in: Arc keeps the menu 6 pt inside
    /// the window's left edge and moves the tail along so it still points at the button, where Cra hung
    /// the menu out over the desktop with the tail near its right end.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2279"))
    func staysInsideTheWindowsLeftEdge() {
        let window = CGRect(x: 108, y: 60, width: 900, height: 800)
        let button = CGRect(x: 234, y: 70, width: 28, height: 28)
        let place = SidebarCreationMenuLayout.place(size: size, button: button, window: window, screen: screen)
        #expect(place.frame.minX == window.minX + 6)
        #expect(place.arrowX == button.midX - place.frame.minX - 3.5)
        #expect(place.arrowX < size.width - 60)
    }

    /// A menu that already fits keeps its usual place: 10 pt inside the window, nothing moves.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2279"))
    func aMenuThatFitsStaysPut() {
        let window = CGRect(x: 0, y: 60, width: 900, height: 800)
        let button = CGRect(x: 190, y: 70, width: 28, height: 28)
        let place = SidebarCreationMenuLayout.place(size: size, button: button, window: window, screen: screen)
        #expect(place.frame.minX == button.midX - 194)
        #expect(place.frame.minX == 10)
        #expect(place.arrowX == 190.5)
    }

    /// The right edge the same way: a sidebar on the right with the + 16 pt from the window's edge.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2279"))
    func staysInsideTheWindowsRightEdge() {
        let window = CGRect(x: 300, y: 60, width: 400, height: 600)
        let button = CGRect(x: 670, y: 70, width: 28, height: 28)
        let place = SidebarCreationMenuLayout.place(size: size, button: button, window: window, screen: screen)
        #expect(place.frame.maxX == window.maxX - 6)
        #expect(place.arrowX == size.width - 18)
    }

    /// A window narrower than the menu keeps its left edge, as Arc lines the menu up with it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2279"))
    func aNarrowWindowKeepsItsLeftEdge() {
        let window = CGRect(x: 300, y: 60, width: 180, height: 600)
        let button = CGRect(x: 440, y: 70, width: 28, height: 28)
        let place = SidebarCreationMenuLayout.place(size: size, button: button, window: window, screen: screen)
        #expect(place.frame.minX == window.minX + 6)
    }

    /// The screen still wins: a window hanging off the screen's left edge keeps the menu on the screen.
    @Test func theScreenStillWins() {
        let window = CGRect(x: -200, y: 60, width: 900, height: 800)
        let button = CGRect(x: -60, y: 70, width: 28, height: 28)
        let place = SidebarCreationMenuLayout.place(size: size, button: button, window: window, screen: screen)
        #expect(place.frame.minX == screen.minX + 4)
        #expect(place.arrowX == 18)
    }

    /// The menu's top stays 4 pt under the screen's top.
    @Test func staysUnderTheScreensTop() {
        let window = CGRect(x: 100, y: 600, width: 900, height: 340)
        let button = CGRect(x: 380, y: 700, width: 28, height: 28)
        let place = SidebarCreationMenuLayout.place(size: size, button: button, window: window, screen: screen)
        #expect(place.frame.maxY == screen.maxY - 4)
    }
}
