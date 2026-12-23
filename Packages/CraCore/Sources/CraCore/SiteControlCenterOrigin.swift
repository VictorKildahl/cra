import Foundation

/// Where the Site Control Center was opened: its site, switches and extensions are that tab's, in that space's profile.
public struct SiteControlCenterOrigin: Equatable, Sendable {
    public let space: UUID?
    /// The selected tab, nil in an empty window.
    public let tab: UUID?

    public init(space: UUID?, tab: UUID?) {
        self.space = space
        self.tab = tab
    }

    /// Whether the open popover still belongs to what the window shows. Another space (#23) or another tab (#2565) closes
    /// it: it stayed over the new tab with the last one's site.
    public func stays(space: UUID?, tab: UUID?) -> Bool {
        self == SiteControlCenterOrigin(space: space, tab: tab)
    }
}
