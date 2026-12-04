import CraCore
import Foundation
import Testing

/// Arc's "New Tab Created" toast for every tab opened behind the page while the sidebar is hidden
/// (GitHub #543), not only ⌘Return in the command bar (#85).
struct BackgroundTabToastTests {
    let shown = UUID(), other = UUID()

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/543"))
    func hiddenSidebarSaysSo() {
        #expect(BackgroundTabToast.text(sidebarVisible: false, tabSpace: shown, shownSpace: shown, tabSpaceTitle: "Work")
                == "New Tab Created")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/543"))
    func sidebarOutShowsTheRowInstead() {
        // In the space the window shows, the new row in Today says it. A tab in another space has no row on screen:
        // Arc names that space even with the sidebar out (#1184, BackgroundTabToastRouteTests).
        #expect(BackgroundTabToast.text(sidebarVisible: true, tabSpace: shown, shownSpace: shown, tabSpaceTitle: "Work") == nil)
        #expect(BackgroundTabToast.text(sidebarVisible: true, tabSpace: nil, shownSpace: shown, tabSpaceTitle: nil) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/543"))
    func anotherSpaceIsNamed() {
        #expect(BackgroundTabToast.text(sidebarVisible: false, tabSpace: other, shownSpace: shown, tabSpaceTitle: "Home")
                == "New Tab Created in Home")
        // No name to give, or no space known: the plain toast.
        #expect(BackgroundTabToast.text(sidebarVisible: false, tabSpace: other, shownSpace: shown, tabSpaceTitle: "")
                == "New Tab Created")
        #expect(BackgroundTabToast.text(sidebarVisible: false, tabSpace: nil, shownSpace: shown, tabSpaceTitle: nil)
                == "New Tab Created")
    }
}

/// A link Air Traffic Control sent to another space says where it went (GitHub #1184, cysazi): Arc's
/// `backgroundTabCreatedInSpace` toast "New Tab Created in Personal" shows with the sidebar out too (the reporter's
/// Arc 1.17x recording), since the window's sidebar shows another space and no new row. Without it a ⌘-click or
/// middle click on a routed link looks like it did nothing.
struct BackgroundTabToastRouteTests {
    let shown = UUID(), other = UUID()

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1184"))
    func anotherSpaceIsNamedWithTheSidebarOut() {
        #expect(BackgroundTabToast.text(sidebarVisible: true, tabSpace: other, shownSpace: shown, tabSpaceTitle: "Personal")
                == "New Tab Created in Personal")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1184"))
    func anotherSpaceWithoutANameStillSaysSo() {
        // Nothing on screen shows the tab, so the toast says it even with no name to give.
        #expect(BackgroundTabToast.text(sidebarVisible: true, tabSpace: other, shownSpace: shown, tabSpaceTitle: "")
                == "New Tab Created")
        #expect(BackgroundTabToast.text(sidebarVisible: true, tabSpace: other, shownSpace: shown, tabSpaceTitle: nil)
                == "New Tab Created")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1184"))
    func theShownSpaceStaysQuietWithTheSidebarOut() {
        // A route to the space the window already shows: the row is there, no toast (as #543).
        #expect(BackgroundTabToast.text(sidebarVisible: true, tabSpace: shown, shownSpace: shown, tabSpaceTitle: "Personal") == nil)
    }
}

/// Arc's "New Tab Created" toast is a button (GitHub #543, gxcodes): a click opens the tab it announced.
/// Arc's BackgroundTabNotificationContent carries the window and the tab (`windowID`, `itemID`), and
/// another background tab while the toast is up replaces it, so the click opens the newest one.
struct BackgroundTabToastClickTests {
    let first = UUID(), second = UUID()

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/543"))
    func clickOpensTheAnnouncedTab() {
        #expect(BackgroundTabToast.clickOpens(announced: [first], isOpen: { _ in true }) == first)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/543"))
    func clickOpensTheNewestOfSeveral() {
        #expect(BackgroundTabToast.clickOpens(announced: [first, second], isOpen: { _ in true }) == second)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/543"))
    func aClosedTabOpensNothing() {
        // Closed (or archived) before the click: nothing opens, not the one before it.
        #expect(BackgroundTabToast.clickOpens(announced: [first, second], isOpen: { $0 == first }) == nil)
        #expect(BackgroundTabToast.clickOpens(announced: [], isOpen: { _ in true }) == nil)
    }
}
