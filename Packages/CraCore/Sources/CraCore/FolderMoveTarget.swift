import Foundation

/// A folder the command bar offers to move the open tab into (#1040).
///
/// Arc 1.174.3 (offline copy of a real sidebar, read over AX, 1 Dec 2026): on the open tab, the bar offers every folder
/// in every space, nested ones too, as "Pin to" and the folder's path from its space, "Pin to JYSK / Blandet / Release",
/// found by the folder's name. Picking one puts the tab last in that folder, and a folder in another space takes the
/// window there. Live folders hold what they fetch, and a tab group is Today's, so neither is offered.
public struct FolderMoveTarget: Equatable, Sendable {
    public let folderID: UUID
    public let spaceID: UUID
    /// The space's name, each folder above this one, then its own name.
    public let path: [String]

    public init(folderID: UUID, spaceID: UUID, path: [String]) {
        self.folderID = folderID
        self.spaceID = spaceID
        self.path = path
    }

    /// The folder's own name, which the bar matches what's typed against.
    public var name: String { path.last ?? "" }

    /// Arc's row: "Pin to JYSK / Blandet / Release".
    public var title: String { Self.words.lead + path.joined(separator: " / ") + Self.words.tail }
    /// The row's words before and after the path in Cra's language: "Pin to " and nothing in English.
    public static var words: (lead: String, tail: String) {
        let around = L10nSlots.around(L10n.tr("Pin to \(L10nSlots.at(0))"))
        return (around.before, around.after)
    }

    /// Whether typed text `query` starts a word of a folder's name, both in lower case, or in a script without spaces
    /// stands anywhere in it.
    public static func names(_ query: String, in name: String) -> Bool {
        UnspacedScript.words(name).contains { UnspacedScript.finds(query, in: $0) }
    }

    /// How well the command bar's typed text `query` (lower case) finds this row: 80 when it starts the folder's own
    /// name, 68 when it starts a later word of it (`names`), 70 when it's the row's own words, "pin to" in English or in
    /// Cra's language and then the start of the name or of the path after it ("pin to rel", "pin to work / bl"; #1832). 0 otherwise: a parent's name doesn't
    /// find the folders inside it, and "pin" alone (Pin Tab's word) doesn't list every folder, though "pin to" does.
    public func score(query: String) -> Double {
        guard !query.isEmpty else { return 0 }
        let name = name.lowercased()
        if name.hasPrefix(query) { return 80 }
        if Self.names(query, in: name) { return 68 }
        let typed = query.hasSuffix(" ") ? query : query + " "
        let leads = ["pin to ", Self.words.lead.lowercased()].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let lead = leads.first(where: { typed.hasPrefix($0) }) else { return 0 }
        let rest = String(typed.dropFirst(lead.count)).trimmingCharacters(in: .whitespaces)
        if rest.isEmpty || name.hasPrefix(rest) { return 70 }
        return path.joined(separator: " / ").lowercased().hasPrefix(rest) ? 70 : 0
    }

    /// How deep the folder sits in its space's pinned section: 0 at the top, 1 inside a folder, and so on.
    public var depth: Int { max(0, path.count - 2) }

    /// The tab's right-click menu ▸ Move to Folder (discussion #987, Victor's call, 1 Dec 2026; Arc's tab menu only had
    /// Move to for spaces, Zen's has this): the folders of the tab's own space, each nested one right after its parent,
    /// shown indented by `depth` under its own name.
    public static func menu(in space: Space, children: (UUID) -> [SidebarItem]) -> [FolderMoveTarget] {
        all(in: [space], children: children)
    }

    /// Every folder under each space's pinned section, in sidebar order (a folder before the ones inside it), with its
    /// path. `children` is the sidebar's children of an item.
    public static func all(in spaces: [Space], children: (UUID) -> [SidebarItem]) -> [FolderMoveTarget] {
        var out: [FolderMoveTarget] = []
        for space in spaces {
            let spaceName = space.title.isEmpty ? L10n.tr("Space") : space.title
            func collect(_ parent: UUID, _ above: [String]) {
                for item in children(parent) where item.isFolder && !item.isLiveFolder && !item.isTabGroup {
                    let path = above + [item.displayTitle]
                    out.append(FolderMoveTarget(folderID: item.id, spaceID: space.id, path: path))
                    collect(item.id, path)
                }
            }
            collect(space.pinnedContainerID, [spaceName])
        }
        return out
    }
}
