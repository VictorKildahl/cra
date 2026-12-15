import Foundation

/// Arc's developer bar address edited in place (giladgd's Arc 1.17x captures on #942, 15 Dec 2026; GitHub #1736):
/// a click puts the caret where it lands and lists nothing; the first edit drops the suggestions across the card (the
/// panel ⌘L opens over the bar, DeveloperBarPanel). Leaving the field without Return keeps what was typed on the bar,
/// for the tab and the address it was typed over; Escape puts the address back, and so does switching to another tab
/// and coming back.
public enum DeveloperAddressEdit {
    /// How an edit of the bar's address ended.
    public enum Ending: Equatable, Sendable {
        /// Return: what was typed loads.
        case commit
        /// Escape, or the bar showing another tab or kind of page.
        case cancel
        /// The keys went elsewhere (a click into the page, another window): Arc keeps the text.
        case blur
    }

    /// What the bar keeps after a blur: the text, for the tab and the address it was typed over.
    public struct Draft: Equatable, Sendable {
        public let tabID: UUID
        public let url: String
        public let text: String

        public init(tabID: UUID, url: String, text: String) {
            self.tabID = tabID
            self.url = url
            self.text = text
        }
    }

    /// The click that focuses the field lists nothing; an edit that changes the text does.
    public static func opensSuggestions(text: String, startedWith: String) -> Bool { text != startedWith }

    /// What an edit leaves on the bar: only a blur keeps text, and only text that differs from the address and isn't
    /// empty (an emptied field shows the address again).
    public static func draft(after ending: Ending, text: String, tabID: UUID?, url: String, shownURL: String) -> Draft? {
        guard ending == .blur, let tabID else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, text != shownURL, text != url else { return nil }
        return Draft(tabID: tabID, url: url, text: text)
    }

    /// The draft still shown when the bar shows `tabID` at `url`: a tab switch or a load drops it for good, so coming
    /// back to the tab shows its address.
    public static func kept(_ draft: Draft?, tabID: UUID?, url: String) -> Draft? {
        guard let draft, draft.tabID == tabID, draft.url == url else { return nil }
        return draft
    }
}
