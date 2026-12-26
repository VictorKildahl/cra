import Foundation

/// The menu bar's File menu, row for row as Arc 1.172.1 has it (read over Accessibility and
/// captured with and without a tab selected, 9 Nov 2026, GitHub #279). Rows are key-action
/// identifiers; a separator goes between sections.
///
///     New Tab…, New Window, Blank Window, New Incognito Window, New Little Arc Window,
///     Restore Last Closed Tab
///     ──
///     Open Command Bar
///     ──
///     New Profile, New Easel
///     ──
///     Close Window, Close Tab (only while a tab is selected)
///     ──
///     Share…, Capture…, Capture Full Page, Capture in Portrait Mode, Save Page As, Print
///
/// Cra adds Install Page as App… after Save Page As (Discussion #470; Victor asked for it in the menu, 4 Dec 2026).
/// Arc had no such row; Chrome keeps it beside Save Page As in its "Cast, save and share" menu.
///
/// Close Group, after Close Tab, is Cra's own too: only while Open folders on cards is on (TabGroupEdits.cardsActions), so
/// the menu is Arc's with cards off.
///
/// Arc also carries New Note, Archive Tab and Send to Dia as hidden rows; they never show, so
/// Cra leaves them out. Arc keeps New Space… in the Spaces menu and New Folder… in Tabs.
public enum FileMenu {
    public static let sections: [[String]] = [
        ["newTab", "newWindow", "newBlankWindow", "newIncognitoWindow", "newLittleWindow", "reopenClosedTab"],
        ["editURL"],
        ["newProfile", "newEasel"],
        ["closeWindow", "closeTab", "closeGroup"],
        ["share", "capturePage", "captureFullPage", "capturePortrait", "savePageAs", "installApp", "print"],
    ]

    /// Whether a row shows. Arc hides Close Tab while no tab is selected (its window shows the
    /// command bar over an empty page); ⌘W still closes the window then. Close Group shows only on cards.
    public static func shows(_ id: String, tabSelected: Bool, cards: Bool) -> Bool {
        id == "closeTab" ? tabSelected : TabGroupEdits.offers(action: id, cards: cards)
    }

    /// What ⌘W (Close Tab, Arc's "Close current tab or window") closes.
    public enum CloseTarget: String, Equatable, Sendable {
        case commandBar, tab, window
        /// A locked space (Discussion #929) has no tab in sight to close, and the window isn't what was meant.
        case nothing
    }

    /// What ⌘W closes, what is in front first. With a tab selected the command bar goes as Escape does
    /// and the tab stays (#497); then the tab. A window with no tab closes as a whole, the bar over it or
    /// not, as Arc's new windows do at once (#644): Close Tab is hidden there, so ⌘W is the window's. On the home
    /// page the bar is the page's own search field (`barInPage`), part of the tab, so the tab goes at once.
    public static func closeTab(commandBarOpen: Bool, tabSelected: Bool, barInPage: Bool = false, spaceLocked: Bool = false) -> CloseTarget {
        if spaceLocked { return commandBarOpen ? .commandBar : .nothing }
        guard tabSelected else { return .window }
        return commandBarOpen && !barInPage ? .commandBar : .tab
    }

    /// The rows that show, in sections, as the menu draws them.
    public static func shown(tabSelected: Bool, cards: Bool = false) -> [[String]] {
        sections.map { $0.filter { shows($0, tabSelected: tabSelected, cards: cards) } }.filter { !$0.isEmpty }
    }
}
