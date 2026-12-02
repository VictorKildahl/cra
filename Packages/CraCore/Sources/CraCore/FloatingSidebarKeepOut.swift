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
    /// Reveal Current Tab (⌃Space) brought it out with the sidebar hidden and the pointer hasn't been over it
    /// since: Arc keeps it out wherever the pointer is (#1094).
    public var revealedByKey = false

    /// How long the sidebar waits for a popup it asked for: as long as ExtensionActions watches for one.
    /// Chrome shows it a moment after the click, while the pointer is still over the closed menu.
    public static let popupWait: TimeInterval = 3

    public init(folderPreviewOpen: Bool = false, siteControlsOpen: Bool = false, addressOpen: Bool = false,
                popupAnchor: CGPoint? = nil, panelFrame: CGRect? = nil, popupAwaitedUntil: Date? = nil,
                revealedByKey: Bool = false) {
        self.folderPreviewOpen = folderPreviewOpen
        self.siteControlsOpen = siteControlsOpen
        self.addressOpen = addressOpen
        self.popupAnchor = popupAnchor
        self.panelFrame = panelFrame
        self.popupAwaitedUntil = popupAwaitedUntil
        self.revealedByKey = revealedByKey
    }

    /// Whether a ⌃Space reveal still holds the sidebar: until the pointer is over its panel, from then on
    /// the pointer decides as for a reveal at the window's edge (#1094).
    public static func revealHolds(_ revealed: Bool, pointer: CGPoint, panelFrame: CGRect?) -> Bool {
        guard revealed else { return false }
        return !(panelFrame?.contains(pointer) ?? false)
    }

    /// Whether the sidebar stays out now. Once a popup is up, where it hangs decides, not the wait: one
    /// hanging from the sidebar keeps it, one under the toolbar (an extension's shortcut) doesn't.
    public func staysOut(now: Date) -> Bool {
        if folderPreviewOpen || siteControlsOpen || addressOpen || revealedByKey { return true }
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
