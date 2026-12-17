import Foundation

/// Where a link clicked in a Little Window opens when it asks for somewhere other than its page.
///
/// A Little Window has no tabs, and every link that asked for a new tab (target=_blank, a page's
/// window.open without features) opened one more Little Window; browsing a site that opens its links
/// that way left a pile of them (#599). Little Arc keeps you in its window until you move the page with
/// ⌘O. Not checked against live Arc: a target=_blank link clicked in Little Arc. A Shift-clicked link to a
/// page, which docs/arc-reverse-engineering.md had Arc 1.171 load in the Little Arc (4 Nov 2026), opens a
/// new window in Arc 1.178 (16 Dec 2026, #1771): WindowLinkClick takes it before this is asked.
public enum LittleWindowLinks {
    /// `shiftClick`: Chrome's new-window click, which loads here what WindowLinkClick leaves; `newTab`: the page asked for a
    /// new tab in front. Of those, only pages a window can load in place: an about:blank a script fills
    /// in later needs its opener, so it stays a pop-up of its own, as a sign-in window (window.open with
    /// features) does. So does any page window.open made that its opener keeps (`keepsOpener`): Dropbox's
    /// Print opens its print page so and prints it, and loading it here replaced Dropbox's own page, with
    /// nothing printed (#1335). A ⌘-click (a background tab) never comes here: it loads in the window too
    /// (WindowLinkClick.tabBehind, #1771).
    public static func loadsInWindow(_ url: String, shiftClick: Bool, newTab: Bool, keepsOpener: Bool = false) -> Bool {
        if shiftClick { return true }
        guard newTab, !keepsOpener, let scheme = URL(string: url)?.scheme?.lowercased() else { return false }
        return ["http", "https", "file"].contains(scheme)
    }
}
