import Foundation

/// A shortcut pressed while the command bar is open (#1428, zaguiini). Arc closes the bar when the focus moves
/// somewhere else, as a click outside it does in Cra (#807): ⌘Y opening History in a new tab, ⌘1 or ⌃Tab switching
/// tabs. A space switch isn't one: the open bar follows it and lists that space's tabs (#721). Cra ran the shortcut and left the bar over the new page. A shortcut that works in the bar
/// (⌘C, ⌘V, ⌘A, ⌘Z) leaves the window's tab alone and keeps the bar; ⌘W has its own rule (FileMenu, #497), and a
/// shortcut that gives another window the keys is the bar panel's (#551).
public enum CommandBarShortcut {
    /// Whether the bar closes after a shortcut ran: it was open before and still is, and the window's open tab
    /// (`tabBefore`, `tabAfter`; nil for none) is another one now.
    public static func closesBar(openBefore: Bool, openAfter: Bool, tabBefore: UUID?, tabAfter: UUID?) -> Bool {
        openBefore && openAfter && tabBefore != tabAfter
    }

    /// The same, knowing whether the shortcut moved the window to another space (⌃2, ⌘⌥→). Then the bar stays open
    /// and follows the space, as Arc's does (#721): its tab list becomes that space's. #1428's rule closed it on 8 Dec,
    /// and command-bar-follows-space failed.
    public static func closesBar(openBefore: Bool, openAfter: Bool, tabBefore: UUID?, tabAfter: UUID?,
                                 spaceChanged: Bool) -> Bool {
        !spaceChanged && closesBar(openBefore: openBefore, openAfter: openAfter, tabBefore: tabBefore, tabAfter: tabAfter)
    }
}
