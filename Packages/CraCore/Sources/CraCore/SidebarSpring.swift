import Foundation

/// A drag that rests on a closed folder, a closed group or a tab in the sidebar opens it, as a folder springs open in
/// the Finder (#2320, item 24). macOS times the rest: AppKit's spring loading waits as long as System Settings ▸
/// Accessibility ▸ Pointer Control says, and opens nothing while the switch there is off. This holds the rest: which
/// rows open, and which of them close again after the drag. Arc 1.178 opened none of them.
public struct SidebarSpring: Equatable, Sendable {
    public enum Row: Equatable, Sendable {
        /// A folder or a group. `takes`: the dragged row may go into it.
        case folder(open: Bool, takes: Bool)
        /// A tab or a split. `shown`: its page is the one in the window.
        case page(shown: Bool)
    }

    /// Whether a drag that rests on `row`, `fraction` of the way down it, opens it. The row's top and bottom quarters
    /// are places between rows, so only the middle opens. `sidebarItem`: one of the sidebar's own rows is dragged. On a
    /// tab's middle that offers a split (SidebarSplitHold), and it opens only what it can go into. A file, a link or
    /// text opens every closed folder, because it can be on its way to the page of a tab inside.
    public static func opens(_ row: Row, fraction: Double, sidebarItem: Bool) -> Bool {
        guard (0.25..<0.75).contains(fraction) else { return false }
        switch row {
        case .folder(let open, let takes): return !open && (takes || !sidebarItem)
        case .page(let shown): return !shown && !sidebarItem
        }
    }

    /// The row blinks twice before it opens, as in the Finder: off, on, off, on.
    public static let blink: TimeInterval = 0.24
    /// How much of the row's light shows in each quarter of the blink.
    public static let blinkLevels: [Double] = [0, 1, 0, 1]

    /// A folder the drag opened, and the tabs it kept in sight while it was closed (FolderPeek).
    public struct Opened: Equatable, Sendable {
        public let folder: UUID
        public let inSight: [UUID]

        public init(folder: UUID, inSight: [UUID]) {
            self.folder = folder
            self.inSight = inSight
        }
    }

    /// The row the drag rests on, when a rest opens it.
    public private(set) var row: UUID?
    /// This rest on `row`. A drag that leaves the row and comes back begins another one.
    public private(set) var rest: UUID?
    private var blinkBegan: TimeInterval?
    /// The folders this drag opened, in the order they opened.
    public private(set) var opened: [Opened] = []
    /// The folders around the place where the drag was let go.
    private var landed: Set<UUID> = []

    public init() {}

    /// The drag is over `row` (nil: over nothing it opens). True when that is another row, whose wait starts over.
    public mutating func over(_ row: UUID?) -> Bool {
        guard row != self.row else { return false }
        self.row = row
        rest = row == nil ? nil : UUID()
        blinkBegan = nil
        return true
    }

    /// The wait is over at `now`. True the first time on this row, when its blink begins. With Reduce Motion the row keeps
    /// its light and opens without a blink.
    public mutating func blinks(at now: TimeInterval, reduceMotion: Bool) -> Bool {
        guard row != nil, blinkBegan == nil, !reduceMotion else { return false }
        blinkBegan = now
        return true
    }

    /// Seconds until the row opens: what is left of its blink.
    public func opensIn(at now: TimeInterval) -> TimeInterval {
        blinkBegan.map { max(0, Self.blink - (now - $0)) } ?? 0
    }

    /// The row to open once the blink of `rest` is over; nil when that rest ended before, also when the drag is back on the
    /// same row, which waits and blinks again.
    public func rowToOpen(after rest: UUID) -> UUID? { rest == self.rest ? row : nil }

    /// The drag opened `folder`, which kept `inSight` in sight until then.
    public mutating func didOpen(_ folder: UUID, inSight: [UUID]) {
        if !opened.contains(where: { $0.folder == folder }) { opened.append(Opened(folder: folder, inSight: inSight)) }
    }

    /// The drag was let go inside `folders`, which stay open.
    public mutating func dropped(in folders: [UUID]) { landed.formUnion(folders) }

    /// The drag is over. The folders to close again, a subfolder before the folder around it: all it opened but the ones
    /// it was let go in.
    public mutating func ended() -> [Opened] {
        let closing = opened.reversed().filter { !landed.contains($0.folder) }
        self = SidebarSpring()
        return closing
    }
}
