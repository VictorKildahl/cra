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

    /// Settings ▸ Tabs ▸ "Switch tabs from behind other apps" (`AppSettings.switchTabsFromBehind`, #1015), Cra's own and
    /// off by default: the click on a sidebar row that brings Cra forward opens the row too. A row that doesn't take the
    /// first mouse only hears that click when macOS made Cra active before handing it over, so on, the row takes it.
    public static func sidebarRowTakesFirstMouse(switchFromBehind: Bool) -> Bool {
        sidebarRowTakesFirstMouse(switchFromBehind: switchFromBehind, broughtCraForward: true)
    }

    /// Whether a sidebar row or favorite takes the click on a browser window that isn't key. A click inside Cra, while a
    /// Peek, a Little Window or another of its windows has the keys, is an ordinary one and opens the row, as in Arc,
    /// where the rows stay in reach of a Peek (#242). Answering no to it, the first click only made the window key
    /// (#1124). The click that brings Cra forward takes it only with "Switch tabs from behind other apps" on (#1015).
    public static func sidebarRowTakesFirstMouse(switchFromBehind: Bool, broughtCraForward: Bool) -> Bool {
        switchFromBehind || !broughtCraForward
    }

    /// Whether a sidebar row acts on a click: always while Cra was already in front; the click that brought it forward
    /// only with "Switch tabs from behind other apps" on (#1015), otherwise only Arc's coming forward.
    public static func sidebarRowTakesClick(broughtCraForward: Bool, switchFromBehind: Bool) -> Bool {
        !broughtCraForward || switchFromBehind
    }

    /// A click on the floating sidebar (the sidebar slid out over a hidden one) while another app is in front (#1070). Its
    /// panel never makes Cra active on its own, so that click switched the tab and left the other app in front, with the
    /// setting off and on. It goes as on the docked sidebar: Cra comes forward, and the row opens only with "Switch tabs
    /// from behind other apps" on. With Cra in front it is an ordinary click.
    public static func floatingSidebarClick(craIsActive: Bool, switchFromBehind: Bool) -> (bringsCraForward: Bool, rowTakesClick: Bool) {
        craIsActive ? (false, true) : (true, switchFromBehind)
    }

    /// `clickedAt`: the click's time (nil when asked without an event). `activatedAt`: when Cra last became active.
    public static func reachesPage(craIsActive: Bool, clickedAt: Double?, activatedAt: Double?, chromiumAnswer: Bool) -> Bool {
        guard craIsActive else { return false }
        if let clickedAt, let activatedAt, clickedAt <= activatedAt + activationSlack { return false }
        return chromiumAnswer
    }
}
