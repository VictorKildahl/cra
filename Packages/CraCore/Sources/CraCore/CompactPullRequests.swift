import Foundation

public enum CompactPullRequests: String {
    case priority, repository

    public enum Section: Hashable {
        case attention, authored, reviews, other, repository(String), removed

        public var title: String {
            switch self {
            case .attention: "Needs Attention"
            case .authored: "Created by Me"
            case .reviews: "Review Requests"
            case .other: "Pull Requests"
            case .repository(let name): name
            case .removed: "Recently Removed"
            }
        }
    }

    public struct Group {
        public let section: Section
        public let rows: [(index: Int, item: SidebarItem, details: LiveFolderPluginItem.Details?)]
        public var hiddenCount: Int { max(0, rows.count - 5) }
    }

    // Group the actual children, not the snapshot. Repository filters, navigated tabs
    // and the grace period for vanished PRs can all make the two lists differ.
    public func groups(_ children: [(index: Int, item: SidebarItem)], snapshot: [LiveFolderPluginItem]) -> [Group] {
        let byURL = Dictionary(snapshot.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = children.map { child in
            let live = child.item.tab?.liveItemURL.flatMap { byURL[$0] }
            return (index: child.index, item: child.item, live: live)
        }
        let grouped = Dictionary(grouping: rows) { row -> Section in
            if row.item.tab?.liveGoneAt != nil { return .removed }
            if self == .repository { return row.live?.group.map(Section.repository) ?? .other }
            guard let details = row.live?.details, let authored = details.authored else { return .other }
            if details.status == .failed || details.status == .changesRequested { return .attention }
            return authored ? .authored : .reviews
        }
        let repositories = grouped.keys.filter { if case .repository = $0 { true } else { false } }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return ([Section.attention, .authored, .reviews] + repositories + [.other, .removed]).compactMap { section in
            guard let entries = grouped[section] else { return nil }
            return Group(section: section, rows: entries.map { ($0.index, $0.item, $0.live?.details) })
        }
    }
}
