import Foundation

/// An action in keybindings.json points to a sidebar item. Its title, address, position
/// and space can all change without changing the key, even when two pins have the same URL.
public struct PinnedTabShortcut: Identifiable, Equatable {
    public enum Kind: CaseIterable {
        case favorite, pinned, unavailable

        public var title: String {
            switch self {
            case .favorite: L10n.tr("Favorites")
            case .pinned: L10n.tr("Pinned Tabs")
            case .unavailable: L10n.tr("Unavailable Tabs")
            }
        }
    }

    public let id: String
    public let kind: Kind
    public let title: String
    public let subtitle: String
    public let shortcuts: [KeyChord]

    private static let prefix = "pinnedTab:"

    public static func actionID(for tab: UUID) -> String { prefix + tab.uuidString }

    public static func tabID(for action: String) -> UUID? {
        guard action.hasPrefix(prefix), let id = UUID(uuidString: String(action.dropFirst(prefix.count))),
              actionID(for: id) == action else { return nil }
        return id
    }

    /// Live folders replace their rows on refresh. Only persistent pins can own a shortcut.
    public static func accepts(_ item: SidebarItem) -> Bool {
        item.isTab && !item.isEmptyTab && item.tab?.liveItemURL == nil
    }

    /// The sidebar receives Command and Control shortcuts. Leave typing, including
    /// Option characters, and plain arrow keys alone when a page has focus too.
    public static func accepts(_ chord: KeyChord) -> Bool {
        recordingIssue(key: chord.key, modifiers: chord.modifiers) == nil
    }

    public enum RecordingIssue { case missingModifier, unsupportedKey }

    public static func recordingIssue(key: String?, modifiers: UInt) -> RecordingIssue? {
        guard hasModifier(modifiers) else { return .missingModifier }
        return key?.count == 1 ? nil : .unsupportedKey
    }

    public static func hasModifier(_ modifiers: UInt) -> Bool {
        !KeyChord.Modifiers(rawValue: modifiers).intersection([.command, .control]).isEmpty
    }

    /// Control and Control-Shift move the caret, select or delete text in macOS editors.
    public static func leavesKeyToEditor(_ modifiers: UInt) -> Bool {
        let held = KeyChord.Modifiers(rawValue: modifiers)
        return held.contains(.control) && held.isDisjoint(with: [.command, .option])
    }

    public func matches(_ query: String) -> Bool {
        ShortcutSearch.matches(query, name: title + " " + subtitle, shortcuts: shortcuts)
    }

    /// Read shared favorites once, listing every space they belong to. An absent pin can
    /// come back through Undo or sync. Its keys stay removable while it is absent.
    public static func targets(in spaces: [Space], assigned: [String: [KeyChord]],
                               tabs: (UUID) -> [SidebarItem]) -> [Self] {
        let regular = spaces.filter { $0.standaloneWindowID == nil }
        let owners = Dictionary(grouping: regular, by: \.favoritesContainerID)
        var roots = Set<UUID>()
        var result: [Self] = []
        var missing = assigned
        for space in regular {
            for root in [space.favoritesContainerID, space.pinnedContainerID] where roots.insert(root).inserted {
                let shared = owners[root]
                let names = shared?.map(\.title).joined(separator: ", ") ?? space.title
                for item in tabs(root) where accepts(item) {
                    let id = actionID(for: item.id)
                    let host = item.tab.flatMap { URL(string: $0.savedURL)?.host }
                    let subtitle = [names, host].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                    result.append(Self(id: id, kind: shared == nil ? .pinned : .favorite,
                                       title: item.displayTitle, subtitle: subtitle, shortcuts: missing.removeValue(forKey: id) ?? []))
                }
            }
        }
        for id in missing.keys.sorted() where tabID(for: id) != nil {
            result.append(Self(id: id, kind: .unavailable, title: L10n.tr("Unavailable Tab"), subtitle: "",
                               shortcuts: missing[id] ?? []))
        }
        return result
    }
}
