import CraCore
import Testing

/// Pages Chromium opens in a window of its own, which Cra opens as its tabs (#907).
struct StrayPagePlacementTests {
    /// A ⇧-clicked link in an incognito window with Shift-click Peek off is Chromium's new window on
    /// the off-the-record profile (no profile folder). It opened in a normal window, on the normal profile's history
    /// and cookies: it stays in incognito, in a new incognito window as Chrome's ⇧-click does.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/907"))
    func aPageFromIncognitoStaysInIncognito() {
        #expect(StrayPagePlacement.place(profile: nil) == .incognitoWindow)
    }

    /// A normal profile's page (an extension's window, Chrome's own new window) opens as a tab on that profile.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/907"))
    func aProfilesPageOpensOnItsProfile() {
        #expect(StrayPagePlacement.place(profile: "Default") == .tab(profile: "Default"))
        #expect(StrayPagePlacement.place(profile: "Profile 3") == .tab(profile: "Profile 3"))
    }
}
