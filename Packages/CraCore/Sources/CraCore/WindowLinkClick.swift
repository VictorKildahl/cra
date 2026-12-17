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
        /// A new browser window in front, with the link.
        case newWindow
        /// The Peek closes, and the tab under it and the link open in Split View, the link focused. A split at its pane
        /// limit takes no pane (SplitPaneLimit).
        case splitWithTab
        /// A Little Window in front, with the link.
        case littleWindow
    }

    private static let relevant: KeyChord.Modifiers = [.shift, .control, .option, .command]

    /// What the click's keys open from a Peek: ⇧ and ⌥⇧ a new window, where the link loaded in the Peek; ⌥ and ⌥⇧⌘ Split
    /// View with the tab under the Peek, where ⌥ was Chromium's download (WebKit loaded it in the Peek) and ⌥⇧⌘ a tab in
    /// front; ⌥⌘ a Little Window with `littleWindowSwitch` (Settings ▸ Links ▸ "⌥⌘-click opens a Little Window", off in
    /// an incognito window), else Split View, as from a tab, where no hook of the Peek took it. Nil: what the engine
    /// asked for.
    public static func outcome(of url: String, clickModifiers: UInt, clickAge: TimeInterval, in place: Place,
                               littleWindowSwitch: Bool) -> Outcome? {
        guard clickAge >= 0, clickAge <= LinkSplitClick.freshness, isPage(url) else { return nil }
        switch (place, KeyChord.Modifiers(rawValue: clickModifiers).intersection(relevant)) {
        case (.peek, .shift), (.peek, [.option, .shift]): return .newWindow
        case (.peek, .option), (.peek, [.option, .shift, .command]): return isWeb(url) ? .splitWithTab : nil
        case (.peek, [.option, .command]): return !isWeb(url) ? nil : littleWindowSwitch ? .littleWindow : .splitWithTab
        default: return nil
        }
    }

    /// What a link the page asks to open in a tab in front (`newTab`) or a new window (`shiftClick`: Chromium's ⇧- and
    /// ⌥⇧-click, WebKit's ⇧-click) does: the click's keys first, then a new window from a Peek for a new window asked
    /// for, the click's keys unseen. Nil: as before (a Peek's new tab leaves it for a tab, PeekTrigger.leavesPeek; a
    /// Little Window loads it, LittleWindowLinks).
    public static func newTabOrWindow(_ url: String, shiftClick: Bool, newTab: Bool, clickModifiers: UInt,
                                      clickAge: TimeInterval, in place: Place, littleWindowSwitch: Bool) -> Outcome? {
        guard shiftClick || newTab else { return nil }
        if let keys = outcome(of: url, clickModifiers: clickModifiers, clickAge: clickAge, in: place,
                              littleWindowSwitch: littleWindowSwitch) { return keys }
        return shiftClick && place == .peek && isPage(url) ? .newWindow : nil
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
