import Foundation

/// Settings ▸ AI ▸ Agents ▸ Profiles agents can access (Discussion #1183): which browser profiles local agents may use. All
/// profiles, the default, is how agents always worked, and covers profiles added later. Unchecked, each profile has its
/// own box and only the checked ones count: an agent then sees no tab, space, history entry or site note of another
/// profile, can't act in one, and new profiles start unchecked. Profiles are keyed as history keys them
/// (`key`: the id, or "default").
public struct MCPProfileAccess: Equatable, Sendable {
    /// nil: All profiles. Otherwise only these profiles' keys.
    public private(set) var allowed: Set<String>?
    /// The selection All profiles replaced, so unchecking All profiles again brings it back.
    public private(set) var remembered: Set<String>?

    public init(allowed: Set<String>? = nil, remembered: Set<String>? = nil) {
        self.allowed = allowed
        self.remembered = allowed == nil ? remembered : nil
    }

    /// Only the checked profiles, not All profiles.
    public var isLimited: Bool { allowed != nil }

    /// A profile as history and mcp.json key it (CommandBarProfileScope.key): its id, or "default" for Default (nil).
    public static func key(_ profile: UUID?) -> String { profile?.uuidString ?? "default" }

    public func allows(_ profile: UUID?) -> Bool {
        allowed?.contains(Self.key(profile)) ?? true
    }

    /// The sidebar listing has already excluded private tabs and windowless pages.
    public func allowsOpener(_ source: UUID, profile sourceProfile: UUID?, of child: UUID, profile childProfile: UUID?,
                             listed: Set<UUID>) -> Bool {
        source != child && listed.contains(source) && listed.contains(child)
            && sourceProfile == childProfile && allows(childProfile)
    }

    /// A live sidebar tab considered at the end of an action's `changes` window.
    public struct ObservedTab: Equatable, Sendable {
        public let id: UUID
        public let profile: UUID?
        public let opener: UUID?
        public init(id: UUID, profile: UUID?, opener: UUID?) {
            self.id = id; self.profile = profile; self.opener = opener
        }
    }

    /// New live child tabs of `parent` visible in `after` that did not exist in `beforeAllTabIDs`.
    /// `beforeAllTabIDs` must include every existing sidebar tab regardless of profile access so a
    /// permission change mid-action never turns an older tab into an apparent new child.
    /// Preserves `after`'s sidebar order and deduplicates; this reports co-occurrence in the
    /// observation window and does not claim the action caused the opening.
    public func observedChildTabIds(of parent: UUID, profile parentProfile: UUID?,
                                    beforeAllTabIDs: Set<UUID>, after: [ObservedTab]) -> [String] {
        let listed = Set(after.map(\.id))
        var emitted: Set<UUID> = []
        var result: [String] = []
        for tab in after {
            guard !beforeAllTabIDs.contains(tab.id),
                  tab.opener == parent,
                  allowsOpener(parent, profile: parentProfile, of: tab.id, profile: tab.profile, listed: listed),
                  emitted.insert(tab.id).inserted else { continue }
            result.append(tab.id.uuidString)
        }
        return result
    }

    /// Whether agents can use any of `profiles` (Default included by the caller), so Settings can say none is checked.
    public func allowsAny(of profiles: [UUID?]) -> Bool {
        profiles.contains { allows($0) }
    }

    /// A history entry visited in a profile agents may use (`profiles`, HistoryEntry.profiles). One saved before Cra
    /// kept profiles (nil) can't tell whose it was, so only All profiles shows it.
    public func allowsVisit(in profiles: [String]?) -> Bool {
        guard let allowed else { return true }
        return profiles.map { !allowed.isDisjoint(with: $0) } ?? false
    }

    /// All profiles checked or unchecked. Unchecking keeps the selection it replaced, else every profile there is now
    /// (`profiles`, Default left out: it is always there), so nothing changes until a box is unchecked.
    public mutating func setAll(_ on: Bool, profiles: [UUID]) {
        guard on == isLimited else { return }
        if on {
            remembered = allowed
            allowed = nil
        } else {
            let known = Self.keys(profiles)
            allowed = (remembered ?? known).intersection(known)
            remembered = nil
        }
    }

    /// One profile's box, which can change only while All profiles is unchecked.
    public mutating func set(_ profile: UUID?, allowed on: Bool) {
        guard var keys = allowed else { return }
        let key = Self.key(profile)
        if on { keys.insert(key) } else { keys.remove(key) }
        allowed = keys
    }

    private static func keys(_ profiles: [UUID]) -> Set<String> {
        Set([key(nil)] + profiles.map { key($0) })
    }

    /// Claude in Chrome reaches Cra through one native messaging helper that serves the extension in every profile it is
    /// in, and Cra can't tell which profile a call came from. So while only some profiles are checked it is paused, as if
    /// Allow local agents to control Cra were off (KnownNativeHosts.leftOut); agents connected over MCP keep working.
    public func allowsClaudeInChrome(localAgentsOn: Bool) -> Bool {
        localAgentsOn && !isLimited
    }

    /// The space an agent works in when it names none: the one in front if agents may use its profile, else the first in
    /// the sidebar's order that they may; nil when they may use none. `spaces` are the normal (not incognito) spaces in
    /// order, each with its profile.
    public func defaultSpace<ID: Equatable>(focused: ID, spaces: [(id: ID, profile: UUID?)]) -> ID? {
        if let front = spaces.first(where: { $0.id == focused }), allows(front.profile) { return front.id }
        return spaces.first { allows($0.profile) }?.id
    }

    /// The spaces an agent may name, in order (tab_open, tab_move, folder_create, and the list a wrong name gets).
    public func spaces<ID>(_ spaces: [(id: ID, profile: UUID?)]) -> [ID] {
        spaces.filter { allows($0.profile) }.map(\.id)
    }
}

/// Where a site's notes are for an agent working in one profile (site_notes, page_snapshot). Notes were one shared
/// folder, `Notes/<site>.md`, before Discussion #1183, and stay there while All profiles is checked, so nothing moves for
/// anyone who never limits profiles. With only some profiles checked, a profile's notes live in `Notes/<profile key>/`:
/// the shared ones can't tell which profile wrote them, so they are hidden then, as old history is. A profile's own file,
/// once there, is the one used either way.
public enum MCPNotesLocation: Equatable, Sendable {
    case shared
    case profile(String)

    public static func of(profile: UUID?, profileFileExists: Bool, limited: Bool) -> MCPNotesLocation {
        profileFileExists || limited ? .profile(MCPProfileAccess.key(profile)) : .shared
    }

    /// Where the site notes of a tab whose pages load in the Chromium profile folder `profilePath` are, nil for none:
    /// a clean windowless tab's profile (MCPCleanProfile) holds nothing of the user's, so it has no notes to read or
    /// write. Its folder is no profile of the user's, and taken for Default it read, overwrote and attached to its
    /// snapshots Default's notes (or the shared ones), even with Default closed to agents (GitHub #1362).
    public static func forTab(profilePath: String?, profile: UUID?, profileFileExists: Bool, limited: Bool) -> MCPNotesLocation? {
        if let profilePath, MCPCleanProfile.isFolder(URL(fileURLWithPath: profilePath).lastPathComponent) { return nil }
        return of(profile: profile, profileFileExists: profileFileExists, limited: limited)
    }

    /// What site_notes says for a clean tab (`forTab` gives it none).
    public static let cleanTabRefusal = "This tab is clean (tab_open clean=true): it holds nothing of the user's, so it has no site notes. Use a tab in one of the user's profiles, or name the site without a tabId."

    /// The folder under `Notes/`: none for the shared notes.
    public var folder: String? {
        if case .profile(let key) = self { return key }
        return nil
    }
}

extension MCPSettings {
    /// Settings ▸ AI ▸ Agents ▸ Profiles agents can access in mcp.json: `profiles` lists the checked profiles, absent for All
    /// profiles (every mcp.json from before Discussion #1183); `rememberedProfiles` is the selection All profiles
    /// replaced. A `profiles` that isn't a list of keys gives agents no profile until the user checks one: a file damaged
    /// by hand or by another app must not open up profiles the user had closed.
    static func decodeProfileAccess(_ c: KeyedDecodingContainer<CodingKeys>) -> MCPProfileAccess {
        guard c.contains(.profiles) else {
            return MCPProfileAccess(remembered: (try? c.decodeIfPresent([String].self, forKey: .rememberedProfiles)).flatMap { $0.map(Set.init) })
        }
        return MCPProfileAccess(allowed: Set((try? c.decode([String].self, forKey: .profiles)) ?? []))
    }

    func encodeProfileAccess(_ c: inout KeyedEncodingContainer<CodingKeys>) throws {
        try c.encodeIfPresent(profileAccess.allowed?.sorted(), forKey: .profiles)
        try c.encodeIfPresent(profileAccess.remembered?.sorted(), forKey: .rememberedProfiles)
    }
}
