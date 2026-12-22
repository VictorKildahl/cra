import Foundation

/// Where a page an extension asks for goes: its options page, a `chrome.tabs.create`, a welcome
/// page (GitHub #107). Each Chromium profile runs its own copy of an extension, so the page
/// belongs in a space on the profile that asked: the space the window shows when that one
/// matches, else the first space on that profile. Chrome keeps one tab per options page and
/// opening it again selects that tab (#38). Arc does that across spaces too (Arc 1.171, offline,
/// 2 Nov 2026: options open in one space, asked for again from another, Arc went back to the
/// first space and selected it), but only within the profile: another profile's copy of the
/// page is another extension's, and is never reused.
public enum ExtensionPagePlacement {
    public struct Space: Equatable, Sendable {
        public let id: UUID
        /// Chromium profile folder ("Default", "Profile <id>").
        public let profile: String

        public init(id: UUID, profile: String) {
            self.id = id
            self.profile = profile
        }
    }

    public enum Target: Equatable, Sendable {
        case select(tab: UUID)
        case create(inSpace: UUID)
    }

    /// - Parameters:
    ///   - focused: the space the window shows.
    ///   - spaces: the normal (not incognito) spaces, in sidebar order.
    ///   - profile: the profile the page comes from, nil when it's the focused page's own.
    ///   - openTabs: tabs already showing the page, with their spaces; only singleton pages
    ///     (options pages) reuse one.
    ///   - containerTabs: those of them in a tab container (#1535). Each loads in the container's own Chromium folder,
    ///     another profile's copy of the page, so none is reused: Settings ▸ Profiles ▸ Clear Browsing Data selected the
    ///     tab Settings ▸ Containers ▸ Clear Data… had opened, and its Delete emptied the container, not the profile.
    public static func target(focused: Space, spaces: [Space], profile: String?,
                              openTabs: [(tab: UUID, space: UUID)], containerTabs: Set<UUID> = [], singleton: Bool) -> Target {
        let home = profile.flatMap { p in focused.profile == p ? focused : spaces.first { $0.profile == p } } ?? focused
        guard singleton else { return .create(inSpace: home.id) }
        let reusable = openTabs.filter { !containerTabs.contains($0.tab) }
        if let open = reusable.first(where: { $0.space == home.id }) { return .select(tab: open.tab) }
        // From an incognito space only its own tabs count: a normal one can't show there.
        if spaces.contains(home),
           let open = reusable.first(where: { t in spaces.contains { $0.id == t.space && $0.profile == home.profile } }) {
            return .select(tab: open.tab)
        }
        return .create(inSpace: home.id)
    }

    /// Whether the page is brought to the front. One Cra opened (an options page from Settings, the extensions page) always
    /// is. One an extension opened on its own (chrome.tabs.create from its worker, a welcome or sale page) is only when it
    /// lands in the space the window shows: from another space's profile it waits in its own space, behind, and the
    /// window stays where it is (#1792: Browsec's Christmas sale switched the window to the space it was installed in,
    /// in the middle of work, where a screen share could show that space's tabs).
    public static func comesForward(_ target: Target, focused: UUID, spaceOfTab: (UUID) -> UUID?, askedByCra: Bool) -> Bool {
        if askedByCra { return true }
        switch target {
        case .create(let space): return space == focused
        case .select(let tab): return spaceOfTab(tab) == focused
        }
    }
}
