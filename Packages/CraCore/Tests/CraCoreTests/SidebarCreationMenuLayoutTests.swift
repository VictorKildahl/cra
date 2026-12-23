import CoreGraphics
import CraCore
import Testing

/// Where the sidebar's + menu hangs (#2279): inside the window, its tail on the +.
struct SidebarCreationMenuLayoutTests {
    private let size = CGSize(width: 210, height: 296)
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 944)

    /// The reporter's window at x 136 with the + 138 pt into it (their 2x captures): Cra hung the menu 194 pt left of
    /// the +, 56 pt past the window's left edge over the desktop, and drew the tail 20 pt from the menu's right end.
    /// Arc keeps the menu 6 pt inside the window and moves the tail so it still points at the +.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2279"))
    func theMenuStaysInsideTheWindow() {
        let window = CGRect(x: 136, y: 60, width: 900, height: 800)
        let plus = CGRect(x: 260, y: 80, width: 28, height: 28)
        let p = SidebarCreationMenuLayout.place(button: plus, size: size, window: window, screen: screen)
        #expect(p.frame.minX == window.minX + 6, "6 pt in from the window's left edge, as Arc")
        #expect(p.frame.size == size)
        #expect(p.frame.minY == plus.maxY + 10, "the tail's tip 10 pt above the button")
        #expect(p.frame.minX + p.arrowX == plus.midX - SidebarCreationMenuLayout.tailOffset,
                "the tail still points at the + after the menu moved")
        #expect(p.arrowX < size.width / 2 + 30, "the tail sits near the middle, not at the menu's right end")
    }

    /// A window with room to the + menu's left: the menu hangs where Arc 1.172.1 hung it, 194 pt left of the +'s
    /// centre, the tail 3.5 pt left of it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2279"))
    func withRoomTheMenuHangsWhereArcHangsIt() {
        let window = CGRect(x: 0, y: 60, width: 1200, height: 800)
        let plus = CGRect(x: 266, y: 80, width: 28, height: 28)
        let p = SidebarCreationMenuLayout.place(button: plus, size: size, window: window, screen: screen)
        #expect(p.frame.minX == plus.midX - SidebarCreationMenuLayout.buttonCentre)
        #expect(p.arrowX == SidebarCreationMenuLayout.buttonCentre - SidebarCreationMenuLayout.tailOffset)
    }

    /// A sidebar on the right puts the + near the window's right edge: the menu stays 6 pt inside that edge too.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2279"))
    func theMenuStaysInsideTheWindowsRightEdge() {
        let window = CGRect(x: 100, y: 60, width: 900, height: 800)
        let plus = CGRect(x: 990, y: 80, width: 28, height: 28)
        let p = SidebarCreationMenuLayout.place(button: plus, size: size, window: window, screen: screen)
        #expect(p.frame.maxX == window.maxX - 6)
        #expect(p.arrowX <= size.width - SidebarCreationMenuLayout.arrowMargin, "the tail stays off the corner")
    }

    /// A window that sticks out past the screen: the screen's 4 pt margin still wins, as before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2279"))
    func theScreenStillWins() {
        let window = CGRect(x: -150, y: 60, width: 900, height: 800)
        let plus = CGRect(x: 0, y: 80, width: 28, height: 28)
        let p = SidebarCreationMenuLayout.place(button: plus, size: size, window: window, screen: screen)
        #expect(p.frame.minX == screen.minX + 4)
        #expect(p.arrowX == SidebarCreationMenuLayout.arrowMargin, "the tail stops short of the corner")
        let tall = SidebarCreationMenuLayout.place(button: CGRect(x: 266, y: 800, width: 28, height: 28), size: size,
                                                   window: CGRect(x: 0, y: 0, width: 1200, height: 944), screen: screen)
        #expect(tall.frame.maxY == screen.maxY - 4, "the menu stays under the screen's top")
    }
}
