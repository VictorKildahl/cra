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

    /// Below this so many letters are left out that the row goes under the search engine's suggestions.
    public static let looseBelow = 50.0

    /// How well the command bar's typed text `query` (lower case) finds this row: 80 when it starts the folder's own
    /// name, 68 when it starts a later word of it (`names`), 60 when its words start words of the name in another order,
    /// and 42 to 55 when a slip or left out letters keep it from the name, by how much is missing (#2798). After the row's own
    /// words, "pin to" in English or in Cra's language (#1832), only folders are meant, so all of these are near 70: the
    /// start of the name or of the path ("pin to rel", "pin to work / bl"), any word of the name, words of the path with
    /// one of the name's ("pin to work rel"), and a slip. 0 otherwise: a parent's name doesn't find the folders inside it,
    /// and "pin" alone (Pin Tab's word) doesn't list every folder, though "pin to" does.
    public func score(query: String) -> Double {
        guard !query.isEmpty else { return 0 }
        let name = name.lowercased()
        if name.hasPrefix(query) { return 80 }
        if Self.names(query, in: name) { return 68 }
        let words = FolderNameMatch.words(name)
        guard let rest = Self.afterLead(query) else {
            let query = FolderNameMatch.words(query)
            if FolderNameMatch.startsWords(query, of: words) { return 60 }
            return FolderNameMatch.loosely(query, in: words, shortest: 4).map { 30 + 25 * $0 } ?? 0
        }
        if rest.isEmpty || name.hasPrefix(rest) || path.joined(separator: " / ").lowercased().hasPrefix(rest) { return 70 }
        if Self.names(rest, in: name) { return 68 }
        let wanted = FolderNameMatch.words(rest)
        if FolderNameMatch.startsWords(wanted, of: path.flatMap(FolderNameMatch.words)),
           wanted.contains(where: { FolderNameMatch.startsWords([$0], of: words) }) { return 66 }
        return FolderNameMatch.loosely(wanted, in: words, shortest: 3).map { 55 + 10 * $0 } ?? 0
    }

    /// What typed text `query` (lower case) has after the row's own words, "pin to" in English or in Cra's language, ""
    /// for those words alone; nil when it doesn't start with them.
    static func afterLead(_ query: String) -> String? {
        let typed = query.hasSuffix(" ") ? query : query + " "
        let leads = ["pin to ", words.lead.lowercased()].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return leads.first { typed.hasPrefix($0) }.map { typed.dropFirst($0.count).trimmingCharacters(in: .whitespaces) }
    }

    /// The command bar's `rows` with the folder rows (`isFolder`) right after the row at `typed`, in their order, when
    /// `query` starts with the row's own words: only folders are meant then, and pages whose titles have the same words
    /// filled the rows in view (#2798). Any other text leaves the rows as they are ranked.
    public static func leading<T>(_ rows: [T], query: String, typed: Int, isFolder: (T) -> Bool) -> [T] {
        guard afterLead(query) != nil, rows.indices.contains(typed) else { return rows }
        let rest = rows[(typed + 1)...]
        return rows[...typed] + rest.filter(isFolder) + rest.filter { !isFolder($0) }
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
