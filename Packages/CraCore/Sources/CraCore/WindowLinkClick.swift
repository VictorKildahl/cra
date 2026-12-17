import Foundation

/// What a link clicked with held keys does in a Peek or a Little Window, as in Arc 1.178 (measured 16 Dec 2026, #1771).
/// Neither has tabs or a split of its own. Each engine asks the window for a new window, a tab, a split view or a
/// download, Chromium a moment after the click, so the keys are the click's own: the page's last click or Return
/// (`clickModifiers`, AppKit's flags; Caps Lock and Fn don't count) `clickAge` seconds ago (-1: none in this page).
public enum WindowLinkClick {
    /// Where the link is.
    public enum Place: Equatable, Sendable {
        case peek, littleWindow
    }

    /// What the click does, where it isn't what the engine asked for.
    public enum Outcome: Equatable, Sendable {
        /// The link loads in the window's own page.
        case loadsHere
        /// A new browser window in front, with the link.
        case newWindow
        /// The Peek closes, and the tab under it and the link open in Split View, the link focused. A split at its pane
        /// limit takes no pane (SplitPaneLimit).
        case splitWithTab
        /// A Little Window in front, with the link.
        case littleWindow
    }

    private static let relevant: KeyChord.Modifiers = [.shift, .control, .option, .command]

    /// What the click's keys open: ⇧ and ⌥⇧ a new window, where the link loaded in the Peek or the Little Window. From a
    /// Peek, ⌥ and ⌥⇧⌘ Split View with the tab under it, where ⌥ was Chromium's download (WebKit loaded it in the Peek)
    /// and ⌥⇧⌘ a tab in front; ⌥⌘ a Little Window with `littleWindowSwitch` (Settings ▸ Links ▸ "⌥⌘-click opens a Little
    /// Window", off in an incognito window), else Split View, as from a tab, where no hook of the Peek took it. In a
    /// Little Window, ⌥ loads in it, where Chromium downloaded it, and ⌥⌘ opens a second Little Window under the same
    /// switch, else loads in it, where no hook took it on Chromium and WebKit opened one behind. Nil: what the engine
    /// asked for.
    public static func outcome(of url: String, clickModifiers: UInt, clickAge: TimeInterval, in place: Place,
                               littleWindowSwitch: Bool) -> Outcome? {
        guard clickAge >= 0, clickAge <= LinkSplitClick.freshness, isPage(url) else { return nil }
        switch (place, KeyChord.Modifiers(rawValue: clickModifiers).intersection(relevant)) {
        case (_, .shift), (_, [.option, .shift]): return .newWindow
        case (.peek, .option), (.peek, [.option, .shift, .command]): return isWeb(url) ? .splitWithTab : nil
        case (.peek, [.option, .command]): return !isWeb(url) ? nil : littleWindowSwitch ? .littleWindow : .splitWithTab
        case (.littleWindow, .option): return .loadsHere
        case (.littleWindow, [.option, .command]): return littleWindowSwitch && isWeb(url) ? .littleWindow : .loadsHere
        default: return nil
        }
    }

    /// What a link the page asks to open in a tab behind it (⌘-click, middle click) does: a Little Window loads it, as
    /// Arc 1.178's does, where Cra opened another Little Window behind it. Nil: a Peek's goes to a tab behind in its
    /// window, as before.
    public static func tabBehind(_ url: String, in place: Place) -> Outcome? {
        place == .littleWindow && isPage(url) ? .loadsHere : nil
    }

    /// What a link a WebKit page asks to open in a tab in front (⇧⌘- and ⌥⇧⌘-click, a ⇧-middle click) does: a Little
    /// Window loads it, as Arc 1.178's does and as Chromium's tab in front does there (LittleWindowLinks), where WebKit's
    /// opened a second Little Window in front. Nil: a Peek's leaves it for a tab in front, as before.
    public static func tabInFront(_ url: String, in place: Place) -> Outcome? {
        place == .littleWindow && LittleWindowLinks.loadsInWindow(url, shiftClick: false, newTab: true) ? .loadsHere : nil
    }

    /// What a link the page asks to open in a tab in front (`newTab`) or a new window (`shiftClick`: Chromium's ⇧- and
    /// ⌥⇧-click, WebKit's ⇧-click) does: what the click's keys ask, or with the click unseen (none in this page, or too
    /// long ago) a new window for a new window asked for. Nil: as before (a Peek's new tab leaves it for a tab,
    /// PeekTrigger.leavesPeek; a Little Window loads it, LittleWindowLinks).
    public static func newTabOrWindow(_ url: String, shiftClick: Bool, newTab: Bool, clickModifiers: UInt,
                                      clickAge: TimeInterval, in place: Place, littleWindowSwitch: Bool) -> Outcome? {
        guard shiftClick || newTab else { return nil }
        if clickAge >= 0, clickAge <= LinkSplitClick.freshness {
            return outcome(of: url, clickModifiers: clickModifiers, clickAge: clickAge, in: place, littleWindowSwitch: littleWindowSwitch)
        }
        return shiftClick && isPage(url) ? .newWindow : nil
    }

    /// Pages a window can open: a site's address or a file, not another app's address, an about:blank a script fills
    /// in later, or Cra's own scheme.
    private static func isPage(_ url: String) -> Bool {
        guard let scheme = URL(string: url)?.scheme?.lowercased() else { return false }
        return ["http", "https", "file"].contains(scheme)
    }

    /// A site's address, which a split pane opens (a page never opens a local file there, LinkSplitClick).
    private static func isWeb(_ url: String) -> Bool {
        guard let scheme = URL(string: url)?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }
}
