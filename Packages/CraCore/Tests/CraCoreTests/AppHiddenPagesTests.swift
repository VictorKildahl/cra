import CraCore
import Testing

/// Pages shown in Cra's windows stop drawing while Cra is hidden (#1912).
struct AppHiddenPagesTests {
    /// Hidden (⌘H), a shown page's view is hidden as a background tab's is, so it draws nothing and its document is
    /// hidden, as in Chrome; shown again, it draws. A page in a video's own full-screen Space is left to that Space.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1912"))
    func aShownPageIsHiddenWhileCraIsHidden() {
        #expect(AppHiddenPages.viewHidden(appHidden: true, inOwnSpace: false))
        #expect(!AppHiddenPages.viewHidden(appHidden: false, inOwnSpace: false))
        #expect(!AppHiddenPages.viewHidden(appHidden: true, inOwnSpace: true))
    }
}
