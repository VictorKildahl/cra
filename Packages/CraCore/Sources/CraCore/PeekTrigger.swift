import Foundation

/// Which clicked links open Arc's Peek (Settings ▸ Tabs ▸ Links) instead of loading where they are.
///
/// Arc 1.171, offline Arc with both Links settings on (`modalEnabled`, `shiftClickModalEntryPointEnabled`),
/// HID clicks in a pinned tab (4 Nov 2026): a link to another host peeked, plain or target=_blank; a
/// same-host link loaded in the tab, but the same link with target=_blank peeked, and so did
/// window.open; a ⌘-click opened a background tab. A Shift-click peeked from any tab. A plain click inside
/// the Peek loads in it; a click with held keys there goes where WindowLinkClick says (Arc 1.178, #1771).
public enum PeekTrigger {
    /// `newTab`: the page asked for a new tab (target=_blank, window.open without features).
    /// `fromPinned`: a pinned tab or favorite.
    public static func opens(_ url: String, from page: String, shiftClick: Bool, newTab: Bool, fromPinned: Bool,
                             settings: AppSettings) -> Bool {
        guard SiteKey.site(of: url) != nil else { return false }
        if shiftClick { return settings.peekOnShiftClick }
        // Another host, not another site: Arc peeks from pin.lvh.me to away.lvh.me (GitHub #139).
        return settings.peekLinksToOtherSites && (settings.peekInEveryTab || fromPinned)
            && (newTab || PinnedNavigation.linkLeavesHost(url, from: page))
    }

    /// Whether a link clicked on a page on Safari's engine is put to the delegate's
    /// `browser(_:opensPeekForURL:shiftClick:newTab:)` before it loads, which decides: any link in the top frame
    /// (`mainFrame`), and a ⇧- or ⌥⇧-clicked web address (`shiftClick`, LinkPreview.isWebAddress) in a frame below it, as
    /// Arc 1.178 peeks that click in a frame as in its tab (measured 16 Dec 2026, #1771). WebKit loaded it in the frame.
    /// A frame's plain click loads there, as in Arc, and so does its ⇧-click on a data:, blob: or about: link, which no
    /// Peek takes: a Peek or a Little Window would load it in the whole window. So Chromium's pages ask: a plain click
    /// from the top frame only (CraNavigationThrottle), a ⇧-click, Chrome's new window, from any frame.
    public static func webKitAsks(_ url: String, mainFrame: Bool, shiftClick: Bool) -> Bool {
        mainFrame || shiftClick && LinkPreview.isWebAddress(url)
    }

    /// Whether a ⇧-click on a page on Safari's engine that no Peek took (Shift-click Peek off) opens its link in a tab in
    /// front, Chrome's new window, rather than loading it where it is: only from the top frame. A frame's loads in the
    /// frame, as before #1771 (peek-shift-click-frame-webkit-off).
    public static func webKitOpensTabInFront(mainFrame: Bool, shiftClick: Bool) -> Bool {
        mainFrame && shiftClick
    }

    /// A page's pop-up from its tab: a sign-in window window.open made with features (Colab's Mount Drive asks Google
    /// so, GitHub #1371), which comes to Cra as a new page that keeps its opener. From a pinned tab or favorite it
    /// peeks as the tab's new-tab links do, the Peek's page being that pop-up, so the sign-in still answers the page
    /// that asked. Not a page opened behind (a middle click), not one the blocked pop-ups button opens (Open All
    /// lines them up as tabs, #357), and not an about:blank a script fills in later (`opens` wants a site).
    public static func popUpPeeks(_ url: String, from page: String, inBackground: Bool, reopenedFromBlocked: Bool,
                                  fromPinned: Bool, settings: AppSettings) -> Bool {
        guard !inBackground, !reopenedFromBlocked else { return false }
        return opens(url, from: page, shiftClick: false, newTab: true, fromPinned: fromPinned, settings: settings)
    }

    /// A link clicked inside the Peek that asks for a new tab (target=_blank, window.open without
    /// features) leaves the Peek: Arc 1.171 (6 Nov 2026, GitHub #202) took the Peek away and opened
    /// the page as a selected Today tab in the space, below the tab the Peek came from, with no
    /// second Little Arc. The Peek waits on its tab for the next link (PeekPresence, #242). A
    /// Shift-click isn't this one's: WindowLinkClick opens it in a new window (Arc 1.178, #1771). Only pages a tab can show: an
    /// about:blank a script fills in later needs its opener, so it stays a popup.
    public static func leavesPeek(_ url: String, shiftClick: Bool, newTab: Bool) -> Bool {
        guard newTab, !shiftClick, let scheme = URL(string: url)?.scheme?.lowercased() else { return false }
        return ["http", "https", "file"].contains(scheme)
    }
}
