import CraCore
import Testing

/// The File menu has Arc's sections and rows: Share… at the head of the last one, New Profile
/// with New Easel, Close Tab only while a tab is selected (GitHub #279, Arc 1.172.1).
struct FileMenuTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/279"), arguments: [true, false])
    func arcSections(tabSelected: Bool) {
        #expect(FileMenu.shown(tabSelected: tabSelected) == [
            ["newTab", "newWindow", "newBlankWindow", "newIncognitoWindow", "newLittleWindow", "reopenClosedTab"],
            ["editURL"],
            ["newProfile", "newEasel"],
            tabSelected ? ["closeWindow", "closeTab"] : ["closeWindow"],
            ["share", "capturePage", "captureFullPage", "capturePortrait", "savePageAs", "installApp", "print"],
        ])
    }

    /// Close Group sits after Close Tab while Open folders on cards is on; `arcSections` has the menu with cards off.
    @Test(arguments: [true, false])
    func closeGroupShowsOnCards(tabSelected: Bool) {
        let off = FileMenu.shown(tabSelected: tabSelected), on = FileMenu.shown(tabSelected: tabSelected, cards: true)
        #expect(on[3] == (tabSelected ? ["closeWindow", "closeTab", "closeGroup"] : ["closeWindow", "closeGroup"]))
        #expect(on.map { $0.filter { $0 != "closeGroup" } } == off)
    }

    /// ⌘W (Close Tab) closes what is in front. With a tab, the command bar first (#497), then the tab.
    /// A window with no tab, the bar over it or not, closes as a whole, as a new incognito window does
    /// in Arc at once (#644): Close Tab is hidden there, so ⌘W is the window's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/644"))
    func closeTabClosesWhatIsInFront() {
        #expect(FileMenu.closeTab(commandBarOpen: true, tabSelected: true) == .commandBar)
        #expect(FileMenu.closeTab(commandBarOpen: false, tabSelected: true) == .tab)
        #expect(FileMenu.closeTab(commandBarOpen: true, tabSelected: false) == .window)
        #expect(FileMenu.closeTab(commandBarOpen: false, tabSelected: false) == .window)
    }

    /// Discussion #929: a locked space shows no tab, and ⌘W there takes neither the hidden tab nor the window.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/929"))
    func closeTabLeavesALockedSpaceAlone() {
        #expect(FileMenu.closeTab(commandBarOpen: false, tabSelected: false, spaceLocked: true) == .nothing)
        #expect(FileMenu.closeTab(commandBarOpen: true, tabSelected: false, spaceLocked: true) == .commandBar)
    }

    /// Victor, 5 Dec 2026: on a new tab's home page ⌘W took two presses, the first closing only the page's search. The
    /// bar there is the page's own search field, not a bar over the tab, so ⌘W closes the tab at once.
    @Test func closeTabOnTheHomePagesSearchClosesTheTabAtOnce() {
        #expect(FileMenu.closeTab(commandBarOpen: true, tabSelected: true, barInPage: true) == .tab)
        #expect(FileMenu.closeTab(commandBarOpen: true, tabSelected: true, barInPage: false) == .commandBar)
        #expect(FileMenu.closeTab(commandBarOpen: true, tabSelected: false, barInPage: true) == .window)
    }

    @Test func spaceAndFolderLiveElsewhere() {
        // Arc: Spaces ▸ New Space…, Tabs ▸ New Folder….
        #expect(!FileMenu.sections.joined().contains("newSpace"))
        #expect(!FileMenu.sections.joined().contains("newFolder"))
    }
}
