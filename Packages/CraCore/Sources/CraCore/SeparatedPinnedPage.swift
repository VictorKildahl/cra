import Foundation

/// What happens to a pinned tab's live page when "Separate From Pinned Tab" (⌘-click on its
/// favicon while navigated away) moves it to a new Today tab (GitHub #2457).
/// Arc hands the live page over to the new Today tab so DOM state, scroll position, form input,
/// sessionStorage and back/forward history survive without reloading, while the pinned tab loads
/// its home URL fresh.
public enum SeparatedPinnedPage: String, Equatable, Sendable {
    /// Move the pinned tab's live page to the separated Today tab; the pinned tab opens its home page fresh.
    case handOver = "hand over"
    /// Nothing live can move (no page yet, asleep/discarded, closed, or a `beforeunload` close
    /// dialog is pending on that page): let the separated Today tab load the URL fresh.
    case loadFresh = "load fresh"

    /// `pinnedPage`: the pinned tab's current runtime state, nil when it has no page.
    public static func decide(pinnedPage: (live: Bool, askingBeforeClose: Bool)?) -> SeparatedPinnedPage {
        guard let page = pinnedPage, page.live, !page.askingBeforeClose else { return .loadFresh }
        return .handOver
    }
}
