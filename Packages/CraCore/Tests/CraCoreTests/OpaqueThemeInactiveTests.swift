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
