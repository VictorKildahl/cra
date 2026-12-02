import Foundation

/// What a pinned (or favorite) tab's page does when the Today copy a split made of it comes on screen (GitHub #1113).
/// Arc keeps the session: the split shows the page the pinned tab had, with its back/forward list, its sessionStorage
/// and a sign-in only the page holds, and a playing video goes on in the split while the pinned tab sleeps (X, 4 Nov
/// 2026; Discord, 2 Dec 2026). Cra loaded the copy anew and put the pinned tab's page to sleep.
public enum SplitCopyPage: String, Equatable, Sendable {
    /// The copy takes over the pinned tab's live page; the pinned tab is left without one and loads when selected.
    case handOver = "hand over"
    /// The pinned tab's page sleeps and the copy shows its own: the copy already had a page, or the pinned tab's
    /// page is asleep or not made yet (nothing live to hand over).
    case sleep
    /// The pinned tab's page stays with it, awake: it is in Picture in Picture, which is the pinned tab's.
    case stay

    /// `pinnedPage`: the pinned tab's page in this window, nil when it has none.
    public static func decide(copyHasPage: Bool, pinnedPage: (live: Bool, pictureInPicture: Bool)?) -> SplitCopyPage {
        guard let page = pinnedPage else { return .sleep }
        if page.pictureInPicture { return .stay }
        return page.live && !copyHasPage ? .handOver : .sleep
    }
}
