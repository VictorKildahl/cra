import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs ▸ "Translucent sidebar" (Ideas #366): a thin glass over what is behind the window.
struct SidebarGlassTests {
    /// Every theme turns to glass, thinner than Arc's one-colour opacity, and intensity still counts.
    @Test func theSpaceColoursAreThinnerThanArcsAndFollowIntensity() {
        for intensity in stride(from: 0.0, through: 1.0, by: 0.25) {
            #expect(SidebarGlass.alpha(intensity: intensity) < SpaceTheme.solidAlpha(intensity: intensity))
        }
        #expect(SidebarGlass.alpha(intensity: 0) < SidebarGlass.alpha(intensity: 1))
        // A preset (intensity 0.75 to 0.9), drawn opaque without the setting, lets most of the backdrop through.
        for preset in SpaceTheme.presets {
            #expect(SidebarGlass.alpha(intensity: preset.intensity) < 0.45)
        }
        // Clamped like Arc's curve.
        #expect(SidebarGlass.alpha(intensity: 3) == SidebarGlass.alpha(intensity: 1))
    }

    /// The reference in #366 is a near-black sidebar with the desktop showing through: a dark theme
    /// dims the blur toward black instead of Arc's grey lift; a light one goes pale instead.
    @Test func aDarkThemeIsDarkGlassAndALightOnePale() {
        let dark = SidebarGlass.backdrop(dark: true, fullscreen: false, reduceTransparency: false, tintAvailable: true)
        #expect(dark.source == .blur)
        #expect(dark.dim > SidebarBackdrop.solidActive.dim)
        #expect(dark.liftTop < SidebarBackdrop.solidActive.liftTop)
        let light = SidebarGlass.backdrop(dark: false, fullscreen: false, reduceTransparency: false, tintAvailable: true)
        #expect(light.source == .blur)
        #expect(light.liftTop > dark.liftTop)
        #expect(light.dim < dark.dim)
    }

    /// Full screen has nothing behind the window to blur: the desktop tint stands in, as for Arc's material.
    @Test func fullScreenUsesTheDesktopTint() {
        #expect(SidebarGlass.backdrop(dark: true, fullscreen: true, reduceTransparency: false, tintAvailable: true).source == .desktopTint)
        #expect(SidebarGlass.backdrop(dark: true, fullscreen: true, reduceTransparency: false, tintAvailable: false).source == .blur)
    }

    /// Reduce transparency wins over the setting, as over every macOS material: one flat fill.
    @Test func reduceTransparencyIsFlat() {
        for dark in [false, true] {
            let b = SidebarGlass.backdrop(dark: dark, fullscreen: false, reduceTransparency: true, tintAvailable: true)
            #expect(b.source == .none)
            #expect(b.dim == 1)
        }
    }

    /// GitHub #2132: a window that isn't in front goes flat under the glass too, as every other Cra sidebar does
    /// (Arc's material, an opaque theme) and as the glass does with Reduce transparency. It had stayed glass, so an
    /// inactive window looked the same as an active one. The text keeps its colours: Cra dims nothing while inactive.
    /// The glass player at the bottom follows the sidebar, so the two never part.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2132"))
    func anInactiveWindowGoesFlatUnderTheGlass() {
        for dark in [false, true] {
            for fullscreen in [false, true] {
                let inactive = SidebarGlass.backdrop(dark: dark, active: false, fullscreen: fullscreen,
                                                     reduceTransparency: false, tintAvailable: true)
                #expect(inactive == SidebarGlass.backdrop(dark: dark, fullscreen: fullscreen, reduceTransparency: true, tintAvailable: true))
                #expect(inactive.source == .none)
                let active = SidebarGlass.backdrop(dark: dark, active: true, fullscreen: fullscreen,
                                                   reduceTransparency: false, tintAvailable: true)
                #expect(active.source != .none)
            }
        }
        // The player card: flat with the sidebar, glass again when the window is.
        #expect(NowPlayingTint.glassGround(glass: true, active: false, fullScreen: false, reduceTransparency: false,
                                           captureAvailable: true, tintAvailable: true) == .flat)
        #expect(NowPlayingTint.glassGround(glass: true, active: true, fullScreen: false, reduceTransparency: false,
                                           captureAvailable: true, tintAvailable: true) == .behindWindow)
        let colour = (r: 0.2, g: 0.3, b: 0.4)
        let flat = NowPlayingTint.glassOverlay(sidebarGlass: true, active: false, colour: colour, colourAlpha: 0.3,
                                               dark: true, reduceTransparency: false)
        #expect(flat?.a == 1)
        let reduced = NowPlayingTint.glassOverlay(sidebarGlass: true, colour: colour, colourAlpha: 0.3, dark: true, reduceTransparency: true)
        #expect(flat?.r == reduced?.r && flat?.g == reduced?.g && flat?.b == reduced?.b)
        #expect((NowPlayingTint.glassOverlay(sidebarGlass: true, active: true, colour: colour, colourAlpha: 0.3,
                                             dark: true, reduceTransparency: false)?.a ?? 1) < 1)
    }

    /// The floating sidebar over a page: no grey lift on a dark theme, so the page shows through darkened.
    @Test func theFloatingSidebarDropsTheGreyLift() {
        #expect(SidebarGlass.floatingLift(dark: true, reduceTransparency: false, lift: 0.2) == 0)
        #expect(SidebarBackdrop.floatingLift(dark: true, reduceTransparency: false, lift: 0.2) > 0)
        #expect(SidebarGlass.floatingLift(dark: false, reduceTransparency: false, lift: 0.2) == 0.2)
        #expect(SidebarGlass.floatingLift(dark: true, reduceTransparency: true, lift: 0.2)
                == SidebarBackdrop.floatingLift(dark: true, reduceTransparency: true, lift: 0.2))
    }

    /// Off by default, and an older settings.json without the key loads it off.
    @Test func offByDefault() throws {
        #expect(!AppSettings().translucentSidebar)
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!s.translucentSidebar)
        #expect(UsageStats.reportedSettings.contains("translucentSidebar"))
    }

    @Test func liquidGlassControlsAreAnIndependentOptIn() throws {
        let decoder = JSONDecoder()
        let legacy = try decoder.decode(AppSettings.self, from: Data(#"{"translucentSidebar":true}"#.utf8))
        #expect(!legacy.liquidGlassSidebarControls)
        var settings = AppSettings()
        #expect(!settings.liquidGlassSidebarControls)
        settings.liquidGlassSidebarControls = true
        let saved = try decoder.decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.liquidGlassSidebarControls)
        #expect(!saved.translucentSidebar)
    }

    @Test func controlGlassRequiresOptInAndSystemSupport() {
        var settings = AppSettings()
        #expect(settings.effectiveSidebarGlassOpacity(supported: true, reduceTransparency: false) == nil)
        settings.liquidGlassSidebarControls = true
        #expect(settings.effectiveSidebarGlassOpacity(supported: false, reduceTransparency: false) == nil)
        #expect(settings.effectiveSidebarGlassOpacity(supported: true, reduceTransparency: true) == nil)
        #expect(settings.effectiveSidebarGlassOpacity(supported: true, reduceTransparency: false) == 0.65)
    }

    @Test(arguments: [(-5.0, nil), (0, nil), (34.7, 0.35), (41, 0.4), (125, 1), (.nan, 0.65)] as [(Double, Double?)])
    func controlGlassUsesTheClampedPercentage(percent: Double, expected: Double?) {
        var settings = AppSettings()
        settings.liquidGlassSidebarControls = true
        settings.sidebarGlassOpacity = percent
        #expect(settings.effectiveSidebarGlassOpacity(supported: true, reduceTransparency: false) == expected)
    }

    @Test func activeOnlyGlassIsOptionalAndRemembersItsValue() throws {
        #expect(!AppSettings().sidebarGlassActiveOnly)
        let decoder = JSONDecoder()
        var settings = try decoder.decode(AppSettings.self, from: Data(#"{"liquidGlassSidebarControls":true}"#.utf8))
        #expect(!settings.sidebarGlassActiveOnly)
        settings.sidebarGlassActiveOnly = true
        settings.liquidGlassSidebarControls = false
        let saved = try decoder.decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.sidebarGlassActiveOnly)
        #expect(!saved.liquidGlassSidebarControls)
    }

    @Test func monochromeFavoriteTintRequiresActiveOnlyGlassAndRemembersItsValue() throws {
        let decoder = JSONDecoder()
        var settings = try decoder.decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!settings.sidebarGlassMonochromeTint)
        settings.liquidGlassSidebarControls = true
        settings.sidebarGlassActiveOnly = true
        #expect(!settings.usesMonochromeFavoriteGlass)
        settings.sidebarGlassMonochromeTint = true
        #expect(settings.usesMonochromeFavoriteGlass)
        settings.liquidGlassSidebarControls = false
        #expect(!settings.usesMonochromeFavoriteGlass)
        settings.liquidGlassSidebarControls = true
        settings.sidebarGlassActiveOnly = false
        #expect(!settings.usesMonochromeFavoriteGlass)
        let saved = try decoder.decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.sidebarGlassMonochromeTint)
        #expect(UsageStats.reportedSettings.contains("sidebarGlassMonochromeTint"))
    }

    @Test func glassOpacityDefaultsTo65AndRemembersItsValue() throws {
        let decoder = JSONDecoder()
        func load(_ json: String) throws -> AppSettings {
            try decoder.decode(AppSettings.self, from: Data(json.utf8))
        }
        #expect(AppSettings().sidebarGlassOpacity == 65)
        #expect(try load("{}").sidebarGlassOpacity == 65)
        #expect(AppSettings.clampedSidebarGlassOpacity(.nan) == 65)
        #expect(try load(#"{"sidebarGlassOpacity":100}"#).sidebarGlassOpacity == 100)
        #expect(try load(#"{"sidebarGlassOpacity":-5}"#).sidebarGlassOpacity == 0)
        #expect(try load(#"{"sidebarGlassOpacity":125}"#).sidebarGlassOpacity == 100)
        #expect(try load(#"{"sidebarGlassOpacity":"unknown"}"#).sidebarGlassOpacity == 65)
        // Steps of 5, as the slider moves: an older whole-percent value lands on the nearest step.
        #expect(try load(#"{"sidebarGlassOpacity":63}"#).sidebarGlassOpacity == 65)
        #expect(try load(#"{"sidebarGlassOpacity":72}"#).sidebarGlassOpacity == 70)
        #expect(AppSettings.clampedSidebarGlassOpacity(98) == 100)
        var settings = AppSettings()
        settings.sidebarGlassOpacity = 35
        let restored = try decoder.decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(!restored.liquidGlassSidebarControls)
        #expect(restored.sidebarGlassOpacity == 35)
    }

    /// GitHub #1144: under the glass the theme editor's sun and moon changed nothing, because the glass and its text
    /// took light or dark from the space's colour. Now the space's Light or Dark picks the glass, Auto as macOS
    /// shows and View ▸ Appearance over both, the way Arc's appearance picks its material, and the text follows it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1144")) func theSpacesLightOrDarkPicksTheGlass() {
        func picked(_ hex: String, _ appearance: String) -> SpaceTheme {
            var t = SpaceTheme(colors: [hex], intensity: 0.5, noise: 0, appearance: appearance, solid: true)
            t.key = [hex]
            return t
        }
        // Birol's case: a white pad on the moon is dark glass with light text, and a black pad on the sun pale glass.
        for systemDark in [false, true] {
            #expect(SidebarGlass.isDark(picked("#FFFFFF", "dark"), systemDark: systemDark))
            #expect(!SidebarGlass.isDark(picked("#000000", "light"), systemDark: systemDark))
        }
        // Auto follows macOS whatever the colour, light or dark.
        for hex in ["#F4F1EA", "#181818"] {
            let auto = SpaceTheme(colors: [hex], intensity: 0.5, noise: 0, appearance: "auto")
            #expect(SidebarGlass.isDark(auto, systemDark: true))
            #expect(!SidebarGlass.isDark(auto, systemDark: false))
        }
        // View ▸ Appearance set to Light or Dark is that choice for every space (#700).
        #expect(!SidebarGlass.isDark(picked("#FFFFFF", "dark"), systemDark: true, forcedDark: false))
        #expect(SidebarGlass.isDark(picked("#000000", "light"), systemDark: false, forcedDark: true))
        // A preset keeps its own side: Phantom is dark glass and Parchment pale, as sidebar-glass.scenario pins.
        #expect(SidebarGlass.isDark(SpaceTheme(colors: ["#181818"], intensity: 0.9, noise: 0, appearance: "dark"), systemDark: false))
        #expect(!SidebarGlass.isDark(SpaceTheme(colors: ["#F4F1EA"], intensity: 0.6, noise: 0, appearance: "light"), systemDark: true))
    }
}
