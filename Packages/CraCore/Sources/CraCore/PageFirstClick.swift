/// Whether the click that brings Cra forward from behind another app also reaches the page under it (AppKit's
/// `acceptsFirstMouse`, asked of the page's view when its window isn't key).
///
/// Arc's doesn't: measured on Arc 1.174.3 (30 Nov 2026) with Finder in front, one click on a link in an Arc page
/// brought Arc forward and the page heard nothing (no pointerdown, mousedown, mouseup or click, no navigation); the
/// next click opened the link. Cra's page view said yes, because Chromium's does while a DevTools session is attached,
/// and every Cra page has one: a click meant to bring Cra forward pressed a link or a button (#947).
///
/// macOS makes Cra active before AppKit hands it that click, so "is Cra active" alone can't tell it apart: the click
/// that brought Cra forward is the one made no later than the moment Cra became active (`activatedAt`, both on the
/// system's uptime clock, as NSEvent.timestamp is). Inside Cra (another Cra window in front, or the sidebar focused
/// and the page in its docked window) Chromium's own answer stands, so a click on the page right after one on the
/// sidebar still reaches it.
public enum PageFirstClick {
    /// A click this soon after Cra became active still counts as the one that brought it forward: the window server
    /// stamps the click, then activates Cra, and AppKit hands the click over after.
    public static let activationSlack = 0.05

    /// Whether a click is the one that brought Cra forward from behind another app: Cra isn't active yet, or the click
    /// was made no later than the moment it became active. A sidebar row ignores it, as Arc's do (#1015): measured on
    /// Arc 1.17x (offline copy, real clicks, 30 Nov 2026) with Finder in front, a click on a sidebar tab brought Arc
    /// forward and left the open tab as it was, 6 times out of 6; the next click switched.
    public static func broughtCraForward(craIsActive: Bool, clickedAt: Double, activatedAt: Double?) -> Bool {
        guard craIsActive else { return true }
        if let activatedAt, clickedAt <= activatedAt + activationSlack { return true }
        return false
    }

    /// `clickedAt`: the click's time (nil when asked without an event). `activatedAt`: when Cra last became active.
    public static func reachesPage(craIsActive: Bool, clickedAt: Double?, activatedAt: Double?, chromiumAnswer: Bool) -> Bool {
        guard craIsActive else { return false }
        if let clickedAt, let activatedAt, clickedAt <= activatedAt + activationSlack { return false }
        return chromiumAnswer
    }
}
