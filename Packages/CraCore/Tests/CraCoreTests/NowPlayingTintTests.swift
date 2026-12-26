import Foundation
import Testing
@testable import CraCore

/// Ideas #366: the now-playing cards can take the sidebar's colour instead of Arc's near-white/black.
@Suite struct NowPlayingTintTests {
    @Test func artworkGradientIsIndependentOfGlassAndPlayerStyle() throws {
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!settings.nowPlayingArtworkGradient)
        settings.nowPlayingArtworkGradient = true
        settings.liquidGlassSidebarControls = false
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(back.nowPlayingArtworkGradient)
        #expect(!back.liquidGlassSidebarControls)
        #expect(back.nowPlayingStyle == .arc)
        #expect(UsageStats.reportedSettings.contains("nowPlayingArtworkGradient"))
    }

    /// Arc's by default, an older settings.json without the key loads Arc's, and it's not reported.
    @Test func arcByDefault() throws {
        #expect(AppSettings().nowPlayingTint == .arc)
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(s.nowPlayingTint == .arc)
        #expect(UsageStats.reportedSettings.contains("nowPlayingTint"))
    }

    /// Saved and read back; a value from a newer Cra loads Arc's instead of failing the file.
    @Test func savedAndReadBack() throws {
        var s = AppSettings()
        s.nowPlayingTint = .theme
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.nowPlayingTint == .theme)
        let unknown = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"nowPlayingTint":"rainbow","translucentSidebar":true}"#.utf8))
        #expect(unknown.nowPlayingTint == .arc)
        #expect(unknown.translucentSidebar)
    }

    /// The theme fill is the sidebar's colour under a selected tab's white: it keeps the space's hue,
    /// lighter on a light space and only a little lighter on a dark one.
    @Test func themeFillIsASelectedTabOverTheSidebar() {
        let lilac = (r: 0.80, g: 0.70, b: 0.95)
        let light = NowPlayingTint.themeFill(ground: lilac, dark: false)
        #expect(abs(light.r - (0.80 * 0.26 + 0.74)) < 1e-9)
        #expect(abs(light.b - (0.95 * 0.26 + 0.74)) < 1e-9)
        #expect(light.b > light.r && light.r > light.g)   // still lilac

        let navy = (r: 0.10, g: 0.12, b: 0.30)
        let dark = NowPlayingTint.themeFill(ground: navy, dark: true)
        #expect(abs(dark.b - (0.30 * 0.87 + 0.13)) < 1e-9)
        #expect(dark.b > dark.g && dark.g > dark.r)        // still navy
        #expect(dark.r < 0.3)                              // still a dark card

        let clamped = NowPlayingTint.themeFill(ground: (r: 1.4, g: -0.2, b: 0.5), dark: true)
        #expect(clamped.r == 1 && abs(clamped.g - 0.13) < 1e-9)
    }

    /// Ady on Discord, 30 Nov 2026: under the translucent sidebar the player was an opaque grey, with Arc's colours
    /// as with the space's. There the card is glass whatever the tint: over whatever is behind the window it draws
    /// exactly the sidebar's own layers (the glass backdrop's dim and lift, the space's colour at its opacity) with
    /// a lighter white than a selected tab's on top.
    @Test func translucentSidebarMakesThePlayerGlass() throws {
        let teal = (r: 0.1, g: 0.6, b: 0.55)
        #expect(NowPlayingTint.glassOverlay(sidebarGlass: false, colour: teal, colourAlpha: 0.3, dark: true,
                                            reduceTransparency: false) == nil)
        for dark in [true, false] {
            let o = try #require(NowPlayingTint.glassOverlay(sidebarGlass: true, colour: teal, colourAlpha: 0.3,
                                                             dark: dark, reduceTransparency: false))
            #expect(o.a < 1)   // what is behind the window shows through
            let w = NowPlayingTint.glassWhite(dark: dark)
            #expect(w > 0 && w < NowPlayingTint.selectedWhite(dark: dark))
            let g = dark ? SidebarGlass.dark : SidebarGlass.light
            for behind in [0.0, 0.5, 1.0] {
                func on(_ x: Double, _ c: Double, _ a: Double) -> Double { c * a + x * (1 - a) }
                func sidebar(_ c: Double) -> Double { on(on(on(behind, 0, g.dim), 1, g.liftBottom), c, 0.3) }
                let want = (on(sidebar(teal.r), 1, w), on(sidebar(teal.g), 1, w), on(sidebar(teal.b), 1, w))
                let got = (on(behind, o.r, o.a), on(behind, o.g, o.a), on(behind, o.b, o.a))
                #expect(abs(got.0 - want.0) < 1e-9 && abs(got.1 - want.1) < 1e-9 && abs(got.2 - want.2) < 1e-9)
            }
        }
        // Reduce transparency: the glass is flat, and so is the card.
        let flat = try #require(NowPlayingTint.glassOverlay(sidebarGlass: true, colour: teal, colourAlpha: 0.3,
                                                            dark: true, reduceTransparency: true))
        #expect(flat.a == 1)
    }

    /// Ady on Discord, 30 Nov 2026, the two gaps left after the glass: in full screen the card went back to its
    /// opaque fill while the sidebar drew the desktop's tint, and Reduce transparency is the sidebar's flat glass.
    @Test func glassCardStandsOnWhatTheSidebarDoes() {
        func ground(glass: Bool = true, fullScreen: Bool = false, reduce: Bool = false,
                    capture: Bool = true, tint: Bool = true) -> NowPlayingTint.GlassGround {
            NowPlayingTint.glassGround(glass: glass, fullScreen: fullScreen, reduceTransparency: reduce,
                                       captureAvailable: capture, tintAvailable: tint)
        }
        #expect(ground() == .behindWindow)
        #expect(ground(fullScreen: true) == .desktopTint)
        #expect(ground(reduce: true) == .flat)
        #expect(ground(fullScreen: true, reduce: true) == .flat)
        // No translucent sidebar, or a sidebar that can't be glass: the opaque fill.
        #expect(ground(glass: false) == .fill)
        #expect(ground(glass: false, fullScreen: true) == .fill)
        #expect(ground(capture: false) == .fill)
        #expect(ground(fullScreen: true, tint: false) == .fill)
        // The card follows the sidebar's own backdrop wherever it is glass.
        for fullScreen in [false, true] {
            for reduce in [false, true] {
                let source = SidebarGlass.backdrop(dark: true, fullscreen: fullScreen, reduceTransparency: reduce,
                                                   tintAvailable: true).source
                let want: NowPlayingTint.GlassGround = switch source {
                case .none: .flat
                case .desktopTint: .desktopTint
                case .blur: .behindWindow
                }
                #expect(ground(fullScreen: fullScreen, reduce: reduce) == want)
            }
        }
    }

    /// GitHub #1114 (Ady on Discord, 1 Dec 2026): in the auto-hiding sidebar the glass player didn't match the panel
    /// around it. That panel isn't the docked sidebar's capture dimmed and lifted: it is the HUD material over the page,
    /// the floating lift (none on a dark space) and the space's colour. There the card stands on that same material and
    /// draws exactly those layers with the card's white on top, so over whatever the material shows it is the panel a
    /// shade lighter, as the docked card is the docked sidebar a shade lighter.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1114"))
    func floatingPlayerIsTheFloatingPanelsGlass() throws {
        let teal = (r: 0.1, g: 0.6, b: 0.55)
        for dark in [true, false] {
            for reduce in [false, true] {
                let lift = SidebarGlass.floatingLift(dark: dark, reduceTransparency: reduce, lift: 0.35)
                let o = try #require(NowPlayingTint.glassOverlay(sidebarGlass: true, colour: teal, colourAlpha: 0.3,
                                                                 dark: dark, reduceTransparency: reduce,
                                                                 floatingLift: lift))
                let w = NowPlayingTint.glassWhite(dark: dark)
                for material in [0.0, 0.2, 0.5, 1.0] {
                    func on(_ x: Double, _ c: Double, _ a: Double) -> Double { c * a + x * (1 - a) }
                    func panel(_ c: Double) -> Double { on(on(material, 1, lift), c, 0.3) }
                    let want = (on(panel(teal.r), 1, w), on(panel(teal.g), 1, w), on(panel(teal.b), 1, w))
                    let got = (on(material, o.r, o.a), on(material, o.g, o.a), on(material, o.b, o.a))
                    #expect(abs(got.0 - want.0) < 1e-9 && abs(got.1 - want.1) < 1e-9 && abs(got.2 - want.2) < 1e-9)
                }
                // Never the docked recipe's dim toward black: on a dark space that made the card darker than the panel.
                #expect(o.a < 1)
            }
        }
        #expect(NowPlayingTint.glassOverlay(sidebarGlass: false, colour: teal, colourAlpha: 0.3, dark: true,
                                            reduceTransparency: false, floatingLift: 0) == nil)
        // It stands on the panel's material wherever the card is glass: full screen and Reduce transparency included
        // (that material goes opaque by itself), and needs no capture of what is behind the window.
        for fullScreen in [false, true] {
            for reduce in [false, true] {
                for capture in [false, true] {
                    #expect(NowPlayingTint.glassGround(glass: true, fullScreen: fullScreen, reduceTransparency: reduce,
                                                       captureAvailable: capture, tintAvailable: true,
                                                       floating: true) == .floatingMaterial)
                }
            }
        }
        #expect(NowPlayingTint.glassGround(glass: false, fullScreen: false, reduceTransparency: false,
                                           captureAvailable: true, tintAvailable: true, floating: true) == .fill)
    }
}
