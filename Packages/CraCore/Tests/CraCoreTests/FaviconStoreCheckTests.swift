import CraCore
import Foundation
import Testing

/// The same icon reported again changes nothing (#1374): Chromium reports a page's icon on every load and for each
/// candidate, and storing each again rebuilt every sidebar list and rewrote its file.
struct FaviconStoreCheckTests {
    let orange = Data([0x89, 0x50, 0x4E, 0x47, 1]), blue = Data([0x89, 0x50, 0x4E, 0x47, 2])

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1374"))
    func theSamePixelsAgainChangeNothing() {
        var check = FaviconStoreCheck()
        #expect(check.report(orange, forKey: "gitlab.com", persist: true) == .store)
        for _ in 0..<3 { #expect(check.report(orange, forKey: "gitlab.com", persist: true) == .none) }
        // Each key is its own: the tab's own, its section's and its host's are each stored once.
        #expect(check.report(orange, forKey: "gitlab.com/projects", persist: true) == .store)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1374"))
    func newPixelsAreStored() {
        var check = FaviconStoreCheck()
        _ = check.report(orange, forKey: "ci.example", persist: true)
        #expect(check.report(blue, forKey: "ci.example", persist: true) == .store)
        // Back to the first icon (a CI page's pass and fail icons): that's a change too.
        #expect(check.report(orange, forKey: "ci.example", persist: true) == .store)
        #expect(check.report(orange, forKey: "ci.example", persist: true) == .none)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1374"))
    func memoryOnlyPixelsReachTheDiskOnceAsked() {
        var check = FaviconStoreCheck()
        // An incognito page's icon is kept in memory only.
        #expect(check.report(orange, forKey: "mail.example", persist: false) == .store)
        #expect(check.report(orange, forKey: "mail.example", persist: false) == .none)
        // A normal page reports the same pixels: they're already held, so only the file is written, once.
        #expect(check.report(orange, forKey: "mail.example", persist: true) == .writeOnly)
        #expect(check.report(orange, forKey: "mail.example", persist: true) == .none)
        // An incognito page's report of pixels already on disk changes nothing either.
        #expect(check.report(orange, forKey: "mail.example", persist: false) == .none)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1374"))
    func aForgottenKeyStoresAgain() {
        var check = FaviconStoreCheck()
        _ = check.report(orange, forKey: "custom-1", persist: true)
        _ = check.report(orange, forKey: "host.example", persist: true)
        check.forget("custom-1")
        #expect(check.report(orange, forKey: "custom-1", persist: true) == .store)
        #expect(check.report(orange, forKey: "host.example", persist: true) == .none)
        // After the cache reloads from disk (an import wrote new files), every key stores again.
        check.forgetAll()
        #expect(check.report(orange, forKey: "host.example", persist: true) == .store)
    }
}
