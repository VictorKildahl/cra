import CoreGraphics
import Foundation

/// What keeps the floating sidebar out whatever the pointer does: something it opened that lies beside
/// it, past where the pointer would send it away (FloatingSidebarGeometry.shouldHide). GitHub #531: the
/// Site Control Center (236 pt, centred on the sliders near the sidebar's right edge) and an extension's
/// popup run from it; the sidebar slid away and left them on their own.
public struct FloatingSidebarKeepOut: Equatable {
    /// A folder's preview beside a row.
    public var folderPreviewOpen = false
    /// The Site Control Center, opened from the sidebar's URL field.
    public var siteControlsOpen = false
    /// The sidebar's address being edited: Arc's address panel hanging from it (#691; Arc 1.174.1
    /// keeps the sidebar out under it wherever the pointer goes) or the field edited in place (#692).
    public var addressOpen = false
    /// The point (screen) the extension popup on screen hangs from, nil while none is.
    public var popupAnchor: CGPoint?
    /// The floating sidebar's panel (screen), nil while it has none.
    public var panelFrame: CGRect?
    /// Until when a popup the sidebar asked for is still on its way, nil when none is.
    public var popupAwaitedUntil: Date?
    /// Reveal Current Tab (⌃Space) brought it out with the sidebar hidden, less than `revealHold` ago, and
    /// the pointer hasn't been over it since: Arc keeps it out that long wherever the pointer is (#1094).
    public var revealedByKey = false
    /// A popover hanging from it (Change Space Icon…'s picker, a tab's or a folder's), wider than the sidebar: its far
    /// part lies past where the pointer sends the sidebar away, which took the popover along before a pick (#1487).
    public var popoverOpen = false
    /// A sheet on its browser window (Delete Live Folder's confirmation, a share warning): Arc keeps the sidebar out
    /// under the dim until it is answered, wherever the pointer goes (Arc 1.176, the reporter's capture on #1519).
    public var sheetOpen = false

    /// How long the sidebar waits for a popup it asked for: as long as ExtensionActions watches for one.
    /// Chrome shows it a moment after the click, while the pointer is still over the closed menu.
    public static let popupWait: TimeInterval = 3

    /// How long a ⌃Space reveal holds the sidebar out with the pointer elsewhere. Arc 1.175 (measured 2 Dec
    /// 2026, real keys, pointer over the page): still out 2.48 s after ⌃Space, gone at 3.29 s (#1094).
    public static let revealHold: TimeInterval = 3

    public init(folderPreviewOpen: Bool = false, siteControlsOpen: Bool = false, addressOpen: Bool = false,
                popupAnchor: CGPoint? = nil, panelFrame: CGRect? = nil, popupAwaitedUntil: Date? = nil,
                revealedByKey: Bool = false, popoverOpen: Bool = false, sheetOpen: Bool = false) {
        self.folderPreviewOpen = folderPreviewOpen
        self.siteControlsOpen = siteControlsOpen
        self.addressOpen = addressOpen
        self.popupAnchor = popupAnchor
        self.panelFrame = panelFrame
        self.popupAwaitedUntil = popupAwaitedUntil
        self.revealedByKey = revealedByKey
        self.popoverOpen = popoverOpen
        self.sheetOpen = sheetOpen
    }

    /// Whether a ⌃Space reveal at `since` still holds the sidebar: for `revealHold` while the pointer stays off
    /// its panel. Once the pointer is over it, the pointer decides as for a reveal at the window's edge (#1094).
    public static func revealHolds(since: Date?, now: Date, pointer: CGPoint, panelFrame: CGRect?) -> Bool {
        guard let since, now < since.addingTimeInterval(revealHold) else { return false }
        return !(panelFrame?.contains(pointer) ?? false)
    }

    /// Whether a popover hangs from the sidebar (Change Space Icon…'s picker, #1487): any shown from its own panel, or, with
    /// the sidebar drawn in the browser window, one shown from the window over the sidebar's frame. The window's others
    /// (the toolbar's) aren't the sidebar's.
    public static func popoverHangs(fromPanel: [CGRect], fromWindow: [CGRect], panelFrame: CGRect?) -> Bool {
        if !fromPanel.isEmpty { return true }
        guard let panelFrame else { return false }
        return fromWindow.contains { $0.intersects(panelFrame) }
    }

    /// What ⌃Space does with the sidebar hidden: a press while a ⌃Space reveal has it out slides it back, the
    /// pointer over it or not, as in Arc 1.175 (each press toggles it, 0.3 s to gone); any other press slides it
    /// out (#1094).
    public static func revealPressSlidesBack(revealOut: Bool) -> Bool { revealOut }

    /// What else slides back a sidebar ⌃Space brought out with the sidebar hidden, for as long as it is out:
    /// Esc, and a click anywhere outside it (the click still goes where it was aimed), as in Arc 1.175 (#1094,
    /// the reporter's recording). A sidebar out for any other reason (the pointer at the window's edge) keeps
    /// to the pointer.
    public enum RevealEnd: Equatable {
        case escape
        /// A press at this point (screen).
        case click(CGPoint)
    }

    public static func revealEnds(by end: RevealEnd, openedByKey: Bool, panelFrame: CGRect?) -> Bool {
        guard openedByKey else { return false }
        switch end {
        case .escape: return true
        case .click(let point): return !(panelFrame?.contains(point) ?? false)
        }
    }

    /// Whether the sidebar stays out now. Once a popup is up, where it hangs decides, not the wait: one
    /// hanging from the sidebar keeps it, one under the toolbar (an extension's shortcut) doesn't.
    public func staysOut(now: Date) -> Bool {
        if folderPreviewOpen || siteControlsOpen || addressOpen || revealedByKey || popoverOpen || sheetOpen { return true }
        if let anchor = popupAnchor {
            return panelFrame.map { $0.insetBy(dx: -1, dy: -1).contains(anchor) } ?? false
        }
        return popupAwaitedUntil.map { now < $0 } ?? false
    }

    /// The wait is over once a popup is up: from then on `popupAwaitedUntil` can go.
    public var popupArrived: Bool { popupAnchor != nil }
}

/// Where an extension's popup run from the Site Control Center hangs (its top-right point, screen).
public enum SiteControlsPopupAnchor {
    /// Opened from the sidebar's URL field (toolbar hidden, not from a split pane's bar): under that field,
    /// right edge on the sliders, as a pin in the sidebar's grid hangs it from its own button (#531). nil:
    /// as from the toolbar, under the extension's pinned button or at the page's right end.
    public static func fromSidebar(showToolbar: Bool, openedInPaneBar: Bool, slidersFrame: CGRect?,
                                   urlFieldBottom: CGFloat?) -> CGPoint? {
        guard !showToolbar, !openedInPaneBar, let sliders = slidersFrame, let y = urlFieldBottom else { return nil }
        return CGPoint(x: sliders.maxX, y: y)
    }

    /// The x the popover hangs from, centred on a sliders button: the one it was opened from (`given`), else
    /// the one under the pointer, else the sidebar's own `sliders`. Only with none of them, the pointer's x.
    /// With no button under the pointer (VoiceOver's press, a scripted one) it hung at the pointer's x, off
    /// the window when the pointer was elsewhere, and macOS showed nothing.
    public static func buttonMidX(given: CGRect?, underPointer: CGRect?, sliders: CGRect?, pointerX: CGFloat) -> CGFloat {
        (given ?? underPointer ?? sliders)?.midX ?? pointerX
    }
}
