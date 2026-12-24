import Testing
@testable import CraCore

@Suite("The keyboard after a window closes over a Picture in Picture video") struct KeysAfterCloseTests {
    static let video = KeysAfterClose.Window(isVideo: true, isClosing: false, onScreenHere: true, takesKeys: false, isPanel: false)
    static let browser = KeysAfterClose.Window(isVideo: false, isClosing: false, onScreenHere: true, takesKeys: true, isPanel: false)
    static func browser(_ change: (inout KeysAfterClose.Window) -> Void) -> KeysAfterClose.Window { var w = browser; change(&w); return w }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2530"))
    func theNextBrowserWindowTakesThemNotTheVideo() {
        let closing = Self.browser { $0.isClosing = true }
        #expect(KeysAfterClose.next([Self.video, closing, Self.browser, Self.browser], appActive: true, someWindowHasKeys: false) == 2)
    }

    @Test func itPassesWindowsThatCantTakeThem() {
        let windows = [Self.video, Self.browser { $0.takesKeys = false }, Self.browser { $0.onScreenHere = false }, Self.browser { $0.isPanel = true }]
        #expect(KeysAfterClose.next(windows, appActive: true, someWindowHasKeys: false) == nil)
        #expect(KeysAfterClose.next(windows + [Self.browser], appActive: true, someWindowHasKeys: false) == 4)
    }

    // macOS picks right by itself then, and Cra behind another app stays there.
    @Test func withoutAVideoOrWithTheKeysTakenItsMacOSs() {
        #expect(KeysAfterClose.next([Self.browser], appActive: true, someWindowHasKeys: false) == nil)
        #expect(KeysAfterClose.next([Self.video, Self.browser], appActive: true, someWindowHasKeys: true) == nil)
        #expect(KeysAfterClose.next([Self.video, Self.browser], appActive: false, someWindowHasKeys: false) == nil)
    }
}
