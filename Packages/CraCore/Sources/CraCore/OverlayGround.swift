/// What an overlay's frosted material blurs (#2286): the command bar and a folder's preview are a panel's content, in a
/// window of their own or drawn in the browser window (#1927, the default since 20 Dec 2026). In a window of their own the
/// browser window, page and all, is behind them, so the material blurs what is behind its window. Drawn in the browser
/// window, behind that window is the desktop: the bar took the wallpaper's colour, not the page's, so there it blurs
/// what the browser window draws under it, as Arc's command bar does.
public enum OverlayGround: String, Sendable, Equatable {
    /// NSVisualEffectView.BlendingMode.behindWindow.
    case behindWindow = "behind"
    /// NSVisualEffectView.BlendingMode.withinWindow.
    case withinWindow = "within"

    public static func material(drawnInWindow: Bool) -> OverlayGround { drawnInWindow ? .withinWindow : .behindWindow }
}
