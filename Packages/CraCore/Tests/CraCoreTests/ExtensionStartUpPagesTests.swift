import CraCore
import Foundation
import Testing

/// Extensions' start-up pages: dropped in a profile's first 10 s, from its own load (#1558).
struct ExtensionStartUpPagesTests {
    let launch = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test func aWelcomePageAtLaunchIsDropped() {
        let pages = ExtensionStartUpPages(launchedAt: launch, hasNewExtension: false)
        #expect(pages.drops(profile: "Default", at: launch + 3, alreadyOpen: false))
        #expect(!pages.drops(profile: "Default", at: launch + 10, alreadyOpen: false), "a page opened later is the extension's own doing")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1558"))
    func aProfileThatLoadsLaterHasItsOwnTenSeconds() {
        var pages = ExtensionStartUpPages(launchedAt: launch, hasNewExtension: false)
        pages.profileLoaded("Profile B1", at: launch + 60)
        #expect(pages.drops(profile: "Profile B1", at: launch + 62, alreadyOpen: false))
        #expect(!pages.drops(profile: "Profile B1", at: launch + 71, alreadyOpen: false))
        #expect(!pages.drops(profile: "Default", at: launch + 62, alreadyOpen: false), "Default's ten seconds are the launch's")
        #expect(!pages.drops(profile: "Profile C2", at: launch + 62, alreadyOpen: false), "a profile not heard loading has the launch's")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1558"))
    func aNewExtensionsPageOpensOncePerAddress() {
        var pages = ExtensionStartUpPages(launchedAt: launch, hasNewExtension: true)
        pages.profileLoaded("Profile B1", at: launch + 60)
        #expect(!pages.drops(profile: "Default", at: launch + 2, alreadyOpen: false))
        #expect(pages.drops(profile: "Profile B1", at: launch + 61, alreadyOpen: true))
        #expect(!pages.drops(profile: "Profile B1", at: launch + 61, alreadyOpen: false))
    }

    @Test func offTheRecordCountsFromLaunch() {
        let pages = ExtensionStartUpPages(launchedAt: launch, hasNewExtension: false)
        #expect(pages.drops(profile: nil, at: launch + 1, alreadyOpen: false))
        #expect(!pages.drops(profile: nil, at: launch + 11, alreadyOpen: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1558"))
    func whatThePersonAsksAnExtensionForIsKept() {
        var pages = ExtensionStartUpPages(launchedAt: launch, hasNewExtension: false)
        pages.profileLoaded("Profile B1", at: launch + 60)
        pages.extensionUsed(profile: "Profile B1", at: launch + 63)
        #expect(!pages.drops(profile: "Profile B1", at: launch + 64, alreadyOpen: false), "a toolbar click right after the space opened")
        #expect(pages.drops(profile: "Default", at: launch + 2, alreadyOpen: false), "another profile's use counts for that one only")
        pages.extensionUsed(profile: "Default", at: launch + 1)
        #expect(!pages.drops(profile: "Default", at: launch + 2, alreadyOpen: false), "at launch too")
    }

    @Test func aUseBeforeTheProfileLoadedDoesntCount() {
        var pages = ExtensionStartUpPages(launchedAt: launch, hasNewExtension: false)
        pages.extensionUsed(profile: "Profile B1", at: launch + 5)
        pages.profileLoaded("Profile B1", at: launch + 60)
        #expect(pages.drops(profile: "Profile B1", at: launch + 61, alreadyOpen: false))
    }
}
