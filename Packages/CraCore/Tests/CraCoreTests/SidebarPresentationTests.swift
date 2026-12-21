import CraCore
import Testing

/// A window with no tab holds its hidden sidebar open, as Arc does (GitHub #483); with a tab the
/// sidebar is as it always was.
struct SidebarPresentationTests {
    /// The report: with the sidebar hidden and no tab open, the sidebar went in whenever the pointer
    /// left it, so picking the next tab meant bringing it out again. Arc keeps it out until a tab opens.
    @Test(.bug("https://github.com/crabrowser/cra/issues/483"))
    func aWindowWithNoTabHoldsItsHiddenSidebarOpen() {
        let empty = SidebarPresentation(sidebarVisible: false, hasSelectedTab: false)
        #expect(empty.mode == .heldOpen)
        #expect(!empty.mayRetract)
    }

    /// Selecting a tab ends the hold: the hidden sidebar goes on its own again, as before #483.
    @Test(.bug("https://github.com/crabrowser/cra/issues/483"))
    func aSelectedTabEndsTheHold() {
        let withTab = SidebarPresentation(sidebarVisible: false, hasSelectedTab: true)
        #expect(withTab.mode == .hidden)
        #expect(withTab.mayRetract)
    }

    /// Victor's report: ⌘S in a window with no tab slid the docked sidebar away and it came straight back out,
    /// floating, so ⌘S read as doing nothing. Hidden by ⌘S there, it is hidden as over a page and goes on its own;
    /// the window becoming empty without ⌘S still holds it open.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2297"))
    func commandSInAWindowWithNoTabHidesTheSidebar() {
        let hidden = SidebarPresentation(sidebarVisible: false, hasSelectedTab: false, hiddenByToggle: true)
        #expect(hidden.mode == .hidden)
        #expect(hidden.mayRetract)
        #expect(SidebarPresentation(sidebarVisible: false, hasSelectedTab: false).mode == .heldOpen)
        // Docking it again docks it, and a folder's preview still keeps it out.
        #expect(SidebarPresentation(sidebarVisible: true, hasSelectedTab: false, hiddenByToggle: true).mode == .docked)
        #expect(!SidebarPresentation(sidebarVisible: false, hasSelectedTab: false, folderPreviewOpen: true, hiddenByToggle: true).mayRetract)
    }

    /// With New tab opens ▸ Home Page the window with no tab shows the home page, not Arc's blank window: hiding the
    /// sidebar there hides it, and it goes when the pointer leaves, as over a page. Victor found ⌘S leaving it out over
    /// the home page, and the pointer moving away didn't send it in.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1569"))
    func theHomePageInAWindowWithNoTabLetsTheSidebarHide() {
        let home = SidebarPresentation(sidebarVisible: false, hasSelectedTab: false, homePageFillsWindow: true)
        #expect(home.mode == .hidden)
        #expect(home.mayRetract)
        // Docking it still docks it, and a folder's preview still keeps it out.
        #expect(SidebarPresentation(sidebarVisible: true, hasSelectedTab: false, homePageFillsWindow: true).mode == .docked)
        #expect(!SidebarPresentation(sidebarVisible: false, hasSelectedTab: false, folderPreviewOpen: true, homePageFillsWindow: true).mayRetract)
        // Only the home page: New tab opens ▸ Command Bar (the default) keeps #483's blank window, held open.
        #expect(HomePage.fillsEmptyWindow(opens: .homePage))
        #expect(!HomePage.fillsEmptyWindow(opens: .commandBar))
    }

    /// A docked sidebar is docked with or without a tab, and one floating over a full-screen page goes
    /// as it did.
    @Test func aDockedSidebarStaysDocked() {
        for hasSelectedTab in [false, true] {
            let docked = SidebarPresentation(sidebarVisible: true, hasSelectedTab: hasSelectedTab)
            #expect(docked.mode == .docked)
            #expect(docked.mayRetract)
        }
    }

    /// Over a page in full screen the docked sidebar is out of sight and the window's edge brings it out
    /// over the page, as before #483 (#315): it is hidden there, and goes on its own.
    @Test func aSidebarOverAFullscreenPageIsHidden() {
        let overPage = SidebarPresentation(sidebarVisible: true, hasSelectedTab: true, pageFullscreen: true)
        #expect(overPage.mode == .hidden)
        #expect(overPage.mayRetract)
    }

    /// A folder's preview keeps the sidebar out whatever the window shows, as it did before #483.
    @Test func aFolderPreviewKeepsItOut() {
        for sidebarVisible in [false, true] {
            for hasSelectedTab in [false, true] {
                let previewing = SidebarPresentation(sidebarVisible: sidebarVisible, hasSelectedTab: hasSelectedTab,
                                                     folderPreviewOpen: true)
                #expect(!previewing.mayRetract)
            }
        }
    }
}

/// ⌘S over a video in full screen (GitHub #1171): the sidebar comes out over the page, as in Arc, and the
/// window's saved choice stays.
struct SidebarToggleTests {
    /// The report: in a full-screen YouTube video ⌘S showed nothing, docked or hidden. It slides the floating
    /// sidebar out over the page now, whichever the saved choice, and the menu row says Show Sidebar.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1171"))
    func commandSOverAFullscreenPageSlidesTheSidebarOut() {
        for sidebarVisible in [false, true] {
            let press = SidebarToggle(sidebarVisible: sidebarVisible, pageFullscreen: true, floatingOut: false)
            #expect(press == .slideOver(out: true))
            #expect(press.shows)
        }
    }

    /// A second ⌘S slides it back, and the saved choice is never touched in full screen.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1171"))
    func aSecondPressSlidesItBack() {
        for sidebarVisible in [false, true] {
            let press = SidebarToggle(sidebarVisible: sidebarVisible, pageFullscreen: true, floatingOut: true)
            #expect(press == .slideOver(out: false))
            #expect(!press.shows)
        }
    }

    /// Outside full screen ⌘S docks or hides the sidebar as it always did, floating out or not (⌘S on a
    /// floating sidebar docks it).
    @Test func outsideFullScreenItDocksOrHides() {
        for floatingOut in [false, true] {
            #expect(SidebarToggle(sidebarVisible: false, pageFullscreen: false, floatingOut: floatingOut) == .choose(visible: true))
            #expect(SidebarToggle(sidebarVisible: true, pageFullscreen: false, floatingOut: floatingOut) == .choose(visible: false))
        }
        #expect(SidebarToggle(sidebarVisible: false, pageFullscreen: false, floatingOut: false).shows)
        #expect(!SidebarToggle(sidebarVisible: true, pageFullscreen: false, floatingOut: false).shows)
    }
}
