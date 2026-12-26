import CraCore
import Testing

/// Where a key goes that a page in Safari's engine heard and left alone.
struct ReturnedPageKeyTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2809"))
    func aKeyThePageLeftAloneEndsAtCraNotAtTheWindow() {
        // Space, K, Return, the down arrow and Esc.
        for key: UInt16 in [49, 40, 36, 125, 53] {
            #expect(ReturnedPageKey.next(keyCode: key, pageFullscreen: false) == .cra)
        }
        #expect(ReturnedPageKey.next(keyCode: 49, pageFullscreen: true) == .cra)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2809"))
    func escStillLeavesAVideosOwnFullScreen() {
        #expect(ReturnedPageKey.next(keyCode: 53, pageFullscreen: true) == .window)
    }
}
