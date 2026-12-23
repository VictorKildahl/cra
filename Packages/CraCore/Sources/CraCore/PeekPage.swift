import Foundation

/// Where a Peek's page comes from (GitHub #1545).
public enum PeekPage {
    /// A clicked target=_blank link (`newTab`): the engine makes its page, which a Peek then hosts as it hosts a pop-up
    /// (`PeekTrigger.popUpPeeks`, the same decision), rather than the Peek loading the address afresh. The engine's page is asked
    /// for as the click asked: with the clicked page as its referrer. Reddit's picture host answers a picture asked for
    /// without one with the comment it's in, so a pinned Reddit tab's comment picture peeked that comment again
    /// (GitHub #1545). A Shift-click's Peek still loads afresh, and so does WebKit's link, which becomes a tab when the
    /// Peek doesn't take it.
    public static func engineMakes(newTab: Bool, shiftClick: Bool, webKit: Bool) -> Bool {
        newTab && !shiftClick && !webKit
    }

    /// Whether the Peek's page starts with a copy of what the clicked page kept for its tab (sessionStorage): its link
    /// would have loaded in that tab, and the Peek takes its place. A site that leaves a note in the tab before it sends
    /// it to a sign-in page finds the note when the sign-in comes back (A Better Routeplanner, GitHub #2322: a pinned
    /// tab's sign-in came back signed out). A link that asks for a page of its own (Shift-click, target=_blank) starts
    /// with none, as in Chrome, and WebKit's pages can't share theirs.
    public static func startsWithTheTabsSession(newTab: Bool, shiftClick: Bool, webKit: Bool) -> Bool {
        !newTab && !shiftClick && !webKit
    }

    private static let relevant: KeyChord.Modifiers = [.shift, .control, .option, .command]

    /// Whether the page the engine made in front of the page is the tab a ⇧⌘-click asked for, never a Peek: the page's last
    /// click had ⇧⌘ (`clickModifiers`, AppKit's flags; Caps Lock and Fn don't count) `clickAge` seconds ago (-1: none in
    /// this page). Arc 1.178 opens such a link as a Today tab in front from a pinned tab too, to the same host or another
    /// (measured 16 Dec 2026, #1771); Cra put it in a Peek on a Chromium page, as a pinned tab's target=_blank link
    /// (`popUpPeeks`), and in a tab on a WebKit page.
    public static func clickAsksForTab(clickModifiers: UInt, clickAge: TimeInterval) -> Bool {
        KeyChord.Modifiers(rawValue: clickModifiers).intersection(relevant) == [.shift, .command]
            && clickAge >= 0 && clickAge <= LinkSplitClick.freshness
    }
}
