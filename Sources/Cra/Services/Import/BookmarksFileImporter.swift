import Foundation

// A bookmarks file another browser exported: Chrome's Bookmark Manager ▸ Export bookmarks, Arc's arc://bookmarks,
// Firefox's Library, Edge's Favorites. They all write the Netscape format Safari's export holds, so it is read the
// same way, into one space. Only bookmarks come over: no tabs, history or passwords (#928).

enum BookmarksFileError: LocalizedError {
    case unsupported, empty
    var errorDescription: String? {
        switch self {
        case .unsupported: return L10n.tr("Please select a bookmarks .html file.")
        case .empty: return L10n.tr("The file has no bookmarks in it. Please try another one.")
        }
    }
}

enum BookmarksFileImporter {
    static func read(_ url: URL) throws -> SafariExport {
        guard ["html", "htm"].contains(url.pathExtension.lowercased()) else { throw BookmarksFileError.unsupported }
        guard let data = try? Data(contentsOf: url) else { throw SafariExportError.invalid }
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { throw SafariExportError.invalid }
        var skipped: [ImportSkip] = []
        let (favorites, folders) = SafariImporter.bookmarks(html: html, barLeads: true, skip: { skipped.append($0) })
        let pinned = favorites + folders
        guard !pinned.isEmpty else { throw BookmarksFileError.empty }
        var plan = ImportPlan(source: "Bookmarks File")
        plan.spaces.append(ImportedSpace(title: L10n.tr("Bookmarks"), emoji: "🔖", theme: nil, pinned: pinned, skipped: skipped))
        return SafariExport(plan: plan, logins: [], topSites: [])
    }
}
