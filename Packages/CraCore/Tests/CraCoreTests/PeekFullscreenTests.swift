import CraCore
import Testing

struct PeekFullscreenTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1642"))
    func littleWindowKeepsOwnFullscreenBehaviour() {
        for fullscreen in [false, true] {
            for hasPage in [false, true] {
                for closing in [false, true] {
                    #expect(
                        PeekFullscreen.action(isPeek: false, fullscreen: fullscreen, hasPage: hasPage, closing: closing)
                            == .littleWindow(fullscreen: fullscreen)
                    )
                }
            }
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1642"))
    func peekEnteringFullscreenPromotesOnlyWhenOpenWithPage() {
        #expect(
            PeekFullscreen.action(isPeek: true, fullscreen: true, hasPage: true, closing: false)
                == .promoteAndEnterFullscreen
        )
        #expect(
            PeekFullscreen.action(isPeek: true, fullscreen: true, hasPage: false, closing: false)
                == .exitPageFullscreen
        )
        #expect(
            PeekFullscreen.action(isPeek: true, fullscreen: true, hasPage: true, closing: true)
                == .exitPageFullscreen
        )
        #expect(
            PeekFullscreen.action(isPeek: true, fullscreen: true, hasPage: false, closing: true)
                == .exitPageFullscreen
        )
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1642"))
    func peekLeavingFullscreenResetsOnly() {
        for hasPage in [false, true] {
            for closing in [false, true] {
                #expect(
                    PeekFullscreen.action(isPeek: true, fullscreen: false, hasPage: hasPage, closing: closing)
                        == .resetOnly
                )
            }
        }
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1642"))
    func adoptedPageFullscreenSkipsWebKitAndNonFullscreen() {
        #expect(AdoptedPageFullscreen.shouldSync(inPageFullscreen: true, isWebKit: false))
        #expect(!AdoptedPageFullscreen.shouldSync(inPageFullscreen: true, isWebKit: true))
        #expect(!AdoptedPageFullscreen.shouldSync(inPageFullscreen: false, isWebKit: false))
        #expect(!AdoptedPageFullscreen.shouldSync(inPageFullscreen: false, isWebKit: true))
    }
}
