import Testing
@testable import CraCore

/// A macOS 27.0 beta's remote view threw while Cra attached its PiP overlay, and Cra quit
/// (crash-pip-attach-exception). Now the attach is tried again, and Chromium gets its window back if it never takes.
struct PictureInPictureAttachTests {
    @Test(.bug(id: "crash-pip-attach-exception")) func aThrowIsTriedAgainSoon() {
        #expect(PictureInPictureAttach.afterFailure(1) == .retry(after: 0.1))
        #expect(PictureInPictureAttach.afterFailure(2) == .retry(after: 0.2))
    }

    @Test(.bug(id: "crash-pip-attach-exception")) func chromiumGetsItsWindowBackAfterAboutThreeSeconds() {
        var waited = 0.0
        var failures = 1
        while case .retry(let after) = PictureInPictureAttach.afterFailure(failures) {
            waited += after
            failures += 1
        }
        #expect(failures == PictureInPictureAttach.attempts)
        #expect(waited > 2 && waited < 4)
        #expect(PictureInPictureAttach.afterFailure(failures + 5) == .giveBack)
    }
}
