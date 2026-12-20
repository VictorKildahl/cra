import Foundation

/// Who has the keyboard while the find bar is drawn in the browser window, as Arc's is (CRA_FLAGS=sidebar=window, #1927).
/// In a window of its own the bar kept the keys whatever the page did. In the page's window the page can take them: Chromium
/// gives a new page's view the keys as it replaces the last one's, and the next letter went to the page.
public enum FindBarKeys {
    /// Whether the bar keeps the keys when a page takes them. Only a press takes them from the bar, and only its
    /// own page is held back: a Peek opening over it, or the page under a Peek's bar, is another window's business.
    public static func barKeeps(fromItsOwnPage: Bool, onPress: Bool) -> Bool { fromItsOwnPage && !onPress }

    /// Whether Tab leaves the field: to the bar's buttons when macOS's keyboard navigation reaches them, never on into the
    /// window around the bar, which a bar in its own window had none of.
    public static func tabLeavesField(buttonTakesKeys: Bool) -> Bool { buttonTakesKeys }
}
