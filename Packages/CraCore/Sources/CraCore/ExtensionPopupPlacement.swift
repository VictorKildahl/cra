import CoreGraphics
import Foundation

/// How long Cra watches for an extension popup's window to frame it under its button (ExtensionActions,
/// Arc's BrowserExtensionWindow). Chrome shows a popup only once its page has loaded, and until Cra finds that
/// window it isn't framed: found too late, it stays where Chrome put it, under a toolbar nobody sees.
public enum ExtensionPopupPlacement {
    /// No popup page yet: an action without a popup (chrome.action.onClicked) never shows one, so Cra stops
    /// looking soon, and a popup from another extension's shortcut can be placed again.
    public static let withoutPage: TimeInterval = 3
    /// A popup page that is still loading: 1Password's, opened by chrome.action.openPopup() as its app unlocks,
    /// loads the vault it just unlocked first, and showed after the 3 s were up. 1Password waits 30 s for the unlock.
    public static let whilePageLoads: TimeInterval = 30

    /// Whether to keep looking `elapsed` seconds after the action ran or the popup's page appeared. `pageLoading`:
    /// a page for the popup exists, not shown yet and not closed.
    public static func keepsLooking(elapsed: TimeInterval, pageLoading: Bool) -> Bool {
        elapsed < (pageLoading ? whilePageLoads : withoutPage)
    }

    /// Whether the browser window `frame` (screen points) is the one a popup's `anchor` hangs from, its edges
    /// included. The anchor is the page card's top right; in full screen with the sidebar and the toolbar hidden the
    /// card reaches the window's top edge, which `CGRect.contains` leaves out, and the popup was never framed (#1582).
    public static func window(_ frame: CGRect, holds anchor: CGPoint) -> Bool {
        anchor.x >= frame.minX && anchor.x <= frame.maxX && anchor.y >= frame.minY && anchor.y <= frame.maxY
    }
}
