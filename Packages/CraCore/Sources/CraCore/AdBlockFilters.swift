import Foundation

/// One's own ad block filters: where Edit Ad Block Filters… (the command bar; Duro on Discord, 23 Dec 2026) opens them,
/// and what the editor in Settings ▸ Privacy ▸ Block lists ▸ Advanced… starts with and keeps.
public enum AdBlockFilters {
    public enum Destination: Equatable, Sendable {
        /// My filters on the Block lists sheet, its editor open.
        case myFilters
        /// uBlock Origin's own My filters page.
        case page(String)
        /// Settings ▸ Privacy ▸ Ad blocker: uBlock Origin is chosen but not installed, so there are no filters to edit yet.
        case adBlockerSetting
    }

    /// The filters of the ad blocker in use. With both copies of uBlock Origin the one from its releases is the one on
    /// (UBlockOrigin.switches).
    public static func destination(for choice: AdBlocker, copies: UBlockOrigin.Copies) -> Destination {
        guard choice == .uBlockOrigin else { return .myFilters }
        switch copies {
        case .none: return .adBlockerSetting
        case .old: return .page(filtersPage(UBlockOrigin.webStoreID))
        case .current, .both: return .page(filtersPage(UBlockOrigin.extensionID))
        }
    }

    /// uBlock Origin's dashboard opens on the pane its address names (its dashboard.js).
    private static func filtersPage(_ id: String) -> String { "chrome-extension://\(id)/dashboard.html#1p-filters.html" }

    /// What the editor opens with: the saved filters and an empty line after them for the next one.
    public static func draft(of saved: String?) -> String {
        guard let saved, !saved.isEmpty else { return "" }
        return saved.hasSuffix("\n") ? saved : saved + "\n"
    }

    /// What an editor's text is saved as: without the empty lines at its end, nil when there is nothing in it.
    public static func saved(from draft: String) -> String? {
        var text = Substring(draft)
        while let last = text.last, last.isWhitespace { text.removeLast() }
        return text.isEmpty ? nil : String(text)
    }

    /// Something to save: the text isn't what is saved already, empty lines at the end aside.
    public static func isChanged(_ draft: String, from saved: String?) -> Bool {
        Self.saved(from: draft) != Self.saved(from: saved ?? "")
    }
}
