import CraCore
import Foundation
import Testing

struct SidebarRowPressTests {
    @Test func tabsSplitsNewTabAndFavoritesPushIn() {
        #expect(SidebarRowPress.pushesIn(.tab, clickCount: 1))
        #expect(SidebarRowPress.pushesIn(.split, clickCount: 1))
        #expect(SidebarRowPress.pushesIn(.newTab, clickCount: 1))
        #expect(SidebarRowPress.pushesIn(.favorite, clickCount: 1))
        #expect(!SidebarRowPress.pushesIn(.other, clickCount: 1))
    }

    @Test func secondPressOfADoubleClick() {
        #expect(!SidebarRowPress.pushesIn(.tab, clickCount: 2))
        #expect(!SidebarRowPress.pushesIn(.split, clickCount: 2))
        #expect(SidebarRowPress.pushesIn(.newTab, clickCount: 2))
        #expect(SidebarRowPress.pushesIn(.favorite, clickCount: 2))
        #expect(!SidebarRowPress.pushesIn(.other, clickCount: 2))
    }

    @Test func depth() {
        #expect(SidebarRowPress.scale(.tab) == 0.992)
        #expect(SidebarRowPress.scale(.newTab) == 0.992)
        #expect(SidebarRowPress.scale(.favorite) == 0.99)
    }

    @Test func arcsSpring() {
        #expect(abs(SidebarRowPress.stiffness - 986.96) < 0.01)
        #expect(abs(SidebarRowPress.damping - 31.416) < 0.001)
    }

    /// Arc switches a tab on the press (live Arc 1.173.1, 12 Nov 2026); picks and renames wait for the release.
    @Test func tabsSwitchOnThePress() {
        #expect(SidebarRowPress.selectsOnPress(.tab, clickCount: 1, modified: false))
        #expect(!SidebarRowPress.selectsOnPress(.tab, clickCount: 2, modified: false), "a double-click's second press renames on release")
        #expect(!SidebarRowPress.selectsOnPress(.tab, clickCount: 1, modified: true), "⌘ or ⇧ picks on release, as Arc's ⌘-press")
        #expect(!SidebarRowPress.selectsOnPress(.favorite, clickCount: 1, modified: false))
        #expect(!SidebarRowPress.selectsOnPress(.split, clickCount: 1, modified: false))
    }

    /// A press on one of several picked tabs waits for the release, so a drag from it moves every pick, as in Arc.
    @Test func pressOnAPickWaitsForTheRelease() {
        #expect(!SidebarRowPress.selectsOnPress(.tab, clickCount: 1, modified: false, inPicks: true))
        #expect(SidebarRowPress.selectsOnPress(.tab, clickCount: 1, modified: false, inPicks: false))
    }

    /// With a split on screen, a press on a tab outside it waits for the release (Victor, 8 Dec 2026): the split stays
    /// while a drag from the tab aims at a place in it, and a click still opens the tab. A pane's own row switches on the press.
    @Test func pressOutsideTheShownSplitWaitsForTheRelease() {
        #expect(!SidebarRowPress.selectsOnPress(.tab, clickCount: 1, modified: false, outsideShownSplit: true))
        #expect(SidebarRowPress.selectsOnPress(.tab, clickCount: 1, modified: false, outsideShownSplit: false))
        #expect(SidebarRowPress.tabClick(command: false, shift: false, option: false, clickCount: 1, isOpen: false, canSplit: true) == .select,
                "the release opens it")
    }

    /// ⌥⌘ on a tab opens a copy of its page in a Little Window, as in Arc; Cra only picked the row.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2161"))
    func optionCommandClickOpensALittleWindow() {
        func opens(_ keys: KeyChord.Modifiers, hasPage: Bool = true) -> Bool {
            SidebarRowPress.opensLittleWindow(modifiers: keys.rawValue, hasPage: hasPage)
        }
        #expect(opens([.option, .command]))
        // Caps Lock (bit 16) and Fn (bit 23) don't count.
        #expect(opens(KeyChord.Modifiers(rawValue: KeyChord.Modifiers([.option, .command]).rawValue | 1 << 16 | 1 << 23)))
        #expect(!opens(.command), "⌘ alone picks")
        #expect(!opens(.option), "⌥ alone splits")
        #expect(!opens([.option, .command, .shift]))
        #expect(!opens([.option, .command, .control]))
        #expect(!opens([.option, .command], hasPage: false), "nothing to copy")    }

    /// ⌥-click on another tab opens it in Split View with the open one, as in Arc (reported on X, 27 Nov 2026).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/922")) func optionClickOnAnotherTabSplitsIt() {
        func click(command: Bool = false, shift: Bool = false, option: Bool = false, count: Int = 1, open: Bool = false, canSplit: Bool = true) -> SidebarRowPress.TabClick {
            SidebarRowPress.tabClick(command: command, shift: shift, option: option, clickCount: count, isOpen: open, canSplit: canSplit)
        }
        #expect(click(option: true) == .openInSplit)
        #expect(click(option: true, open: true) == .select, "the open tab has nothing to split with")
        #expect(click(option: true, canSplit: false) == .select, "no open tab with a page in this space: a plain click")
        #expect(click(option: true, count: 2) == .rename)
        // ⌥⌘ is answered before tabClick: it opens the page in a Little Window, as Arc 1.178.2 does (#2161, Victor 20 Dec
        // 2026), where it used to pick the row.
        #expect(SidebarRowPress.opensLittleWindow(modifiers: KeyChord.Modifiers([.option, .command]).rawValue, hasPage: true))
        #expect(click(shift: true) == .pick(range: true))
        #expect(click() == .select)
        #expect(click(count: 2) == .rename)
    }
}
