import CoreGraphics

/// Whether a sideways swipe over the sidebar goes on past the spaces: into the Library before the first one, and to
/// New Space after the last. With a tab held in a drag it doesn't. Neither page takes a dragged tab, a folder or a
/// link, so one held there could only be let go to go back where it came from. The list rubber-bands at both ends
/// instead, and the swipe still pages between the spaces.
public struct SidebarSwipeEnds: Equatable, Sendable {
    /// What a drag leaves of the swipe's way into the Library.
    public enum Library: Equatable, Sendable {
        case open
        case closed
        /// The swipe had it this far in when the drag began: it slides back out.
        case goesBack(from: CGFloat)
    }

    /// A drag was held at some point of this swipe. A drag that ends doesn't open the ends to the swipe it was held
    /// in: fingers already past an end would jump to the page behind it.
    public private(set) var closed = false

    /// A new swipe.
    public init() {}

    /// Whether something is held in a drag: a row of the sidebar's own (`row`), or a tab or a link over its list
    /// (`overList`). One from another window or app over the favorites, the space's name or the dock is neither, so
    /// the left button held down (`pressedMouseButtons`, NSEvent's) says so too.
    public static func dragging(row: Bool, overList: Bool, pressedMouseButtons: Int) -> Bool {
        row || overList || pressedMouseButtons & 1 != 0
    }

    /// Asked at each of the swipe's events and at its lift. `reveal` is how far in the Library shows, nil when it
    /// doesn't. In the Library (`inLibrary`) the swipe out of it stays.
    public mutating func library(dragging: Bool, reveal: CGFloat?, inLibrary: Bool) -> Library {
        if dragging { closed = true }
        guard closed, !inLibrary else { return .open }
        return reveal.map { .goesBack(from: $0) } ?? .closed
    }
}
