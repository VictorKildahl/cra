import Foundation

/// The page colour a Little Window's strip shows while a page loads: the page's background as soon as the engine
/// reports it, then the reading of the page's top-right corner (ToolbarSampler), which lands about 40 ms later and
/// which a later background report doesn't undo. Without the background the strip kept its default colour over a
/// page that had already painted.
public struct LittleStripColor: Equatable, Sendable {
    /// "#RRGGBB", or "" before the first page has one.
    public private(set) var hex = ""
    private var read = false
    private var commits = 0

    public init() {}

    /// Whether this page's corner has been read: a later load end is a frame's (an ad, a widget), which can come every
    /// second or two, and each reading copies the whole page off the GPU (#1366).
    public var isRead: Bool { read }

    /// The page a reading starts on, for `sampled(_:page:)`: readings decode off the main thread and can land out of
    /// order, and a late one of the page before kept its colour until the next page, as nothing read again.
    public var page: Int { commits }

    /// A new page committed: its background may stand in again until its corner is read.
    public mutating func committed() {
        read = false
        commits &+= 1
    }

    /// The engine reported the page's background ("" while it has none).
    public mutating func background(_ hex: String) {
        guard !read, HexColor.components(hex) != nil else { return }
        self.hex = hex
    }

    /// The page's top-right corner was read once its load ended; a reading of an earlier `page` is ignored.
    public mutating func sampled(_ hex: String, page: Int? = nil) {
        guard page == nil || page == commits else { return }
        read = true
        self.hex = hex
    }
}
