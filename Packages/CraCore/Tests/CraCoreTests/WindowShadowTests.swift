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

/// A window is opaque from what it draws, not from its theme (#1068).
struct WindowOpacityTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func aFlatFillIsOpaque() {
        #expect(WindowOpacity.opaque(backdrop: .solidInactive, swiping: false, hasSolidBackground: false))
        #expect(WindowOpacity.opaque(backdrop: .solidReduced, swiping: false, hasSolidBackground: false))
        #expect(WindowOpacity.opaque(backdrop: nil, swiping: false, hasSolidBackground: true))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func aLiveBlurIsNot() {
        #expect(!WindowOpacity.opaque(backdrop: .solidActive, swiping: false, hasSolidBackground: false))
        #expect(!WindowOpacity.opaque(backdrop: SidebarBackdrop(source: .desktopTint, dim: 1, liftTop: 0, liftBottom: 0),
                                      swiping: false, hasSolidBackground: false))
        #expect(!WindowOpacity.opaque(backdrop: SidebarBackdrop(source: .none, dim: 0.9, liftTop: 0, liftBottom: 0),
                                      swiping: false, hasSolidBackground: false))
        #expect(!WindowOpacity.opaque(backdrop: nil, swiping: false, hasSolidBackground: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func aSwipeIsNot() {
        #expect(!WindowOpacity.opaque(backdrop: .solidInactive, swiping: true, hasSolidBackground: true))
    }
}
