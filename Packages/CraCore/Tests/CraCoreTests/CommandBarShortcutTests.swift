import CraCore
import Foundation
import Testing

/// A shortcut with the command bar open: it closes the bar when it moved the window to another tab (#1428).
struct CommandBarShortcutTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1428"))
    func aShortcutThatMovesToAnotherTabClosesTheBar() {
        let a = UUID(), b = UUID()
        // ⌘Y: History in a new tab; ⌃Tab: the next tab; the first tab of an empty window.
        #expect(CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: a, tabAfter: b))
        #expect(CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: nil, tabAfter: b))
        // A space with no tab open.
        #expect(CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: a, tabAfter: nil))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1428"))
    func aShortcutThatWorksInTheBarKeepsIt() {
        let a = UUID(), b = UUID()
        // ⌘C, ⌘V, ⌘A, ⌘Z: the same tab.
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: a, tabAfter: a))
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: nil, tabAfter: nil))
        // The bar closed itself (⌘W, a row picked), or wasn't open: nothing more to close.
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: false, tabBefore: a, tabAfter: b))
        #expect(!CommandBarShortcut.closesBar(openBefore: false, openAfter: true, tabBefore: a, tabAfter: b))
        #expect(!CommandBarShortcut.closesBar(openBefore: false, openAfter: false, tabBefore: a, tabAfter: b))
    }

    /// A space switch under the open bar keeps it open: it follows the space and lists that space's tabs, as in Arc
    /// (#721). #1428's rule (another tab after the shortcut) closed it, since the other space shows another tab.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/721"))
    func aSpaceSwitchKeepsTheBarOpenToFollowIt() {
        let home = UUID(), work = UUID()
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: home, tabAfter: work, spaceChanged: true))
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: home, tabAfter: nil, spaceChanged: true))
        #expect(CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: home, tabAfter: work, spaceChanged: false))
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: home, tabAfter: home, spaceChanged: false))
    }

    /// Add Split View with the bar open makes a new pane and opens the bar for it: the bar is the command's own and
    /// stays, so the address typed next opens in the new pane (#1417's split-swap-panes failed on main, 9 Dec). A
    /// command that didn't open the bar and moved to another tab still closes it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1417"))
    func aCommandThatOpensTheBarForItsNewTabKeepsIt() {
        let a = UUID(), b = UUID()
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: a, tabAfter: b,
                                              spaceChanged: false, openedBar: true))
        #expect(CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: a, tabAfter: b,
                                             spaceChanged: false, openedBar: false))
        #expect(!CommandBarShortcut.closesBar(openBefore: true, openAfter: true, tabBefore: a, tabAfter: b,
                                              spaceChanged: true, openedBar: false))
    }

    /// ⌃Tab with the bar open closes it at once, as Arc's does (#1759): the switcher's tab comes only when ⌃ is let go.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1759"))
    func theTabSwitchersShortcutsCloseTheBarAtOnce() {
        for id in ["recentTab", "recentTabBackward", "recentTabAllSpaces", "recentTabAllSpacesBackward"] {
            #expect(CommandBarShortcut.closesBarAtOnce(action: id, openBefore: true))
            #expect(!CommandBarShortcut.closesBarAtOnce(action: id, openBefore: false))
        }
        // The rest wait to see whether the window is on another tab after them (#1428), or keep the bar (⌘C).
        for id in ["nextTab", "viewArchive", "copyURL", "nextSpace", "addSplitView"] {
            #expect(!CommandBarShortcut.closesBarAtOnce(action: id, openBefore: true))
        }
    }

    /// ⌘T with the ⌘T bar open over the page closes it, as Arc 1.178.2's second ⌘T does (#2010). Cra opened it again.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2010"))
    func aSecondCommandTClosesTheBar() {
        #expect(CommandBarShortcut.newTabClosesBar(openMode: .newTab, overPage: true))
    }

    /// Everything else ⌘T does stays as it was: it opens the bar when none is open, over a ⌘L bar it opens the ⌘T one
    /// (not measured in Arc), and a bar that isn't Arc's bar over the page keeps it: the home page's search with New tab
    /// opens ▸ Home Page (Dia's New Tab, where ⌘T is the page's), and the bar typing in the sidebar opened.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2010"))
    func commandTOtherwiseOpensTheBar() {
        #expect(!CommandBarShortcut.newTabClosesBar(openMode: nil, overPage: true))
        #expect(!CommandBarShortcut.newTabClosesBar(openMode: nil, overPage: false))
        #expect(!CommandBarShortcut.newTabClosesBar(openMode: .editURL, overPage: true))
        #expect(!CommandBarShortcut.newTabClosesBar(openMode: .newTab, overPage: false))
        #expect(!CommandBarShortcut.newTabClosesBar(openMode: .editURL, overPage: false))
    }
}
