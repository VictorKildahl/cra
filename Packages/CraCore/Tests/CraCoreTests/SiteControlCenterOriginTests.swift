import CraCore
import Foundation
import Testing

/// When a window's open Site Control Center closes by itself (#23, #2565).
struct SiteControlCenterOriginTests {
    private let space = UUID(), tab = UUID()

    /// ⌃Tab with it open left it over the new tab, with the last tab's site (giladgd, #2565).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2565"))
    func anotherTabClosesIt() {
        let origin = SiteControlCenterOrigin(space: space, tab: tab)
        #expect(!origin.stays(space: space, tab: UUID()))
        #expect(!origin.stays(space: space, tab: nil))
        #expect(!SiteControlCenterOrigin(space: space, tab: nil).stays(space: space, tab: tab))
    }

    /// Its extensions are the space's profile's, so another space closes it, also with the same tab (a favorite).
    @Test func anotherSpaceClosesIt() {
        #expect(!SiteControlCenterOrigin(space: space, tab: tab).stays(space: UUID(), tab: tab))
    }

    /// Anything else that refreshes the window leaves it open.
    @Test func theSameTabKeepsIt() {
        #expect(SiteControlCenterOrigin(space: space, tab: tab).stays(space: space, tab: tab))
        #expect(SiteControlCenterOrigin(space: space, tab: nil).stays(space: space, tab: nil))
    }
}
