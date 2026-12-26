import Foundation

/// Arc's Settings ▸ Advanced ▸ Export Data (GitHub #1200): every space and its tabs as one Markdown file,
/// "Arc Data Export.md". Measured on Arc 1.176.1 (4 Dec 2026) by exporting a real sidebar and building the
/// same bytes from Arc's StorableSidebar.json:
///
///     # <space>
///
///     ## Favorites
///     - <the space's favorites, then its loose pinned tabs, then its today tabs, one address per line>
///
///     ## <folder>
///     - <the folder's own tabs>
///
///     ### <folder inside it>
///     - …
///
/// A blank line comes before every heading but the first, the file ends with a newline, and tabs are bare
/// addresses (no titles). A folder's own tabs come before its folders, whatever the order in the sidebar,
/// since a list after a deeper heading would read as that folder's. Arc left Easels out, and archived tabs.
/// Not seen in Arc's file, so Cra's choice: a split's panes are listed where the split is (as in
/// SidebarExport), a blank tab is left out, a Blank Window's, locked or incognito space too, and an unnamed
/// space is "Space N".
public enum ArcDataExport {
    /// The name the save panel offers: Arc's "Arc Data Export.md", saying Cra as Cra's Settings do.
    public static let fileName = "Cra Data Export.md"

    public static func markdown(_ doc: SidebarDocument, hiding locked: Set<UUID> = []) -> String {
        let items = Dictionary(doc.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let spaces = Dictionary(doc.spaces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func children(_ id: UUID) -> [SidebarItem] { (items[id]?.children ?? []).compactMap { items[$0] } }

        /// The addresses directly in `id` (a split counts as its panes). A pinned tab or favorite gives its
        /// pinned address (savedURL), the one Arc keeps; a today tab the page it is on.
        func links(in id: UUID, current: Bool = false) -> [String] {
            children(id).flatMap { item -> [String] in
                if item.isSplit { return links(in: item.id, current: current) }
                guard let tab = item.tab, !item.isEmptyTab else { return [] }
                let url = current || tab.savedURL.isEmpty ? tab.url : tab.savedURL
                guard !url.isEmpty, Easel.id(fromURL: url) == nil else { return [] }
                return [url]
            }
        }

        var lines: [String] = []
        func section(_ heading: String, _ addresses: [String]) {
            if !lines.isEmpty { lines.append("") }
            lines.append(heading)
            lines += addresses.map { "- \($0)" }
        }
        func folders(in id: UUID, level: Int) {
            for folder in children(id) where folder.isFolder {
                section(String(repeating: "#", count: level) + " " + folder.displayTitle, links(in: folder.id))
                folders(in: folder.id, level: level + 1)
            }
        }

        let exported = doc.spaceOrder.compactMap { spaces[$0] }.filter {
            !locked.contains($0.id) && $0.standaloneWindowID == nil && $0.theme != .incognito
        }
        for (index, space) in exported.enumerated() {
            section("# " + (space.title.isEmpty ? "Space \(index + 1)" : space.title), [])
            section("## Favorites", links(in: space.favoritesContainerID) + links(in: space.pinnedContainerID)
                        + links(in: space.todayContainerID, current: true))
            folders(in: space.pinnedContainerID, level: 2)
            folders(in: space.todayContainerID, level: 2)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
