import Foundation

/// Where the keys go when the ⌘T / ⌘L bar closes.
public enum CommandBarClosing: Equatable, Sendable {
    /// A pick, Escape or a shortcut closed it: the keys were still the bar's.
    case byBar
    /// The bar's panel lost the keys and that closed it; `to` is the window that holds them now.
    case lostKeys(to: KeyHolder)

    /// The window holding the keys a moment after the bar lost them.
    public enum KeyHolder: Equatable, Sendable {
        /// None: Cra is no longer the active app, or nothing took them yet.
        case none
        /// The bar's own window, a window over it (its Peek) or one inside it (its page).
        case barsWindow
        /// Another Cra window (a second browser window, a Little Window, Settings).
        case otherWindow
    }

    /// Whether the bar closes when its panel loses the keys to `holder`. A click on its window or on
    /// another Cra window closes it. Leaving Cra for another app doesn't (GitHub #551): Arc keeps the
    /// bar open with what was typed and gives it the keys again when Cra comes back.
    public static func closesBar(lostKeysTo holder: KeyHolder) -> Bool {
        holder != .none
    }

    /// What a browser window shows under its open bar: its space, and the tab open in that space (nil for none).
    public struct Shown: Equatable, Sendable {
        public var space: UUID
        public var tab: UUID?

        public init(space: UUID, tab: UUID?) {
            self.space = space
            self.tab = tab
        }
    }

    /// Whether the open bar closes because its window went from showing `before` to `now`: another tab in the same space,
    /// however it came there (a link from another app, the open tab closing), as after a shortcut (#1428). Another
    /// space shows another tab too, and the bar stays open to follow it (#721).
    public static func closesBar(shownBefore before: Shown, now: Shown) -> Bool {
        now.space == before.space && now.tab != before.tab
    }

    /// How long after opening the bar takes the keys back when they go: a page made behind it (⌘Return's
    /// background tab, the page coming up as ⌘T opens) takes them on its own.
    public static let keysGraceAfterOpening: Double = 0.6

    /// Whether the bar's panel, having lost the keys `secondsOpen` after it opened, takes them back
    /// instead of closing. Only while it is opening, and never from a click (GitHub #807): a click
    /// outside the bar closes it whenever it comes, as in Arc.
    public static func takesKeysBack(secondsOpen: Double, byClick: Bool) -> Bool {
        !byClick && secondsOpen < keysGraceAfterOpening
    }

    /// The same, knowing whether Cra is still the active app when the panel would take them. Another app took the
    /// keys (⌘T, then ⌘Tab away within the grace): the panel leaves them there, or what's typed in that app goes
    /// into the bar (zaguiini, GitHub #1427). The bar stays open for when Cra comes back (#551).
    public static func takesKeysBack(secondsOpen: Double, byClick: Bool, craActive: Bool) -> Bool {
        craActive && takesKeysBack(secondsOpen: secondsOpen, byClick: byClick)
    }

    /// What takes the keys when Cra comes back to the front with the bar still open (GitHub #551).
    public enum ComingBack: Equatable, Sendable {
        /// The bar's panel, brought to the front over its window.
        case panel
        /// The home page's search field: the bar drawn in the page has no panel to bring back.
        case pageField
        /// Nothing yet: the bar stays open on its own desktop, while another Cra window is on the one in front.
        case waits
    }

    /// Where the keys go when Cra comes back with the bar open: to its field in the page when the bar is the home page's
    /// own search (its panel was never placed, and brought to the front it showed in the screen's corner), else to its panel.
    public static func keysOnCraBack(barInPage: Bool) -> ComingBack {
        barInPage ? .pageField : .panel
    }

    /// The same, knowing where the bar's window is. With it on a macOS desktop that isn't in front and another Cra window
    /// here, the bar waits: its panel taking the keys took the user to its desktop, and a link from another app, which
    /// brings Cra forward first, opened there (GitHub #1930). It has them again once its window shows or takes the keys.
    public static func keysOnCraBack(barInPage: Bool, barsWindowShowsOrHasKeys: Bool, otherWindowShows: Bool) -> ComingBack {
        if !barInPage, !barsWindowShowsOrHasKeys, otherWindowShows { return .waits }
        return keysOnCraBack(barInPage: barInPage)
    }

    /// True when the bar's window takes the keys back and focuses its page. Never from another
    /// window that took them (GitHub #429): Arc leaves them where the click put them.
    public var barsWindowTakesKeys: Bool {
        self != .lostKeys(to: .otherWindow)
    }
}
