import Foundation

/// One drag of the sidebar's edge, as Arc 1.17x runs it (issue #287;
/// `WindowLayoutController.handleSidebarResizePanGestureRecognizer:` and `SidebarResizeState`,
/// measured live on an offline Arc, 9 Nov 2026):
///
/// - The width is the start width plus the drag, rounded, so the edge stays under the pointer;
///   held inside `SidebarWidth` (164–500 pt).
/// - Under 82 pt the sidebar hides, there and then; dragged back over 82 while still held, it
///   comes back at 164.
/// - It snaps to 228 pt, the width where four 47 pt favorites fit (8 + 4 × 47 + 3 × 8 + 8), and
///   stays there until the drag is 14 pt past it either way. A drag that starts wider than 228
///   snaps as soon as it comes within 14 pt; one that starts narrower snaps once it reaches 228.
///   A fast drag (50 pt/s or more) goes by without snapping. Measured: slowly down from 260 it
///   reads 228 from 241 to 215 and 214 at 214; slowly up from 200 it follows to 228, reads 228
///   up to 241 and 242 at 242; a quick drag to 220 stays 220.
///
/// Interface size (Ideas #1754; Cra's own, not in Arc): the narrowest width and the snap follow the size, the snap
/// still where four of its favorites fit (`snapWidth(for:)`). How far a drag reaches and how fast it goes stay Arc's.
public struct SidebarResize: Equatable {
    public static let hideBelow: Double = 82
    /// Arc's, at 100 %.
    public static let snapWidth: Double = 8 + 4 * 47 + 3 * 8 + 8
    public static let snapReach: Double = 14
    public static let snapMaxSpeed: Double = 50

    /// The width where four favorites fit at `size`, added up from the scaled parts the grid uses: the 8 pt each side
    /// of the tiles, four tiles as wide as Arc's are tall, and three gaps (`FavoritesLayout`).
    public static func snapWidth(for size: InterfaceSize) -> Double {
        Double(2 * size.scaled(8) + 4 * size.scaled(FavoritesLayout.tileHeight) + 3 * size.scaled(FavoritesLayout.gap))
    }

    /// The double click's width at `size` (`doubleClickWidth`).
    public static func doubleClickWidth(for size: InterfaceSize) -> Double { snapWidth(for: size) }

    public enum Outcome: Equatable {
        case width(Double)
        case hidden
    }

    public let startWidth: Double
    /// The interface size the drag runs at.
    public let size: InterfaceSize
    /// `snapWidth(for: size)`.
    private let snapsAt: Double
    private var canSnap: Bool
    private var snapped = false
    private var lastProposed: Double

    public init(startWidth: Double, size: InterfaceSize = .arc) {
        self.startWidth = startWidth
        self.size = size
        snapsAt = Self.snapWidth(for: size)
        canSnap = startWidth >= snapsAt
        lastProposed = startWidth
    }

    /// The sidebar for a drag `translation` points from where it started (+ wider), moving at
    /// `speed` points a second.
    public mutating func update(translation: Double, speed: Double) -> Outcome {
        let proposed = (startWidth + translation).rounded()
        defer { lastProposed = proposed }
        if proposed < Self.hideBelow {
            snapped = false
            return .hidden
        }
        // Reaching the snap width from the narrow side arms the snap.
        if (lastProposed < snapsAt) != (proposed < snapsAt) || proposed == snapsAt { canSnap = true }
        let near = abs(proposed - snapsAt) < Self.snapReach
        if snapped, near { return .width(snapsAt) }
        snapped = false
        if canSnap, near, abs(speed) < Self.snapMaxSpeed {
            snapped = true
            return .width(snapsAt)
        }
        return .width(SidebarWidth.clamped(proposed, size: size))
    }

    /// The width a double click on the sidebar's edge gives it: Arc's default width, the one its drag
    /// snaps to (`SidebarResizeState.canSnapToDefaultWidth`). #819's Arc recording: from about 160
    /// and from about 332 pt, a double click puts the edge at 227–228 pt at once (#819).
    public static let doubleClickWidth: Double = snapWidth

    /// True while the width is held at `snapWidth` (Arc plays a haptic tick when it takes hold).
    public var isSnapped: Bool { snapped }
}
