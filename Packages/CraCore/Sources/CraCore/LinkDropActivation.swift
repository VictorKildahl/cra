import Foundation

/// Whether a link dragged from another app onto a Cra window brings Cra to the front, as Arc decides it (GitHub #1332,
/// neoswallow's comparison on #1296). Cra had it the other way round on both.
public enum LinkDropActivation {
    /// Where the link was let go.
    public enum Target: Equatable, Sendable {
        /// A window that shows no page: the link opens in a new tab there (#1296), and the window comes forward.
        case emptyWindow
        /// A page, which takes the link: Cra stays where it was behind the other app. Chromium focuses the page as it
        /// takes a drop, and with Cra in the background that brought the whole app to the front.
        case page
        /// A page's edge, where the link makes a split (#419): left where it was, as a drop on the page is.
        case split
    }

    /// Whether the drop brings Cra forward. `craIsActive` is whether Cra was the active app when the drag was let go:
    /// a drag inside Cra leaves it in front whatever it is dropped on.
    public static func bringsCraForward(_ target: Target, craIsActive: Bool) -> Bool {
        if craIsActive { return true }
        return target == .emptyWindow
    }

    /// Whether activations are refused while the page takes the drop, so its focus doesn't bring Cra forward.
    public static func refusesActivationWhilePageTakesIt(craIsActive: Bool) -> Bool {
        !bringsCraForward(.page, craIsActive: craIsActive)
    }
}
