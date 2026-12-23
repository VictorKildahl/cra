import CraCore
import Foundation
import Testing

/// A restored extension page that Chromium blocked because the extension wasn't loaded yet.
struct ExtensionPageRetryTests {
    let options = "chrome-extension://abcdefghijklmnopabcdefghijklmnop/options.html#general"
    let on: (String) -> Bool = { _ in true }

    @Test(.bug("https://github.com/crabrowser/cra/issues/107"))
    func retriesWithGrowingWaits() {
        let waits = (0..<ExtensionPageRetry.attempts).map { ExtensionPageRetry.delay(url: options, errorCode: -20, attempt: $0, isOn: on) }
        #expect(waits == [0.25, 0.5, 1, 2, 4, 4])
        #expect(ExtensionPageRetry.delay(url: options, errorCode: -20, attempt: ExtensionPageRetry.attempts, isOn: on) == nil)
    }

    /// Off or removed in the tab's profile: Chromium's error page stays.
    @Test(.bug("https://github.com/crabrowser/cra/issues/107"))
    func extensionThatIsOffIsNotRetried() {
        var asked: [String] = []
        let off: (String) -> Bool = { asked.append($0); return false }
        #expect(ExtensionPageRetry.delay(url: options, errorCode: -20, attempt: 0, isOn: off) == nil)
        #expect(asked == ["abcdefghijklmnopabcdefghijklmnop"])
    }

    @Test(arguments: [
        ("https://example.com/", -20),  // an ad blocker blocked a site
        ("chrome-extension://abcdefghijklmnopabcdefghijklmnop/options.html", -105),  // another error
        ("chrome-extension:///options.html", -20),
        ("chrome://extensions", -20),
    ])
    func otherFailuresAreLeft(url: String, code: Int) {
        #expect(ExtensionPageRetry.delay(url: url, errorCode: code, attempt: 0, isOn: on) == nil)
    }

    @Test func extensionIDs() {
        #expect(ExtensionPageRetry.extensionID(of: options) == "abcdefghijklmnopabcdefghijklmnop")
        #expect(ExtensionPageRetry.extensionID(of: "https://example.com/") == nil)
    }
}

/// A new profile's first page, held by the engine until the ad filter was up, that the engine gave up on.
struct HeldPageRetryTests {
    let page = "https://example.com/"

    @Test func pageThatNeverSetOffIsAskedForAgain() {
        let waits = (0...HeldPageRetry.attempts).map { HeldPageRetry.delay(url: page, errorCode: -20, navigatingURL: nil, attempt: $0) }
        #expect(waits == [0.25, 0.25, 0.25, nil])
        #expect(HeldPageRetry.delay(url: "http://127.0.0.1:8000/a", errorCode: -20, navigatingURL: "about:blank", attempt: 0) == 0.25)
    }

    /// A filter that blocks the site itself: the page did set off, and the error stays.
    @Test func blockedSiteKeepsItsError() {
        #expect(HeldPageRetry.delay(url: page, errorCode: -20, navigatingURL: page, attempt: 0) == nil)
    }

    @Test(arguments: [("https://example.com/", -105), ("chrome-extension://abcdefghijklmnopabcdefghijklmnop/a.html", -20), ("chrome://settings", -20)])
    func otherFailuresAreLeft(url: String, code: Int) {
        #expect(HeldPageRetry.delay(url: url, errorCode: code, navigatingURL: nil, attempt: 0) == nil)
    }
}

/// The same page, focused while it was held.
struct HeldPageFocusTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/574"))
    func aPageFocusedWhileHeldIsFocusedAgainOnce() {
        var focus = HeldPageFocus()
        focus.focused(loading: false, committed: false)
        #expect(focus.waits)
        let first = focus.committed(stillFocused: true, keysElsewhere: false)
        let later = focus.committed(stillFocused: true, keysElsewhere: false)
        #expect(first)
        #expect(!later, "a later page keeps the focus itself")
    }

    @Test(arguments: [(true, false), (false, true), (true, true)])
    func aPageThatSetOffKeepsItsFocus(loading: Bool, committed: Bool) {
        var focus = HeldPageFocus()
        focus.focused(loading: loading, committed: committed)
        let again = focus.committed(stillFocused: true, keysElsewhere: false)
        #expect(!again)
    }

    @Test(arguments: [(false, false), (true, true), (false, true)])
    func keysTakenMeanwhileStay(stillFocused: Bool, keysElsewhere: Bool) {
        var focus = HeldPageFocus()
        focus.focused(loading: false, committed: false)
        let again = focus.committed(stillFocused: stillFocused, keysElsewhere: keysElsewhere)
        #expect(!again)
        #expect(!focus.waits)
    }
}
