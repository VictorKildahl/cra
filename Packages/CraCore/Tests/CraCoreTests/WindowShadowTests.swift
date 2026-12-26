import CraCore
import CoreGraphics
import Testing

/// Power saving mode drops the shadow of a see-through window only (#1068).
struct WindowShadowTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func powerSavingDropsASeeThroughWindowsShadow() {
        #expect(!WindowShadow.casts(seeThrough: true, powerSaving: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func everyOtherWindowKeepsItsShadow() {
        // As Arc's: by default every window casts one, and an opaque one keeps it in power saving mode too.
        #expect(WindowShadow.casts(seeThrough: true, powerSaving: false))
        #expect(WindowShadow.casts(seeThrough: false, powerSaving: false))
        #expect(WindowShadow.casts(seeThrough: false, powerSaving: true))
    }
}

/// A window is opaque from what it draws, not from its theme (#1068).
struct WindowOpacityTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func aFlatFillIsOpaque() {
        #expect(WindowOpacity.opaque(backdrop: .solidInactive, swiping: false, hasSolidBackground: false))
        #expect(WindowOpacity.opaque(backdrop: .solidReduced, swiping: false, hasSolidBackground: false))
        #expect(WindowOpacity.opaque(backdrop: nil, swiping: false, hasSolidBackground: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func aLiveBlurIsNot() {
        #expect(!WindowOpacity.opaque(backdrop: .solidActive, swiping: false, hasSolidBackground: false))
        #expect(!WindowOpacity.opaque(backdrop: SidebarBackdrop(source: .desktopTint, dim: 1, liftTop: 0, liftBottom: 0),
                                      swiping: false, hasSolidBackground: false))
        #expect(!WindowOpacity.opaque(backdrop: SidebarBackdrop(source: .none, dim: 0.9, liftTop: 0, liftBottom: 0),
                                      swiping: false, hasSolidBackground: false))
        #expect(!WindowOpacity.opaque(backdrop: nil, swiping: false, hasSolidBackground: false))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func aSwipeIsNot() {
        #expect(!WindowOpacity.opaque(backdrop: .solidInactive, swiping: true, hasSolidBackground: true))
    }

    /// Nothing is behind a full-screen window: its sidebar draws the desktop tint, under the glass (Translucent sidebar)
    /// and under a one-colour theme alike. See-through, it made a sidebar drag hold the Mac with a beachball, as the
    /// window server hit-tested its pixels one by one.
    @Test
    func aFullScreenWindowIsOpaque() {
        let glass = SidebarGlass.backdrop(dark: true, fullscreen: true, reduceTransparency: false, tintAvailable: true)
        #expect(glass.source == .desktopTint)
        #expect(WindowOpacity.opaque(backdrop: glass, swiping: false, hasSolidBackground: false, fullScreen: true))
        let oneColour = SidebarBackdrop.resolve(
            solid: true, active: true, fullscreen: true, reduceTransparency: false, tintAvailable: true,
            vibrant: .init(dim: 0.5, liftTop: 0.2, liftBottom: 0.2, dimInactive: 1, liftInactive: 0.8))
        #expect(oneColour.source == .desktopTint)
        #expect(WindowOpacity.opaque(backdrop: oneColour, swiping: false, hasSolidBackground: false, fullScreen: true))
        // The material path (no CABackdropLayer) draws no backdrop of its own.
        #expect(WindowOpacity.opaque(backdrop: nil, swiping: false, hasSolidBackground: false, fullScreen: true))
    }

    /// In a window the glass shows the desktop behind it, so the window stays see-through.
    @Test
    func aWindowedGlassStaysSeeThrough() {
        let glass = SidebarGlass.backdrop(dark: true, fullscreen: false, reduceTransparency: false, tintAvailable: true)
        #expect(glass.source == .blur)
        #expect(!WindowOpacity.opaque(backdrop: glass, swiping: false, hasSolidBackground: false, fullScreen: false))
    }
}

/// A see-through window's shadow is drawn once, under it, not redrawn by macOS on every change on screen (#1068).
struct WindowShadowKindTests {
    /// #1559: Mission Control recomputed the system shadow of a see-through window at every size of its animation,
    /// which an older Intel GPU couldn't keep up with; the drawn one is a fixed picture.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"), .bug("https://github.com/crabrowser/cra/issues/1559"))
    func aSeeThroughWindowsShadowIsDrawnOnce() {
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false) == .drawn)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func anOpaqueWindowKeepsTheSystemShadow() {
        #expect(WindowShadow.kind(seeThrough: false, powerSaving: false, fullScreen: false) == .system)
        #expect(WindowShadow.kind(seeThrough: false, powerSaving: true, fullScreen: false) == .system)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func powerSavingStillDropsIt() {
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: true, fullScreen: false) == .none)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func aLiveResizeKeepsTheSystemShadow() {
        // It follows each frame of the drag; drawn, it would trail the window's edge by one. Power saving still drops it.
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, liveResize: true) == .system)
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: true, fullScreen: false, liveResize: true) == .none)
    }

    /// #2673: the drawn shadow's window came back at full size as the window started out of the Dock, and the window
    /// trailed behind it. macOS moves its own shadow with the window, so that one is on from the way in to the way out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2673"))
    func aWindowGoingToOrFromTheDockHasTheSystemShadow() {
        for minor in [3, 4] {
            #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, inDock: true,
                                      macOSMajor: 27, macOSMinor: minor) == .system)
        }
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, inDock: true) == .system)
        #expect(WindowShadow.kind(seeThrough: false, powerSaving: false, fullScreen: false, inDock: true) == .system)
        // Power saving still drops it, and back from the Dock it is drawn again.
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: true, fullScreen: false, inDock: true) == .none)
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, inDock: false) == .drawn)
    }

    /// #2673: macOS 27.3 seems to say the window is back as it starts out of the Dock, about 0.5 s before it lands. The
    /// system's shadow stays on until it surely has, and through a second trip begun before that.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2673"))
    func theWindowHasLandedBeforeItsShadowIsDrawnAgain() {
        var trip = WindowDockTrip()
        #expect(!trip.inDock(at: 0))
        trip.willMinimize()
        #expect(trip.inDock(at: 0) && trip.inDock(at: 3600))
        trip.didDeminimize(at: 100)
        #expect(trip.inDock(at: 100) && trip.inDock(at: 100.6))
        #expect(!trip.inDock(at: 101))
        trip.didDeminimize(at: 200)
        trip.willMinimize()
        #expect(trip.inDock(at: 202))
    }

    /// #1672: on macOS 27.0 to 27.2 the drawn shadow's window lightened what was behind it in a hard-edged box, taller
    /// under the key window, instead of darkening it. There the window keeps the system's shadow; power saving still
    /// drops it. (Victor, 18 Dec 2026: 27.0 to 27.2 only; 27.3 draws it again, `macOS27_3DrawsTheShadowAgain`.)
    @Test(.bug("https://github.com/crabrowser/cra/issues/1672"))
    func macOS27KeepsTheSystemShadow() {
        for minor in 0...2 {
            #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, macOSMajor: 27, macOSMinor: minor) == .system)
            #expect(WindowShadow.kind(seeThrough: true, powerSaving: true, fullScreen: false, macOSMajor: 27, macOSMinor: minor) == .none)
            #expect(WindowShadow.kind(seeThrough: false, powerSaving: false, fullScreen: false, macOSMajor: 27, macOSMinor: minor) == .system)
            #expect(!WindowShadow.drawsShadow(macOSMajor: 27, macOSMinor: minor))
        }
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, macOSMajor: 27) == .system)
        // macOS 26, where it was fitted, keeps drawing it (#1068).
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, macOSMajor: 26) == .drawn)
        #expect(!WindowShadow.drawsShadow(macOSMajor: 27))
        #expect(WindowShadow.drawsShadow(macOSMajor: 26))
    }

    /// #2266: macOS 27.3 draws the drawn shadow's window as it should (no light box, none under a maximized window
    /// either; aerialascent on #1672), and with the system's shadow an idle, see-through window kept WindowServer at 30
    /// to 65 % of the GPU (#1068's cost, back on 27). From 27.3 on, a see-through window's shadow is drawn once again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2266"))
    func macOS27_3DrawsTheShadowAgain() {
        for (major, minor) in [(27, 3), (27, 4), (27, 10), (28, 0)] {
            #expect(WindowShadow.drawsShadow(macOSMajor: major, macOSMinor: minor), "\(major).\(minor)")
            #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, macOSMajor: major, macOSMinor: minor) == .drawn)
            // As on 26: power saving drops it, an opaque window, full screen and a live resize keep the system's.
            #expect(WindowShadow.kind(seeThrough: true, powerSaving: true, fullScreen: false, macOSMajor: major, macOSMinor: minor) == .none)
            #expect(WindowShadow.kind(seeThrough: false, powerSaving: false, fullScreen: false, macOSMajor: major, macOSMinor: minor) == .system)
            #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: true, macOSMajor: major, macOSMinor: minor) == .system)
            #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: false, liveResize: true,
                                      macOSMajor: major, macOSMinor: minor) == .system)
        }
    }

    /// #1688: a maximized window on macOS 27 showed a see-through band between its bottom edge and the shadow, wider
    /// with Translucent sidebar on. That band was the drawn shadow's window (#1672). With the sidebar translucent or not,
    /// a see-through window there casts the system's shadow, so no window of Cra's own stands under it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1688"))
    func aMaximizedWindowOnMacOS27HasNoBandUnderIt() {
        for seeThrough in [true, false] {
            #expect(WindowShadow.kind(seeThrough: seeThrough, powerSaving: false, fullScreen: false, macOSMajor: 27) == .system)
            #expect(WindowShadow.kind(seeThrough: seeThrough, powerSaving: false, fullScreen: false, liveResize: true,
                                      macOSMajor: 27) == .system)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func fullScreenDrawsNone() {
        // macOS draws no shadow round a full-screen window; the system's is left to it.
        #expect(WindowShadow.kind(seeThrough: true, powerSaving: false, fullScreen: true) == .system)
    }
}

struct DrawnShadowLookTests {
    @Test
    func keyWindowMatchesTheNativeTopEdge() {
        // At the top midpoint, the blur and Retina feather under the outline, then AppKit's
        // finished edge (8-bit alpha, macOS 27.3.1). Use the captured backdrop across OS versions.
        let samples = [(false, 1.0, 18.0, 54), (false, 2.0, 24.0, 70),
                       (true, 1.0, 33.0, 239), (true, 2.0, 37.0, 239)]
        for (dark, scale, backdrop, native) in samples {
            let look = DrawnShadowLook.look(active: true, dark: dark, scale: scale)
            let ring = (look.ringOpacity * 255).rounded()
            let edge = ring + backdrop * (1 - ring / 255)
            #expect(Int(edge.rounded()) == native)
        }
    }

    @Test
    func onlyTheKeyDarkWindowAtOneXHasASolidCorner() {
        for active in [true, false] {
            for scale in [1.0, 2.0] {
                let light = DrawnShadowLook.look(active: active, dark: false, scale: scale)
                let dark = DrawnShadowLook.look(active: active, dark: true, scale: scale)
                #expect(light.corner == .plain)
                #expect(dark.corner == (active && scale == 1 ? .solid : .blended))
            }
        }
    }

    @Test
    func lightSoftensTheShadowWithoutMovingIt() {
        for active in [true, false] {
            let light = DrawnShadowLook.look(active: active, dark: false, scale: 2)
            let dark = DrawnShadowLook.look(active: active, dark: true, scale: 2)
            #expect(light.opacity < dark.opacity)
            #expect(light.ringOpacity < dark.ringOpacity)
            #expect(light.frame(around: .zero) == dark.frame(around: .zero))
            #expect(light.drop == dark.drop && light.blur == dark.blur)
        }
    }

    /// #2688: in Light the active window had Dark's outline, 0.93 opaque, so a see-through window stood in a sharp black
    /// line that went away when another app was in front (1.0.4, macOS 15). Light's is a faint one, active or not.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2688"))
    func lightHasNoBlackLineRoundTheWindow() {
        for scale in [1.0, 2.0] {
            for active in [true, false] {
                let light = DrawnShadowLook.look(active: active, dark: false, scale: scale)
                #expect(light.ringOpacity <= 0.25, "active \(active), \(scale)x")
            }
            #expect(DrawnShadowLook.look(active: true, dark: true, scale: scale).ringOpacity > 0.9)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func theShadowReachesAsFarAsTheSystems() {
        // What screencapture -l adds round a 1400x900 window: 112 px each side, 76 above, 148 below on a 2x screen.
        let frame = DrawnShadowLook.active.frame(around: CGRect(x: 100, y: 200, width: 1400, height: 900))
        #expect(frame == CGRect(x: 44, y: 126, width: 1512, height: 1012))
        #expect(DrawnShadowLook.look(active: false) == .inactive)
        #expect(DrawnShadowLook.inactive.frame(around: .zero).width == 68)
    }

    /// Any window that reaches into the menu bar gives it a solid backing from the desktop picture (macOS 26, measured
    /// with a clear click-through window 10 and 38 pt in; one that only touches it leaves it see-through). The shadow
    /// reaches 38 pt above the window, more than the 24-37 pt menu bar, so a window right under it changed the menu bar
    /// (Discord, 14 Dec 2026). The shadow's window stops at the menu bar; what it cuts off was under the menu bar anyway.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func theShadowStaysOutOfTheMenuBar() {
        let look = DrawnShadowLook.active
        // A window right under a 33 pt menu bar on a 1117 pt screen: it stops at the bottom of the menu bar.
        let window = CGRect(x: 100, y: 184, width: 1400, height: 900)
        let frame = look.frame(around: window, under: 1084)
        #expect(frame == CGRect(x: 44, y: 110, width: 1512, height: 974))
        // 10 pt lower: 28 of the 38 pt above would still reach in, so it stops there too.
        #expect(look.frame(around: window.offsetBy(dx: 0, dy: -10), under: 1084).maxY == 1084)
        // Lower than the shadow reaches: all of it, as before.
        let low = window.offsetBy(dx: 0, dy: -300)
        #expect(look.frame(around: low, under: 1084) == look.frame(around: low))
        // The bottom and sides never move, so the image is laid out from the same corner.
        #expect(frame.minY == look.frame(around: window).minY)
        // It never cuts into the window itself.
        #expect(look.frame(around: window.offsetBy(dx: 0, dy: 20), under: 1084).maxY == window.maxY + 20)
    }

    /// #1696: with a Cra window a little under the menu bar, the menu bar turned more opaque, with a faint bar along its
    /// bottom, while Cra was the active app (0.1.71). The active window's shadow reaches 38 pt above it and the inactive
    /// one's 26 pt; both now stop at the menu bar's bottom, whichever app is in front.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1696"))
    func neitherLookReachesIntoTheMenuBar() {
        // A window 14 pt under a menu bar that ends at 1084.
        let window = CGRect(x: 100, y: 170, width: 1400, height: 900)
        for look in [DrawnShadowLook.active, .inactive] {
            #expect(look.frame(around: window).maxY > 1084)
            #expect(look.frame(around: window, under: 1084).maxY == 1084)
            #expect(look.frame(around: window, under: 1084).minY == look.frame(around: window).minY)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
    func theMenuBarEndsWhereItIsDrawn() {
        // Shown all the time: the screen's top less what visibleFrame leaves out above.
        #expect(DrawnShadowLook.menuBarBottom(screenTop: 1117, visibleTop: 1084, menuBarHeight: 33) == 1084)
        // Hidden until the pointer goes up (visibleFrame reaches the top): where it shows when it comes down.
        #expect(DrawnShadowLook.menuBarBottom(screenTop: 1117, visibleTop: 1117, menuBarHeight: 33) == 1084)
        // A screen without a menu bar of its own (Displays have separate Spaces off, not the main one).
        #expect(DrawnShadowLook.menuBarBottom(screenTop: 1117, visibleTop: 1117, menuBarHeight: 0) == 1117)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1068"))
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

/// A window without the system's shadow draws the light line macOS draws inside the edge with it (#1881).
struct WindowRimTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1881"))
    func aWindowWithoutTheSystemShadowDrawsTheLine() {
        #expect(WindowRim.drawn(kind: .drawn, fullScreen: false))
        #expect(WindowRim.drawn(kind: .none, fullScreen: false))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1881"))
    func theSystemShadowAndFullScreenBringNone() {
        // The system's shadow brings its own line: a second one would show twice as bright.
        #expect(!WindowRim.drawn(kind: .system, fullScreen: false))
        #expect(!WindowRim.drawn(kind: .none, fullScreen: true))
        #expect(!WindowRim.drawn(kind: .drawn, fullScreen: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1881"))
    func theLineIsTheSystems() {
        // Measured at 2x on macOS 26: 67 over a body of 20 (Dark, key), 62 over 20 (Dark, not key), 237 over 235 (Light).
        #expect(WindowRim.look(dark: true, active: true) == WindowRim(white: 0.2, width: 1))
        #expect(WindowRim.look(dark: true, active: false) == WindowRim(white: 0.18, width: 1))
        #expect(WindowRim.look(dark: false, active: true) == WindowRim(white: 0.1, width: 0.5))
        #expect(WindowRim.look(dark: false, active: false) == WindowRim(white: 0.1, width: 0.5))
        for (dark, body, edge) in [(true, 20.0, 67.0), (false, 235.0, 237.0)] {
            let rim = WindowRim.look(dark: dark, active: true)
            #expect(abs(body + rim.white * (255 - body) - edge) < 1.5)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2673"))
    func theLineIsMacOS27sOnMacOS27() {
        // A TextEdit window at 2x on macOS 27.3.1 in Dark: 53 over a body of 30 (key), 48 over 30 (not key), both 1 pt wide.
        // With macOS 26's the line jumped to twice as bright when the drawn shadow took over, a second after the Dock.
        for (active, body, edge) in [(true, 30.0, 53.0), (false, 30.0, 48.0), (true, 40.0, 61.0), (false, 40.0, 57.0)] {
            let rim = WindowRim.look(dark: true, active: active, macOSMajor: 27)
            #expect(rim.width == 1)
            #expect(abs(body + rim.white * (255 - body) - edge) < 1)
        }
        // Light was not measured there: it stays as it is.
        #expect(WindowRim.look(dark: false, active: true, macOSMajor: 27) == WindowRim.look(dark: false, active: true))
        #expect(WindowRim.look(dark: true, active: true, macOSMajor: 26) == WindowRim(white: 0.2, width: 1))
    }
}
