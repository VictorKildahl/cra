import CoreGraphics
import Foundation

/// A folder preview's rows: one for each tab, and one for each Split View with all its panes, as the open folder
/// shows it (https://github.com/crabrowser/cra/discussions/2488).
public struct FolderPreviewEntry: Equatable, Sendable, Identifiable {
    public struct Pane: Equatable, Sendable, Identifiable {
        public var id: UUID
        public var title: String
        public var url: String
        public var lastVisit: Date
        public var unread: Bool

        public init(id: UUID, title: String, url: String, lastVisit: Date, unread: Bool) {
            self.id = id
            self.title = title
            self.url = url
            self.lastVisit = lastVisit
            self.unread = unread
        }
    }

    public struct Split: Equatable, Sendable {
        public var id: UUID
        /// The name given with Rename….
        public var name: String?
        /// The pane used last.
        public var focus: UUID?

        public init(id: UUID, name: String?, focus: UUID?) {
            self.id = id
            self.name = name
            self.focus = focus
        }
    }

    /// The tab, or the split.
    public let id: UUID
    public let panes: [Pane]
    public let name: String?
    /// The tab a click shows.
    public let opens: UUID

    public var isSplit: Bool { panes.count > 1 }
    public var lastVisit: Date { panes.map(\.lastVisit).max() ?? .distantPast }
    public var unread: Bool { panes.contains(where: \.unread) }

    /// What the row reads, side by side. More than two titles don't fit beside their icons.
    public var titles: [String] {
        if let name { return [name] }
        return panes.count > 2 ? [L10n.plural("%lld Tabs", panes.count)] : panes.map(\.title)
    }

    /// The row's menu item that archives it. The menu bar's Archive is a noun with the same English, so this one has a
    /// key of its own.
    public static var archiveTitle: String {
        L10n.lookup(L10n.key("Archive menu action"), english: L10n.tr("Archive"))
    }

    /// The tooltip: every whole title, a split's one to a line under its name.
    public var tip: String { ([name].compactMap { $0 } + panes.map(\.title)).joined(separator: "\n") }

    /// `tabs` in sidebar order, each with the split it is a pane of. Most recently used first.
    public static func rows(_ tabs: [(pane: Pane, split: Split?)]) -> [FolderPreviewEntry] {
        var order: [UUID] = []
        var groups: [UUID: (split: Split?, panes: [Pane])] = [:]
        for t in tabs {
            let key = t.split?.id ?? t.pane.id
            if groups[key] == nil { order.append(key) }
            groups[key, default: (t.split, [])].panes.append(t.pane)
        }
        return order.compactMap { groups[$0] }.compactMap { g -> FolderPreviewEntry? in
            guard let first = g.panes.first else { return nil }
            guard let split = g.split, g.panes.count > 1 else { return .init(id: first.id, panes: [first], name: nil, opens: first.id) }
            let focus = split.focus.flatMap { f in g.panes.contains { $0.id == f } ? f : nil }
            return .init(id: split.id, panes: g.panes, name: split.name.flatMap { $0.isEmpty ? nil : $0 }, opens: focus ?? first.id)
        }
        .sorted { $0.lastVisit > $1.lastVisit }
    }

    /// Whether the preview's search finds the row: every word in its name, or in any pane's title or address.
    public func matches(_ query: String) -> Bool {
        let hay = ([name ?? ""] + panes.flatMap { [$0.title, $0.url] }).joined(separator: " ").lowercased()
        return query.lowercased().split(separator: " ").allSatisfy { hay.contains($0) }
    }

    /// The widths of a row's titles in `room`: each its own when they fit, else a short one its own and the rest an
    /// even share of what is left.
    public static func widths(of titles: [CGFloat], room: CGFloat, gap: CGFloat) -> [CGFloat] {
        var left = max(0, room - gap * CGFloat(max(0, titles.count - 1)))
        var out = titles
        for (done, i) in titles.indices.sorted(by: { titles[$0] < titles[$1] }).enumerated() {
            out[i] = min(titles[i], left / CGFloat(titles.count - done))
            left -= out[i]
        }
        return out
    }
}
