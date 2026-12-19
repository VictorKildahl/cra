import Foundation

/// Whether another window covers the hidden sidebar's edge strip (GitHub #82: a covered edge brings nothing out),
/// seen through the Dock's bar (GitHub #1528). With the Dock hidden on the sidebar's side, the pointer pushed to
/// the screen's edge brings the Dock up over the strip; Arc's sidebar still comes out, under the Dock. Cra's saw the
/// Dock's window under the pointer, counted the edge as covered, and waited until the Dock went away again.
public enum FloatingSidebarCover {
    /// The window server's layer for the Dock's bar (kCGDockWindowLevel, 20). The Dock's other windows (the
    /// desktop picture, Mission Control, Launchpad) sit on other layers and still count as covering.
    public static let dockLayer = 20

    /// Whether a window lets the edge under it decide: only the Dock's own bar.
    public static func seesThrough(ownedByDock: Bool, layer: Int) -> Bool {
        ownedByDock && layer == dockLayer
    }

    /// The floating layer (kCGFloatingWindowLevel, 3): utilities' panels and edge triggers sit here and up.
    public static let floatingLayer = 3

    /// Whether a window lets the edge under it decide while the browser window is in full screen (GitHub #2001).
    /// Another app's window can only be in a full-screen window's Space on the floating layer or above: a shelf
    /// app's strip along the screen's edge (OpenShelf, 12 pt, layer 3, on the reporter's Mac), a menu bar app's
    /// overlay. Over the strip it took every push, so the edge never brought the sidebar out in full screen, while
    /// Arc's came out under it. The Dock's own windows other than its bar (Mission Control) still cover it.
    public static func seesThroughInFullScreen(ownedByDock: Bool, layer: Int) -> Bool {
        seesThrough(ownedByDock: ownedByDock, layer: layer) || (!ownedByDock && layer >= floatingLayer)
    }

    /// The window that decides at a point: `top` (the window server's topmost there), or, while that one is seen
    /// through, the next below it (`below`). `limit` bounds the walk; 0 means no window.
    public static func cover(top: Int, below: (Int) -> Int, seesThrough: (Int) -> Bool, limit: Int = 8) -> Int {
        var number = top
        for _ in 0..<limit {
            guard number > 0, seesThrough(number) else { return number }
            number = below(number)
        }
        return number
    }
}

/// Why a push to the hidden sidebar's edge brought nothing out, said once a push (GitHub #2001: in one reporter's
/// full screen the edge never brought the sidebar out, and their diagnostics had no line about it, so nothing told
/// a covered edge from a pointer still waiting to move). A push ends when the pointer leaves the strip or the
/// sidebar comes out; a different reason in the same push is said too.
public struct FloatingSidebarEdgeNote {
    public enum Block: Equatable, Sendable {
        /// Another window is over the strip; its owner and the window server's layer.
        case covered(by: String)
        /// The sidebar went away under a resting pointer, and the strip waits for it to move (#635).
        case waitsForMove
        /// A drag, a capture or a sheet holds the pointer (#1583).
        case busy

        public var text: String {
            switch self {
            case .covered(let owner): "covered by \(owner)"
            case .waitsForMove: "waits for the pointer to move"
            case .busy: "the pointer is busy (a drag, a capture or a sheet)"
            }
        }
    }

    private var said: Block?

    public init() {}

    /// One look at the pointer: whether it is in the strip, and what stops the sidebar if something does. Returns the
    /// reason to say now, if there is one not yet said in this push.
    public mutating func sample(inStrip: Bool, block: Block?) -> Block? {
        guard inStrip, let block else { said = nil; return nil }
        guard block != said else { return nil }
        said = block
        return block
    }
}
