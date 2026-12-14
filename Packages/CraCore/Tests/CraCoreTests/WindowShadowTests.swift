import CraCore
import CoreGraphics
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

/// A see-through window's shadow is drawn once, under it, not redrawn by macOS on every change on screen (#1068).
struct WindowShadowKindTests {
    /// #1559: Mission Control recomputed the system shadow of a see-through window at every size of its animation,
    /// which an older Intel GPU couldn't keep up with; the drawn one is a fixed picture.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"), .bug("https://github.com/VictorKildahl/cra/issues/1559"))
    func aSeeThroughWindowsShadowIsDrawnOnce() {
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false) == .drawn)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func anOpaqueWindowKeepsTheSystemShadow() {
        #expect(WindowShadow.kind(seeThrough: false, powerSaving: false, fullScreen: false) == .system)
        #expect(WindowShadow.kind(seeThrough: false, powerSaving: true, fullScreen: false) == .system)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func powerSavingStillDropsIt() {
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: true, fullScreen: false) == .none)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func aLiveResizeKeepsTheSystemShadow() {
        // It follows each frame of the drag; drawn, it would trail the window's edge by one. Power saving still drops it.
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, liveResize: true) == .system)
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: true, fullScreen: false, liveResize: true) == .none)
    }

    /// #1672: on macOS 27 the drawn shadow's window lightened what was behind it in a hard-edged box, taller under the
    /// key window, instead of darkening it. There the window keeps the system's shadow; power saving still drops it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1672"))
    func macOS27KeepsTheSystemShadow() {
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, macOSMajor: 27) == .system)
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, macOSMajor: 28) == .system)
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: true, fullScreen: false, macOSMajor: 27) == .none)
        #expect(WindowShadow.kind(seeThrough: false, powerSaving: false, fullScreen: false, macOSMajor: 27) == .system)
        // macOS 26, where it was fitted, keeps drawing it (#1068).
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, macOSMajor: 26) == .drawn)
        #expect(!WindowShadow.drawsShadow(macOSMajor: 27))
        #expect(WindowShadow.drawsShadow(macOSMajor: 26))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func fullScreenDrawsNone() {
        // macOS draws no shadow round a full-screen window; the system's is left to it.
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: true) == .system)
    }
}

struct DrawnShadowLookTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func theShadowReachesAsFarAsTheSystems() {
        // What screencapture -l adds round a 1400x900 window: 112 px each side, 76 above, 148 below on a 2x screen.
        let frame = DrawnShadowLook.active.frame(around: CGRect(x: 100, y: 200, width: 1400, height: 900))
        #expect(frame == CGRect(x: 44, y: 126, width: 1512, height: 1012))
        #expect(DrawnShadowLook.look(active: false) == .inactive)
        #expect(DrawnShadowLook.inactive.frame(around: .zero).width == 68)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1068"))
    func theImageStretchesFromItsMiddle() {
        let look = DrawnShadowLook.active
        let shape = look.shapeSize(cornerRadius: 16)
        // The corners' shadow ends before the middle: radius + reach + blur on each side.
        #expect(shape.width >= 2 * (16 + 74 + 43))
        let center = look.stretchableCenter(cornerRadius: 16)
        let width = shape.width + look.left + look.right
        #expect(abs(center.midX - (look.left + shape.width / 2) / width) < 1e-9)
        #expect(center.width > 0 && center.width < 0.01 && center.height > 0 && center.height < 0.01)
    }
}
