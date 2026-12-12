import Foundation

/// One shown Settings card row as laid out: its title (nil for a row without one), the card it sits in, whether it
/// carries a picture and where it starts on the page.
public struct SettingsLaidOutRow: Equatable, Sendable {
    public var title: String?
    public var card: UUID?
    public var pictured: Bool
    public var minX: Double

    public init(title: String?, card: UUID?, pictured: Bool, minX: Double) {
        self.title = title
        self.card = card
        self.pictured = pictured
        self.minX = minX
    }
}

/// Settings rows line up (Victor, 11 Dec 2026): every row of a page starts at the same left edge, a row that hangs on
/// another (SettingsGate) included, and a card whose rows have pictures has no row without one. Rows set in under a
/// parent that had moved to General, set in under one right above them, or left as text among pictures all read as
/// misaligned.
public enum SettingsRowAlignment {
    /// What is out of line: "<row> at +24" for a row off the edge most rows start at, "<row> without a picture" for a
    /// row among pictured ones in its card. Sorted; empty when the page is in line.
    public static func problems(in rows: [SettingsLaidOutRow]) -> [String] {
        func name(_ row: SettingsLaidOutRow) -> String {
            if let title = row.title { return title }
            // A row without a title of its own is named by the card it sits in.
            let sibling = rows.first { $0.card != nil && $0.card == row.card && $0.title != nil }?.title
            return sibling.map { "a row in the card of \($0)" } ?? "a row without a title"
        }
        let edges = Dictionary(grouping: rows) { $0.minX.rounded() }
        // The edge most rows start at; on a tie, the leftmost.
        guard let edge = edges.max(by: { ($0.value.count, -$0.key) < ($1.value.count, -$1.key) })?.key else { return [] }
        var found: [String] = []
        for row in rows where row.minX.rounded() != edge {
            let off = Int(row.minX.rounded() - edge)
            found.append("\(name(row)) at \(off > 0 ? "+" : "")\(off)")
        }
        for (_, cardRows) in Dictionary(grouping: rows.filter { $0.card != nil }, by: { $0.card })
        where cardRows.contains(where: \.pictured) {
            found += cardRows.filter { !$0.pictured }.map { "\(name($0)) without a picture" }
        }
        return found.sorted()
    }
}
