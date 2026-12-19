/// Whether a mouse press on a page opens its context menu and must first make that page Chromium's active tab
/// (GitHub #1979).
///
/// Every page in a profile shares one hidden Chrome Browser (`PageHost`) and its `TabStripModel`. Chromium's
/// context-menu Reload (`IDC_RELOAD`, and its enabled check `IsReloadEnabled` → `chrome::CanReload(GetBrowser())`)
/// acts on the tab strip's active tab rather than the right-clicked page, while Back and Forward act on the page
/// itself. On macOS, a right-click does not make a non-key window key and does not make Chromium's view first
/// responder, so right-clicking a Little Window on another monitor (or another browser window, or an unfocused split
/// pane) left the main window's tab active in Chrome and reloaded it instead.
public enum PageContextMenuActivation {
    public enum Button: Equatable, Sendable {
        case left, right, other
    }

    /// Whether a press is a context-menu gesture (right-click, or Control-left-click as macOS and Chromium treat it).
    public static func isContextMenuPress(button: Button, controlHeld: Bool) -> Bool {
        switch button {
        case .right: true
        case .left: controlHeld
        case .other: false
        }
    }

    /// Whether the press should focus and activate the page under it before AppKit delivers the event to Chromium.
    ///
    /// - Parameters:
    ///   - button: which mouse button went down.
    ///   - controlHeld: whether Control was held (Control-click opens the context menu on macOS).
    ///   - broughtCraForward: whether this click brought Cra forward from behind another app (`PageFirstClick`).
    ///     A right-click still opens the context menu from behind another app; a Control-left-click does not reach
    ///     the page while `PageFirstClick` absorbs the activating click (#947).
    ///   - hitsPage: whether the press landed inside a visible page's view (not a toolbar, sidebar or DevTools).
    ///   - windowCanBecomeKey: whether the window may take key focus (false for a parked Peek).
    public static func activatesPage(button: Button, controlHeld: Bool, broughtCraForward: Bool,
                                     hitsPage: Bool, windowCanBecomeKey: Bool) -> Bool {
        guard hitsPage, windowCanBecomeKey, isContextMenuPress(button: button, controlHeld: controlHeld) else {
            return false
        }
        if button == .left, broughtCraForward { return false }
        return true
    }
}
