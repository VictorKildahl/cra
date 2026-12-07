import CraCore
import Testing

/// A WebKit video and a Chromium one each kept their own Picture in Picture window (#1309): the newer one now
/// replaces the older across engines, as Chromium's replaces its own.
struct PictureInPictureOneAtATimeTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1309"))
    func aVideoFromTheOtherEngineTakesTheWindow() {
        #expect(PictureInPictureOneAtATime.leaves(.webKit, when: .chromium))
        #expect(PictureInPictureOneAtATime.leaves(.chromium, when: .webKit))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1309"))
    func webKitKeepsOneAndChromiumReplacesItsOwn() {
        #expect(PictureInPictureOneAtATime.leaves(.webKit, when: .webKit))
        #expect(!PictureInPictureOneAtATime.leaves(.chromium, when: .chromium))
    }
}
