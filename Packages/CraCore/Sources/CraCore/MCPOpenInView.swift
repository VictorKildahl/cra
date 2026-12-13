import Foundation

/// Settings ▸ AI ▸ Agents ▸ Show what agents do (#1557): with it on, a page an agent opens is a sidebar tab in front of the
/// user, not a hidden page or a tab opened behind. Off, agents open pages as they ask, out of the user's way.
public enum MCPOpenInView {
    public struct Open: Equatable, Sendable {
        public var windowless: Bool
        public var select: Bool
        public init(windowless: Bool, select: Bool) { self.windowless = windowless; self.select = select }
    }

    /// How tab_open opens a page an agent asked for. A clean page (an empty profile of the agent's own) has no sidebar
    /// to be in, so it stays windowless even then.
    public static func open(windowless: Bool, select: Bool, clean: Bool, showsWork: Bool) -> Open {
        guard showsWork, !(windowless && clean) else { return Open(windowless: windowless, select: select) }
        return Open(windowless: false, select: true)
    }
}
