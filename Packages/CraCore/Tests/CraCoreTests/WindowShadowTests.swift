import CraCore
import Testing

/// Power saving mode drops the shadow of a see-through window only (#1068).
struct WindowShadowTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func powerSavingDropsASeeThroughWindowsShadow() {
        #expect(!WindowShadow.casts(seeThrough: true, powerSaving: true))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func everyOtherWindowKeepsItsShadow() {
        // As Arc's: by default every window casts one, and an opaque one keeps it in power saving mode too.
        #expect(WindowShadow.casts(seeThrough: true, powerSaving: false))
        #expect(WindowShadow.casts(seeThrough: false, powerSaving: false))
        #expect(WindowShadow.casts(seeThrough: false, powerSaving: true))
    }
}
