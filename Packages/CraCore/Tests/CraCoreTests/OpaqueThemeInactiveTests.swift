import Testing
@testable import CraCore

/// Arc 1.176.1, 9 Dec 2026: a Blank Window (the colourless theme) captured by window id, frontmost and behind
/// another app. Each pair is one point of the sidebar's gradient, active then inactive, 0–255.
@Suite struct OpaqueThemeInactiveTests {
    func shifted(_ rgb: [Double], dark: Bool) -> [Double] {
        let s = OpaqueThemeInactive.shift(opaque: true, dark: dark, windowActive: false)
        return rgb.map { 255 * OpaqueThemeInactive.apply($0 / 255, shift: s) }
    }

    func near(_ a: [Double], _ b: [Double]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= 1 } }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func anInactiveLightWindowLiftsEveryChannelAlike() {
        // Top and bottom of the sidebar: blue at 241 still rises 13, so it is a flat lift, not a blend to white.
        #expect(near(shifted([220, 219, 241], dark: false), [232, 232, 254]))
        #expect(near(shifted([229, 224, 237], dark: false), [241, 236, 249]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func anInactiveDarkWindowGoesDarker() {
        #expect(near(shifted([37, 37, 55], dark: true), [11, 11, 28]))
        #expect(near(shifted([43, 37, 55], dark: true), [16, 10, 29]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func theShiftStaysInRange() {
        #expect(shifted([250, 250, 250], dark: false) == [255, 255, 255])
        #expect(shifted([10, 10, 10], dark: true) == [0, 0, 0])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func anActiveWindowOrASeeThroughThemeKeepsItsColours() {
        // A translucent theme changes with its material (SidebarBackdrop), not here.
        #expect(OpaqueThemeInactive.shift(opaque: true, dark: false, windowActive: true) == 0)
        #expect(OpaqueThemeInactive.shift(opaque: true, dark: true, windowActive: true) == 0)
        #expect(OpaqueThemeInactive.shift(opaque: false, dark: false, windowActive: false) == 0)
        #expect(OpaqueThemeInactive.shift(opaque: false, dark: true, windowActive: false) == 0)
    }
}

/// Offline Arc 1.176.1, 10 Dec 2026: one space whose light half is Arc's colourless gradient or a red to blue one at
/// another intensity (intensityFactor in StorableSidebar.json), a 926×650 window captured by window id in front and
/// behind another app, at 150, 20 pt. The shift stays flat across the channels and the gradient, but how far it goes
/// follows the intensity: a faint theme lifts much further than a full one, whatever its colours.
@Suite struct OpaqueThemeInactiveIntensityTests {
    func shifted(_ rgb: [Double], intensity: Double) -> [Double] {
        let s = OpaqueThemeInactive.shift(opaque: true, dark: false, windowActive: false, intensity: intensity)
        return rgb.map { 255 * OpaqueThemeInactive.apply($0 / 255, shift: s) }
    }

    func near(_ a: [Double], _ b: [Double]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) <= 1.5 } }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func aFaintThemeLiftsFurtherThanAFullOne() {
        #expect(near(shifted([217, 216, 226], intensity: 0), [246, 245, 255]))
        #expect(near(shifted([219, 219, 233], intensity: 0.2), [241, 240, 255]))
        #expect(near(shifted([220, 219, 239], intensity: 0.35), [237, 236, 255]))
        #expect(near(shifted([219, 218, 245], intensity: 0.65), [229, 228, 255]))
        #expect(near(shifted([214, 213, 249], intensity: 1), [220, 218, 255]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func theColoursDontChangeTheLift() {
        // Red to blue at Arc's 0.5 and 1: the same lift as the colourless theme at that intensity.
        #expect(near(shifted([233, 170, 178], intensity: 0.5), [245, 182, 190]))
        #expect(near(shifted([198, 178, 215], intensity: 0.5), [211, 190, 227]))
        #expect(near(shifted([234, 135, 148], intensity: 1), [239, 140, 154]))
        #expect(near(shifted([180, 148, 205], intensity: 1), [186, 154, 211]))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func arcsColourlessThemeKeepsItsLift() {
        // Intensity 0.5, the colourless theme's: what 9 Dec measured on Arc's Blank Window, which draws that theme.
        #expect(OpaqueThemeInactive.shift(opaque: true, dark: false, windowActive: false, intensity: 0.5)
                == OpaqueThemeInactive.shift(opaque: true, dark: false, windowActive: false))
        #expect(abs(OpaqueThemeInactive.shift(opaque: true, dark: false, windowActive: false, intensity: 0.5) * 255 - 12.5) < 0.01)
    }
}

/// Arc's Blank Window draws Arc's colourless theme: offline Arc 1.176.1, 10 Dec 2026, a colourless space reads what a
/// Blank Window read on 9 Dec, active and inactive, light and dark. Cra's Blank Window had colours of its own, fitted on
/// inactive captures, so #1401's shift took it paler than Arc's behind another app.
@Suite struct BlankWindowThemeTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1401"))
    func aBlankWindowDrawsArcsColourlessTheme() {
        #expect(BlankWindow.theme == SpaceThemeVariants.colourless(appearance: "auto"))
        #expect(BlankWindow.theme.followsSystem)
        #expect(BlankWindow.theme.resolved(systemDark: false).intensity == SpaceThemeVariants.colourlessIntensity)
    }
}
