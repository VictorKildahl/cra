import CraCore
import Foundation
import Testing

/// The sidebar's backdrop layer through activation, fullscreen and Reduce Transparency (GitHub #156).
struct SidebarBackdropTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1404"))
    func floatingCoverIsOpaqueUnlessGlassIsEnabled() {
        let regular = SidebarBackdrop.floatingCover(dark: true, glass: false, reduced: false, lift: 0.15)
        let glass = SidebarBackdrop.floatingCover(dark: true, glass: true, reduced: false, lift: 0)
        let reduced = SidebarBackdrop.floatingCover(dark: true, glass: true, reduced: true, lift: 0)
        #expect(regular.alpha == 1)
        #expect(regular.white > 0.20 && regular.white < 1)
        #expect(glass.alpha < regular.alpha && glass.alpha > 0)
        #expect(reduced.alpha == 1)
        for dark in [false, true] {
            for lift in [0.0, 0.15, 0.35] {
                #expect(SidebarBackdrop.floatingCover(dark: dark, glass: false, reduced: false, lift: lift).alpha == 1)
            }
        }
    }

    let vibrant = SidebarBackdrop.Vibrant(dim: 0.36, liftTop: 0.35, liftBottom: 0.37, dimInactive: 1, liftInactive: 0.28)

    func resolve(solid: Bool, active: Bool = true, fullscreen: Bool = false, reduce: Bool = false, tint: Bool = true) -> SidebarBackdrop {
        SidebarBackdrop.resolve(solid: solid, active: active, fullscreen: fullscreen, reduceTransparency: reduce, tintAvailable: tint, vibrant: vibrant)
    }

    /// An inactive window's solid sidebar keeps no capture under its flat fill, as AppKit's material
    /// doesn't, so no stale capture shows for a frame on activation (#132).
    @Test(.bug("https://github.com/crabrowser/cra/issues/132"))
    func solidThemesBlurWhileActiveAndGoFlatWhileInactive() {
        #expect(resolve(solid: true) == SidebarBackdrop(source: .blur, dim: 0.30, liftTop: 0.26, liftBottom: 0.26))
        #expect(resolve(solid: true, active: false) == SidebarBackdrop(source: .none, dim: 1, liftTop: 0.83, liftBottom: 0.83))
    }

    /// What a solid sidebar shows under its colour over a plain backdrop (0–255): the capture through the
    /// black dim, then the white lift.
    func material(_ b: SidebarBackdrop, over backdrop: Double) -> Double {
        backdrop * (1 - b.dim) * (1 - b.liftTop) + 255 * b.liftTop
    }

    /// A one-colour space on Light is drawn over Arc's light material, on Dark over its dark one, as Arc
    /// draws it under View ▸ Appearance ▸ Light or Dark (offline Arc, 17 Nov 2026, navy, red and pastel
    /// over white and black: light 166 + 0.315 · backdrop, dark 63 + 0.529 · backdrop, each within
    /// 1/255; inactive flat 252 and 207). Cra drew every space over the dark one, so Light and Dark looked the same and a Light
    /// space came out darker and less see-through than Arc's (#455).
    @Test(.bug("https://github.com/crabrowser/cra/issues/455"))
    func solidThemesOnLightUseArcsLightMaterial() {
        let light = SidebarBackdrop.resolve(solid: true, active: true, fullscreen: false, reduceTransparency: false,
                                            tintAvailable: true, vibrant: vibrant, lightMaterial: true)
        #expect(light.source == .blur)
        #expect(abs(material(light, over: 0) - 166) < 3)
        #expect(abs(material(light, over: 255) - (166 + 0.315 * 255)) < 3)
        let dark = resolve(solid: true)
        #expect(abs(material(dark, over: 0) - 63) < 4)
        #expect(abs(material(dark, over: 255) - (63 + 0.529 * 255)) < 4)
        // Inactive, both are flat: Arc's 252 on Light, 207–212 on Dark.
        let inactive = SidebarBackdrop.resolve(solid: true, active: false, fullscreen: false, reduceTransparency: false,
                                               tintAvailable: true, vibrant: vibrant, lightMaterial: true)
        #expect(inactive.source == .none && abs(material(inactive, over: 128) - 252) < 3)
        #expect(abs(material(resolve(solid: true, active: false), over: 128) - 210) < 4)
        // Only solid themes take the light material; light vibrant themes keep their own calibration.
        #expect(SidebarBackdrop.resolve(solid: false, active: true, fullscreen: false, reduceTransparency: false,
                                        tintAvailable: true, vibrant: vibrant, lightMaterial: true) == resolve(solid: false))
        // Full screen swaps the capture for the desktop tint on either material.
        #expect(SidebarBackdrop.resolve(solid: true, active: true, fullscreen: true, reduceTransparency: false,
                                        tintAvailable: true, vibrant: vibrant, lightMaterial: true).source == .desktopTint)
    }

    /// A light pastel one-colour space at full intensity, "Translucent sidebar" off, macOS Light: the wallpaper still
    /// shows faintly through the sidebar (a red shape behind it read as a pink blob), as it does in Arc. Arc's sidebar is
    /// its NSVisualEffectView with the colour over it at solidAlpha(1) = 0.742, over the light material that passes
    /// 0.315 of what is behind the window (offline Arc, 17 Nov 2026, pastel among the colours), so about 8 % of the
    /// wallpaper's contrast comes through at the slider's end; Cra draws the same. Only Accessibility ▸ Display ▸ Reduce
    /// transparency makes Arc's sidebar opaque (#156), and Cra's with it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1390"))
    func lightOneColourAtFullIntensityPassesArcsShareOfTheWallpaper() {
        func light(reduce: Bool) -> SidebarBackdrop {
            SidebarBackdrop.resolve(solid: true, active: true, fullscreen: false, reduceTransparency: reduce,
                                    tintAvailable: true, vibrant: vibrant, lightMaterial: true)
        }
        let alpha = SpaceTheme.solidAlpha(intensity: 1)
        #expect(abs(alpha - 0.742) < 0.005, "the slider's end is Arc's 0.742, not 1")
        // The reporter's wallpaper: a red shape (green 80) on light blue (green 225), seen through a pastel pink.
        func seen(_ b: SidebarBackdrop, over wallpaper: Double) -> Double { alpha * 0xD5 + (1 - alpha) * material(b, over: wallpaper) }
        let passed = seen(light(reduce: false), over: 225) - seen(light(reduce: false), over: 80)
        #expect(abs(passed - (1 - alpha) * 0.315 * 145) < 1.5, "Arc's share of the wallpaper: about 12 levels")
        #expect(passed > 8)
        // Reduce transparency: flat, nothing of the wallpaper.
        let reduced = light(reduce: true)
        #expect(reduced.source == .none)
        #expect(abs(seen(reduced, over: 225) - seen(reduced, over: 80)) < 0.001)
    }

    /// An inactive window on macOS Dark: Arc 1.174.3 (offline, 27 Nov 2026, macOS 26.7 on Dark, View ▸ Appearance on
    /// Automatic and on Dark alike, another app in front, window and screen captures equal) lays a one-colour space and
    /// a dark gradient over a flat dark grey, about 25 and 28, so the sidebar goes darker when the window loses focus.
    /// Cra laid them over 212, so its sidebar went lighter instead, the opposite of Arc (#876). A light gradient stays
    /// over about 210, as before, and so does everything on macOS Light (17 Nov: 207).
    @Test(.bug("https://github.com/crabrowser/cra/issues/876"))
    func inactiveDarkThemesGoDarkOnMacOSDark() {
        func inactive(macOSDark: Bool, oneColour: Bool = false, darkGradient: Bool = false, lightMaterial: Bool = false) -> SidebarBackdrop {
            SidebarBackdrop.resolve(solid: true, active: false, fullscreen: false, reduceTransparency: false, tintAvailable: true,
                                    vibrant: vibrant, lightMaterial: lightMaterial, darkGradient: darkGradient,
                                    oneColour: oneColour, macOSDark: macOSDark)
        }
        // What Arc showed: navy #26456B at 0.8 (α 0.63) read 33/53/77; #666789 / #7F6589 at 0.8 read 75/75/96 at the
        // top, and at 0.3 (α 0.355) 54/54/67. Each is the colour at α over the grey below.
        let navy = inactive(macOSDark: true, oneColour: true)
        #expect(navy.source == .none)
        let ground = material(navy, over: 0)
        for (c, seen) in zip([0x26, 0x45, 0x6B], [33, 53, 77]) {
            #expect(abs(0.63 * Double(c) + 0.37 * ground - Double(seen)) < 2)
        }
        let gradient = inactive(macOSDark: true, darkGradient: true)
        #expect(gradient.source == .none)
        let gradientGround = material(gradient, over: 0)
        for (c, seen) in zip([0x66, 0x67, 0x89], [75, 75, 96]) {
            #expect(abs(0.63 * Double(c) + 0.37 * gradientGround - Double(seen)) < 2)
        }
        for (c, seen) in zip([0x66, 0x67, 0x89], [54, 54, 67]) {
            #expect(abs(0.355 * Double(c) + 0.645 * gradientGround - Double(seen)) < 2)
        }
        // Darker than the active material over any backdrop (40 + 0.35 · backdrop on macOS Dark), as in the reporter's
        // recording of Arc.
        #expect(ground < 40 && gradientGround < 40)
        // Unchanged: a light gradient (#6CBAD9 / #7F7EDC read 146/193/215, about 210 below), the light material,
        // and macOS Light.
        #expect(abs(material(inactive(macOSDark: true), over: 128) - 210) < 4)
        #expect(inactive(macOSDark: true, oneColour: true, lightMaterial: true) == SidebarBackdrop.solidInactiveLight)
        #expect(inactive(macOSDark: false, oneColour: true) == SidebarBackdrop.solidInactive)
        #expect(inactive(macOSDark: false, darkGradient: true) == SidebarBackdrop.solidInactive)
        // Reduce transparency doesn't change.
        #expect(SidebarBackdrop.resolve(solid: true, active: false, fullscreen: false, reduceTransparency: true, tintAvailable: true,
                                        vibrant: vibrant, oneColour: true, macOSDark: true) == SidebarBackdrop.solidReduced)
    }

    /// An active window on macOS Dark: Arc 1.174 (offline, 28 Nov 2026, macOS 26 on Dark, View ▸ Appearance on Automatic)
    /// draws a one-colour space over a dark material, about 35 + 0.35 · backdrop, not the 63 + 0.529 · backdrop measured
    /// on 17 Nov (with macOS on Light). Read off screen captures with a plain white or black
    /// window behind Arc: black at full intensity (α 0.742) 9 over black and 32 over white, black at 0.5 (α 0.465) 18 and
    /// 68, navy #26456B at full 42/60/86 and 66/83/110. Cra drew them over the lighter material, so at full intensity
    /// its sidebar came out lighter than Arc's and passed half as much again of the desktop (#876, "even with the
    /// slider all the way up it still appears semi-translucent"). Arc's doesn't go opaque either: 23/255 between a white
    /// and a black backdrop at full intensity.
    @Test(.bug("https://github.com/crabrowser/cra/issues/876"))
    func activeOneColourOnMacOSDarkUsesTheDarkMaterial() {
        func active(macOSDark: Bool, oneColour: Bool = true, lightMaterial: Bool = false) -> SidebarBackdrop {
            SidebarBackdrop.resolve(solid: true, active: true, fullscreen: false, reduceTransparency: false, tintAvailable: true,
                                    vibrant: vibrant, lightMaterial: lightMaterial, oneColour: oneColour, macOSDark: macOSDark)
        }
        let b = active(macOSDark: true)
        #expect(b.source == .blur)
        // Black at full intensity and at 0.5, over a black and a white backdrop.
        for (alpha, overBlack, overWhite) in [(SpaceTheme.solidAlpha(intensity: 1), 9.0, 32.0),
                                              (SpaceTheme.solidAlpha(intensity: 0.5), 18.0, 68.0)] {
            #expect(abs((1 - alpha) * material(b, over: 0) - overBlack) < 2.5)
            #expect(abs((1 - alpha) * material(b, over: 255) - overWhite) < 2.5)
        }
        // How much of the backdrop shows through at full intensity: Arc 23/255, Cra had 35.
        let a1 = SpaceTheme.solidAlpha(intensity: 1)
        #expect(abs((1 - a1) * (material(b, over: 255) - material(b, over: 0)) - 23) < 2)
        // Full screen still swaps in the desktop tint.
        #expect(SidebarBackdrop.resolve(solid: true, active: true, fullscreen: true, reduceTransparency: false, tintAvailable: true,
                                        vibrant: vibrant, oneColour: true, macOSDark: true).source == .desktopTint)
        // Unchanged: macOS Light, the light material (Arc's View ▸ Appearance ▸ Light), and a light gradient.
        #expect(active(macOSDark: false) == SidebarBackdrop.solidActive)
        #expect(active(macOSDark: true, lightMaterial: true) == SidebarBackdrop.solidActiveLight)
        #expect(active(macOSDark: true, oneColour: false) == SidebarBackdrop.solidActive)
    }

    /// Arc's editor saves every theme with `translucencyStyle` light, which keeps the lighter material on macOS Dark
    /// (Arc 1.178.2, 22 Dec 2026): 64 + 0.515 · backdrop in front, about 207 behind another app. #666666 at 0.6 read
    /// 153 behind (giladgd, #2363, where Cra read 66), and ikoshura's own Arc read 72 with #1A1A1A at 1, docked (#1304).
    /// An imported theme keeps the style Arc saved.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2363"))
    func aSpaceMadeInTheEditorKeepsArcsLighterGreyOnMacOSDark() throws {
        func docked(_ theme: SpaceTheme, active: Bool) -> SidebarBackdrop {
            let t = theme.resolved(systemDark: true)
            return SidebarBackdrop.resolve(solid: true, active: active, fullscreen: false, reduceTransparency: false, tintAvailable: false,
                                           vibrant: vibrant, darkGradient: t.dockedOnDarkGradientGrey, oneColour: t.dockedOnDarkGrey,
                                           macOSDark: true)
        }
        for (hex, value, intensity, seen) in [("#666666", 0x66, 0.6, 153.0), ("#1A1A1A", 0x1A, 1, 72)] {
            for appearance in ["dark", "auto"] {
                let theme = SpaceThemeVariants.theme(key: [hex], intensity: intensity, noise: 0, appearance: appearance)
                let alpha = SpaceTheme.solidAlpha(intensity: intensity)
                #expect(abs(alpha * Double(value) + (1 - alpha) * material(docked(theme, active: false), over: 0) - seen) < 4, "\(hex) \(appearance)")
                let front = docked(theme, active: true)
                #expect(abs(material(front, over: 0) - 64) < 4 && abs(material(front, over: 255) - 195) < 5, "\(hex) \(appearance)")
            }
        }
        let pair = SpaceThemeVariants.theme(key: ["#666789", "#7F6589"], intensity: 0.8, noise: 0, appearance: "dark")
        #expect(docked(pair, active: false) == .solidInactive && docked(pair, active: true) == .solidActive)

        // Imported: no pad colours. Saved dark or without a style it stays on the dark grey (#876), saved light it doesn't.
        var imported = SpaceTheme(colors: ["#26456B", "#26456B"], intensity: 0.8, noise: 0, appearance: "dark", solid: true)
        #expect(docked(imported, active: false) == .solidInactiveDark && docked(imported, active: true) == .solidActiveDarkOneColour)
        imported.lightTranslucency = true
        #expect(docked(imported, active: false) == .solidInactive)
    }

    /// The material follows the space's Light or Dark, as Arc's follows its own appearance, and Auto
    /// follows macOS, as Arc on Automatic does (#455).
    @Test(.bug("https://github.com/crabrowser/cra/issues/455"))
    func materialFollowsTheSpacesAppearance() {
        let light = SpaceThemeVariants.theme(key: ["#26456B"], intensity: 0.8, noise: 0, appearance: "light")
        let dark = SpaceThemeVariants.theme(key: ["#26456B"], intensity: 0.8, noise: 0, appearance: "dark")
        let auto = SpaceThemeVariants.theme(key: ["#26456B"], intensity: 0.8, noise: 0, appearance: "auto")
        for systemDark in [false, true] {
            #expect(light.usesLightMaterial(systemDark: systemDark))
            #expect(!dark.usesLightMaterial(systemDark: systemDark))
            #expect(auto.usesLightMaterial(systemDark: systemDark) == !systemDark)
        }
        // A navy space on Light keeps white text: the material changes, not the colour's own reading.
        #expect(light.isDark && dark.isDark)
    }

    /// In full screen the desktop tint takes the capture's place, which reads black there (#83, #132).
    @Test(.bug("https://github.com/crabrowser/cra/issues/83"), .bug("https://github.com/crabrowser/cra/issues/132"))
    func fullscreenSwapsTheBlurForTheDesktopTint() {
        #expect(resolve(solid: true, fullscreen: true).source == .desktopTint)
        #expect(resolve(solid: false, fullscreen: true).source == .desktopTint)
        // Without CAChameleonLayer the blur stays.
        #expect(resolve(solid: true, fullscreen: true, tint: false).source == .blur)
        #expect(resolve(solid: true, active: false, fullscreen: true).source == .none)
    }

    /// Under Reduce transparency the sidebar is one flat fill, active or not, windowed or full screen,
    /// like Arc's (#156).
    @Test(.bug("https://github.com/crabrowser/cra/issues/156"))
    func reduceTransparencyNeverShowsACapture() {
        for solid in [true, false] {
            for active in [true, false] {
                for fullscreen in [true, false] {
                    let b = resolve(solid: solid, active: active, fullscreen: fullscreen, reduce: true)
                    #expect(b.source == .none)
                    #expect(b.dim == 1)
                }
            }
        }
        // Solid: Arc's opaque grey under the space colour, darker than the inactive fill, and the
        // same while inactive, so neither an activation nor a Space swipe steps.
        #expect(resolve(solid: true, reduce: true) == SidebarBackdrop.solidReduced)
        #expect(resolve(solid: true, active: false, fullscreen: true, reduce: true) == SidebarBackdrop.solidReduced)
        #expect(SidebarBackdrop.solidReduced.liftTop < SidebarBackdrop.solidInactive.liftTop)
        // Light vibrant: the inactive look, active or not.
        #expect(resolve(solid: false, reduce: true) == resolve(solid: false, active: false))
        #expect(resolve(solid: false, active: false, reduce: true) == resolve(solid: false, active: false))
    }

    /// Light vibrant themes keep their calibration through the backdrop changes (#83).
    @Test(.bug("https://github.com/crabrowser/cra/issues/83"))
    func lightVibrantThemesKeepTheirCalibration() {
        #expect(resolve(solid: false) == SidebarBackdrop(source: .blur, dim: 0.36, liftTop: 0.35, liftBottom: 0.37))
        #expect(resolve(solid: false, active: false) == SidebarBackdrop(source: .none, dim: 1, liftTop: 0.28, liftBottom: 0.28))
    }

    /// The floating sidebar lays a one-colour space and a dark gradient on macOS Dark on the docked sidebar's ground, as
    /// Arc's does: #1A1A1A at full intensity reads Arc's 28 with the window inactive, where Cra's panel read 38 over its
    /// own material and 15 % white (ikoshura, macOS 27.2.1, Arc 1.176.1; #1304).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1304"))
    func floatingSidebarTakesTheDockedGroundOnMacOSDark() {
        func ground(active: Bool, oneColour: Bool = true, darkGradient: Bool = false, macOSDark: Bool = true,
                    lightMaterial: Bool = false, glass: Bool = false, reduce: Bool = false, solid: Bool = true) -> SidebarBackdrop? {
            SidebarBackdrop.floatingGround(solid: solid, glass: glass, active: active, reduceTransparency: reduce,
                                           lightMaterial: lightMaterial, darkGradient: darkGradient, oneColour: oneColour,
                                           macOSDark: macOSDark)
        }
        func docked(active: Bool, oneColour: Bool = true, darkGradient: Bool = false) -> SidebarBackdrop {
            SidebarBackdrop.resolve(solid: true, active: active, fullscreen: false, reduceTransparency: false, tintAvailable: false,
                                    vibrant: vibrant, darkGradient: darkGradient, oneColour: oneColour, macOSDark: true)
        }
        for active in [false, true] {
            #expect(ground(active: active) == docked(active: active))
            #expect(ground(active: active, oneColour: false, darkGradient: true) == docked(active: active, oneColour: false, darkGradient: true))
        }
        // What the reporter sampled: #1A1A1A at full intensity, the window behind another app.
        let alpha = SpaceTheme.solidAlpha(intensity: 1)
        let inactive = try! #require(ground(active: false))
        #expect(inactive.source == .none)
        #expect(abs(alpha * 0x1A + (1 - alpha) * material(inactive, over: 0) - 28) < 2.5)
        // In front, over the reporter's dark page (about 55 under the panel): Arc's 29–33, where Cra read 39.
        let active = try! #require(ground(active: true))
        #expect(active.source == .blur)
        let seen = alpha * 0x1A + (1 - alpha) * material(active, over: 55)
        #expect(seen > 27 && seen < 34)
        // Unchanged: macOS Light, the light material, a light gradient, Reduce transparency, the translucent sidebar
        // and themes not drawn over the material.
        #expect(ground(active: false, macOSDark: false) == nil)
        #expect(ground(active: false, lightMaterial: true) == nil)
        #expect(ground(active: false, oneColour: false) == nil)
        #expect(ground(active: false, reduce: true) == nil)
        #expect(ground(active: false, glass: true) == nil)
        #expect(ground(active: false, solid: false) == nil)
    }

    /// The hidden sidebar's panel drops its lift under Reduce transparency: Arc's darker panel (#156).
    @Test(.bug("https://github.com/crabrowser/cra/issues/156"))
    func floatingSidebarDropsItsLiftUnderReduceTransparency() {
        #expect(SidebarBackdrop.floatingLift(dark: false, reduceTransparency: false, lift: 0.35) == 0.35)
        #expect(SidebarBackdrop.floatingLift(dark: false, reduceTransparency: true, lift: 0.35) == 0)
        #expect(SidebarBackdrop.floatingLift(dark: true, reduceTransparency: false, lift: 0.35) == 0.15)
        #expect(SidebarBackdrop.floatingLift(dark: true, reduceTransparency: true, lift: 0.35) == 0.15)
    }

    /// AppKit's material follows its window, not the app (GitHub #156): a window restored from the Dock
    /// is miniaturized and holds neither key nor main for the whole genie, although the app is active.
    @Test(.bug("https://github.com/crabrowser/cra/issues/156"))
    func activeLookFollowsTheWindowLikeAppKit() {
        #expect(SidebarBackdrop.windowActive(appActive: true, miniaturized: false, holdsKeyOrMain: true))
        // Restore from the Dock: the app activates first, the window becomes main at the end.
        #expect(!SidebarBackdrop.windowActive(appActive: true, miniaturized: true, holdsKeyOrMain: false))
        // Minimized while the app stays active, or another window of the app in front.
        #expect(!SidebarBackdrop.windowActive(appActive: true, miniaturized: false, holdsKeyOrMain: false))
        // Another app in front: the window stays main but the app isn't active.
        #expect(!SidebarBackdrop.windowActive(appActive: false, miniaturized: false, holdsKeyOrMain: true))
    }

    /// A full screen window keeps AppKit's active appearance while its Space slides away (GitHub #156):
    /// the app resigns active and the window loses key and main, but the material stays active.
    @Test(.bug("https://github.com/crabrowser/cra/issues/156"))
    func fullScreenWindowKeepsAppKitsActiveAppearance() {
        #expect(SidebarBackdrop.windowActive(appActive: false, miniaturized: false, holdsKeyOrMain: false, activeAppearance: true))
        // A page window holding key: AppKit's answer for the parent may be off, Cra's rule still counts.
        #expect(SidebarBackdrop.windowActive(appActive: true, miniaturized: false, holdsKeyOrMain: true, activeAppearance: false))
        // Minimized wins.
        #expect(!SidebarBackdrop.windowActive(appActive: true, miniaturized: true, holdsKeyOrMain: true, activeAppearance: true))
        #expect(!SidebarBackdrop.windowActive(appActive: false, miniaturized: false, holdsKeyOrMain: false, activeAppearance: false))
    }

    /// An extension's popup with the keys over the window makes it inactive, as Arc's popup does to the window under it
    /// (#2130): the window still holds main and AppKit's appearance still says active, and neither counts then.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2130"))
    func extensionPopupWithTheKeysMakesTheWindowInactive() {
        #expect(!SidebarBackdrop.windowActive(appActive: true, miniaturized: false, holdsKeyOrMain: true, extensionPopupHoldsKeys: true))
        #expect(!SidebarBackdrop.windowActive(appActive: true, miniaturized: false, holdsKeyOrMain: true, activeAppearance: true,
                                              extensionPopupHoldsKeys: true))
        // Closed, or in another window: the window's own state again.
        #expect(SidebarBackdrop.windowActive(appActive: true, miniaturized: false, holdsKeyOrMain: true, extensionPopupHoldsKeys: false))
    }

    /// cra.log names the backdrop's source, the window state and the dim on each change (#83, #132),
    /// and Reduce transparency (#156).
    @Test(.bug("https://github.com/crabrowser/cra/issues/83"), .bug("https://github.com/crabrowser/cra/issues/132"), .bug("https://github.com/crabrowser/cra/issues/156"))
    func logLineNamesTheState() {
        #expect(resolve(solid: true).logLine(active: true, reduceTransparency: false) == "blur, active, dim 0.30")
        #expect(resolve(solid: true, fullscreen: true).logLine(active: true, reduceTransparency: false) == "desktop tint, active, dim 0.30")
        #expect(resolve(solid: true, active: false).logLine(active: false, reduceTransparency: false) == "flat, inactive, dim 1.00")
        #expect(resolve(solid: true, reduce: true).logLine(active: true, reduceTransparency: true) == "flat, active, dim 1.00, reduce transparency")
    }

    /// With macOS's Reduce transparency on, nothing behind the window shows through the sidebar, whatever the
    /// theme and its intensity, with Translucent sidebar on or off, active or not, windowed or in full screen:
    /// the material is one opaque fill under the space's colours, as Arc's NSVisualEffectView is. Without it,
    /// Arc's own sidebar lets the desktop through even at full intensity (a one-colour space at α 0.742 over
    /// a material that passes half of it), and so does Cra's. Asked for as an "opaque sidebar" option (#888).
    @Test(.bug("https://github.com/crabrowser/cra/issues/888"))
    func reduceTransparencyLetsNothingThrough() {
        for solid in [true, false] {
            for active in [true, false] {
                for fullscreen in [true, false] {
                    for (light, darkGradient, oneColour, macOSDark) in [(false, false, false, false), (true, false, false, false),
                                                                        (false, true, false, true), (false, false, true, true)] {
                        let b = SidebarBackdrop.resolve(solid: solid, active: active, fullscreen: fullscreen, reduceTransparency: true,
                                                        tintAvailable: true, vibrant: vibrant, lightMaterial: light,
                                                        darkGradient: darkGradient, oneColour: oneColour, macOSDark: macOSDark)
                        #expect(b.source == .none && b.dim == 1, "solid \(solid) active \(active) fullscreen \(fullscreen): \(b)")
                        // Over black and over white, the sidebar's ground is the same.
                        #expect(material(b, over: 0) == material(b, over: 255))
                    }
                }
            }
        }
        for dark in [true, false] {
            for fullscreen in [true, false] {
                let glass = SidebarGlass.backdrop(dark: dark, fullscreen: fullscreen, reduceTransparency: true, tintAvailable: true)
                #expect(glass.source == .none && glass.dim == 1)
            }
        }
        // Without it, an active window's sidebar shows what is behind, as Arc's does.
        #expect(resolve(solid: true).source == .blur)
        #expect(SidebarGlass.backdrop(dark: true, fullscreen: false, reduceTransparency: false, tintAvailable: true).source == .blur)
    }
}

/// The floating sidebar's edge (GitHub #1219): Arc's dark floating sidebar draws a 1 pt white line just inside its
/// rounded edge, measured at #696773 over a white page and #5d5864 over black, about 30 %. Cra drew none, so in
/// dark mode the panel ran into the page with no outline.
struct FloatingSidebarEdgeTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1219"))
    func darkFloatingSidebarDrawsArcsOutline() {
        #expect(SidebarBackdrop.floatingEdgeAlpha(dark: true) == 0.30)
        #expect(SidebarBackdrop.floatingEdgeWidth == 1)
    }

    /// Arc's light floating sidebar isn't measured yet, so the light one stays as it was.
    @Test func lightFloatingSidebarKeepsNoOutline() {
        #expect(SidebarBackdrop.floatingEdgeAlpha(dark: false) == 0)
    }

    /// GitHub #1277: the line is now on by default, but it is a line some people do not want around their sidebar.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1277"))
    func theOutlineCanBeTurnedOff() {
        #expect(SidebarBackdrop.floatingEdgeAlpha(dark: true, enabled: false) == 0)
        #expect(SidebarBackdrop.floatingEdgeAlpha(dark: false, enabled: false) == 0)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1277"))
    func theSwitchIsOnByDefaultAndOlderSettingsKeepTheLine() throws {
        #expect(AppSettings().floatingSidebarOutline)
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(older.floatingSidebarOutline)

        var settings = AppSettings()
        settings.floatingSidebarOutline = false
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.floatingSidebarOutline == false)
    }
}

/// The floating sidebar follows the theme editor's Light and Dark as the docked one does (GitHub #1144).
struct FloatingSidebarMaterialTests {
    /// The report: with the sidebar hidden and out over the page, the editor's sun and moon changed nothing in it.
    /// A dark colour on Light goes over the light material, a light colour on Dark over the dark one.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1144"))
    func lightAndDarkPickTheFloatingPanelsMaterial() {
        #expect(!SidebarBackdrop.floatingMaterialDark(paletteDark: true, overMaterial: true, lightMaterial: true))
        #expect(SidebarBackdrop.floatingMaterialDark(paletteDark: false, overMaterial: true, lightMaterial: false))
        #expect(SidebarBackdrop.floatingMaterialDark(paletteDark: true, overMaterial: true, lightMaterial: false))
        #expect(!SidebarBackdrop.floatingMaterialDark(paletteDark: false, overMaterial: true, lightMaterial: true))
    }

    /// An opaque or vibrant theme (a preset, an Arc import) keeps the material its own darkness picks.
    @Test func otherThemesKeepTheirOwnDarkness() {
        for lightMaterial in [false, true] {
            #expect(SidebarBackdrop.floatingMaterialDark(paletteDark: true, overMaterial: false, lightMaterial: lightMaterial))
            #expect(!SidebarBackdrop.floatingMaterialDark(paletteDark: false, overMaterial: false, lightMaterial: lightMaterial))
        }
    }
}

/// The opaque base under the floating sidebar's capture of the page.
struct FloatingSidebarGroundBaseTests {
    /// #1689: Arc's floating sidebar is faintly tinted by the page behind it. PR #1608's opaque base, kept under the
    /// live capture for as long as the panel was out, hid that capture, so Cra's panel was flat grey over any page.
    /// The base covers only the reveal, while the capture may not have drawn yet, and is gone once the panel is out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1689"))
    func theBaseCoversOnlyTheReveal() {
        #expect(SidebarBackdrop.floatingGroundBase(live: true, settled: false) == 1)
        #expect(SidebarBackdrop.floatingGroundBase(live: true, settled: true) == 0)
        // The flat inactive look and a hidden ground draw no capture, so they have no base either way.
        #expect(SidebarBackdrop.floatingGroundBase(live: false, settled: false) == 0)
        #expect(SidebarBackdrop.floatingGroundBase(live: false, settled: true) == 0)
        // It leaves within half a second of the slide ending, and doesn't snap.
        #expect(SidebarBackdrop.floatingGroundBaseHold + SidebarBackdrop.floatingGroundBaseFade <= 0.5)
        #expect(SidebarBackdrop.floatingGroundBaseFade > 0)
    }

    /// Arc's floating sidebar slides in already tinted by the page; Cra's base stayed for the whole slide and half a second
    /// after, a flat grey panel that took the tint late (#1689, the reporter's video of 1.0.1). It now covers only the
    /// capture's first frames: past the spring's 0.025 s start and a frame more, gone before the panel lands (~0.115 s).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1689"))
    func theBaseIsGoneWhileThePanelStillSlides() {
        #expect(SidebarBackdrop.floatingGroundBaseHold >= 0.04)
        #expect(SidebarBackdrop.floatingGroundBaseHold + SidebarBackdrop.floatingGroundBaseFade <= 0.12)
        #expect(SidebarBackdrop.floatingGroundBaseFade > 0)
    }
}
