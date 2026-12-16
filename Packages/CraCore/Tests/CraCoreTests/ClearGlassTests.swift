import Foundation
import Testing
@testable import CraCore

/// Selected tab glow and Clear glass (not in Arc): the numbers the app draws, pinned.
@Suite struct ClearGlassTests {
    private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    /// Both off by default, an older settings.json loads them off, an unknown value loads off rather than failing the
    /// file, and both are reported like the other switches.
    @Test func offByDefault() throws {
        #expect(AppSettings().glassStyle == .tinted && AppSettings().selectedTabGlow == .off)
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(s.glassStyle == .tinted && s.selectedTabGlow == .off)
        let odd = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"glassStyle":"frosted","selectedTabGlow":"blinding","translucentSidebar":true}"#.utf8))
        #expect(odd.glassStyle == .tinted && odd.selectedTabGlow == .off && odd.translucentSidebar)
        var on = AppSettings()
        on.glassStyle = .clear
        on.selectedTabGlow = .soft
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on))
        #expect(back.glassStyle == .clear && back.selectedTabGlow == .soft)
        #expect(UsageStats.reportedSettings.isSuperset(of: ["glassStyle", "selectedTabGlow"]))
    }

    /// Clear glass needs the sidebar controls' glass, macOS's support, and transparency.
    @Test func clearGlassNeedsItsParts() {
        var s = AppSettings()
        s.glassStyle = .clear
        #expect(!s.clearGlass(supported: true, reduceTransparency: false), "the controls' glass is off")
        s.liquidGlassSidebarControls = true
        #expect(s.clearGlass(supported: true, reduceTransparency: false))
        #expect(!s.clearGlass(supported: false, reduceTransparency: false))
        #expect(!s.clearGlass(supported: true, reduceTransparency: true))
        s.glassStyle = .tinted
        #expect(!s.clearGlass(supported: true, reduceTransparency: false))
    }

    /// Off leaves Arc's row; Full and Soft differ only in the glow, Soft at 45 % of its strength and 60 % of its reach.
    @Test func selectedTabLook() throws {
        #expect(SelectedTabLook.look(.off, dark: true) == nil && SelectedTabLook.look(.off, dark: false) == nil)
        let dark = try #require(SelectedTabLook.look(.full, dark: true))
        #expect(dark.fill == ArcThemeData.Color(RGB(1, 1, 1), 0.24))
        #expect(dark.hairlineTop == ArcThemeData.Color(RGB(1, 1, 1), 0.15) && dark.hairlineBottom == dark.hairlineTop)
        #expect(dark.glow == ArcThemeData.Color(RGB(1, 1, 1), 0.15) && dark.glowRadius == 15 && dark.glowDrop == 0.5)
        let light = try #require(SelectedTabLook.look(.full, dark: false))
        #expect(light.fill == ArcThemeData.Color(RGB(1, 1, 1), 0.8))
        #expect(light.hairlineTop == ArcThemeData.Color(RGB(1, 1, 1), 0.98) && light.hairlineBottom == ArcThemeData.Color(RGB(0, 0, 0), 0.06))
        #expect(light.glow == ArcThemeData.Color(RGB(0, 0, 0), 0.12) && light.glowRadius == 12.5)
        let soft = try #require(SelectedTabLook.look(.soft, dark: true))
        #expect(close(soft.glow.alpha, 0.0675) && close(soft.glowRadius, 9))
        #expect(soft.fill == dark.fill && soft.hairlineTop == dark.hairlineTop, "Soft only softens the glow")
        #expect(close(dark.reach, 60.5))
        #expect(SelectedTabLook.hairlineWidth == 0.5)
    }

    /// A control's tint is a whisper of its resting ink, stronger as the pointer and the selection light it.
    @Test func controlTint() {
        let darkAlphas = ClearGlass.State.allCases.map { ClearGlass.controlTint($0, dark: true).alpha }
        let lightAlphas = ClearGlass.State.allCases.map { ClearGlass.controlTint($0, dark: false).alpha }
        for (a, b) in zip(darkAlphas, [0.015, 0.03, 0.045, 0.09]) { #expect(close(a, b)) }
        for (a, b) in zip(lightAlphas, [0.0075, 0.015, 0.0225, 0.045]) { #expect(close(a, b)) }
        #expect(ClearGlass.controlTint(.active, dark: true).rgb == RGB(1, 1, 1))
        #expect(ClearGlass.controlTint(.active, dark: false).rgb == RGB(0, 0, 0))
        #expect(ClearGlass.controlStrength == 0.5)
    }

    /// Shadows: two tight ones, scaled to the glass, half as dark over a light space.
    @Test func shadows() {
        let control = ClearGlass.controlShadows(dark: true)
        #expect(control == [.init(drop: 1, radius: 4, alpha: 0.10), .init(drop: 0.5, radius: 1, alpha: 0.08)])
        #expect(ClearGlass.controlShadows(dark: false).map(\.alpha) == [0.05, 0.04])
        let panel = ClearGlass.panelShadows(dark: true)
        #expect(panel == [.init(drop: 2.5, radius: 10, alpha: 0.10), .init(drop: 1.25, radius: 2.5, alpha: 0.08)])
    }

    /// A panel's glass is its own colour at 92.5 %.
    @Test func panelTint() {
        #expect(close(ClearGlass.panelTint(dark: true).alpha, 0.925) && close(ClearGlass.panelTint(dark: false).alpha, 0.925))
        #expect(ClearGlass.panelTint(dark: false).rgb == RGB(1, 1, 1))
        #expect(close(ClearGlass.panelTint(dark: true).rgb.r * 255, 42) && close(ClearGlass.panelTint(dark: true).rgb.b * 255, 42))
    }

    /// Under clear glass a panel is Liquid Glass in its own colour; the command bar and the tab card stay solid, and
    /// Tinted keeps the space's colour.
    @Test func clearPanels() {
        var s = AppSettings()
        s.translucentSidebar = true
        s.glassPanels = true
        s.liquidGlassSidebarControls = true
        s.glassStyle = .clear
        for surface in ChromeSurface.allCases where surface.isPanel {
            let look = SurfaceLook.resolve(surface, settings: s, theme: nil, dark: true, reduceTransparency: false, liquidGlassAvailable: true)
            if surface == .commandBar || surface == .hoverCard {
                #expect(look == .arc, "\(surface)")
            } else {
                #expect(look == .liquidGlass(.init(style: .regular, tint: ClearGlass.panelTint(dark: true), opacity: 1, dark: true)), "\(surface)")
            }
        }
        let toolbar = SurfaceLook.resolve(.toolbar, settings: s, theme: nil, dark: true, reduceTransparency: false, liquidGlassAvailable: true)
        if case .backdrop = toolbar {} else { Issue.record("the toolbar stays the window's backdrop: \(toolbar)") }
        let reduced = SurfaceLook.resolve(.findBar, settings: s, theme: nil, dark: true, reduceTransparency: true, liquidGlassAvailable: true)
        if case .backdrop(let b) = reduced { #expect(b.isFlat) } else { Issue.record("flat under Reduce transparency") }
        s.glassStyle = .tinted
        let tinted = SurfaceLook.resolve(.findBar, settings: s, theme: nil, dark: true, reduceTransparency: false, liquidGlassAvailable: true)
        if case .liquidGlass(let g) = tinted { #expect(g.tint != ClearGlass.panelTint(dark: true)) } else { Issue.record("Tinted stays Liquid Glass") }
    }

    /// The open favorite's ring and wash come from a colourful icon; a grey one gets the neutral ring and no wash.
    @Test func ringAndWash() throws {
        #expect(ClearGlass.ring(mainColor: nil) == ArcThemeData.Color(RGB(1, 1, 1), 0.3))
        #expect(ClearGlass.ring(mainColor: "#808080") == ArcThemeData.Color(RGB(1, 1, 1), 0.3), "grey is not colourful")
        #expect(ClearGlass.ring(mainColor: "#FF0000") == ArcThemeData.Color(RGB(1, 0, 0), 0.9))
        #expect(ClearGlass.washColour(mainColor: "#7F7F80") == nil)
        let red = try #require(ClearGlass.washColour(mainColor: "#FF0000"))
        #expect(close(red.rgb.r, 1) && close(red.rgb.g, 0.35) && close(red.rgb.b, 0.35) && red.alpha == 1)
        // A dark, muted blue: full brightness first, so the wash is the hue's, not the icon's darkness.
        let blue = try #require(ClearGlass.washColour(mainColor: "#203060"))
        #expect(close(blue.rgb.b, 1) && blue.rgb.r < blue.rgb.g && blue.rgb.g < blue.rgb.b)
        #expect(close(blue.alpha, min(1, (0x60 - 0x20) / 255.0 * 1.5)))
        #expect(ClearGlass.washOpacity(dark: true) == 0.35 && ClearGlass.washOpacity(dark: false) == 0.30)
        #expect(ClearGlass.sheenTop(dark: true) == 0.12 && ClearGlass.sheenTop(dark: false) == 0.40)
    }
}

@Suite struct GlassControlsChoiceTests {
    @Test func oneMenuOverTheSwitchAndItsStyle() {
        #expect(GlassControlsChoice(AppSettings()) == .tinted || GlassControlsChoice(AppSettings()) == .off)
        for choice in GlassControlsChoice.allCases {
            #expect(GlassControlsChoice(choice.applied(to: AppSettings())) == choice)
        }
        // Off keeps the style chosen, so turning the glass back on brings Clear back.
        let clear = GlassControlsChoice.clear.applied(to: AppSettings())
        let off = GlassControlsChoice.off.applied(to: clear)
        #expect(!off.liquidGlassSidebarControls && off.glassStyle == .clear)
        // Design ▸ Sidebar has no Glass style row of its own; the controls' row names both styles.
        #expect(!SettingsIndex.entries.contains { $0.title == "Glass style" })
        let row = SettingsIndex.entries.first { $0.title == "Liquid Glass sidebar controls" }
        #expect(row?.detail.contains("Tinted") == true && row?.detail.contains("Clear") == true)
        #expect(SettingsIndex.entries.first { $0.title == "Selected tab glow" }?.section == "Tabs")
    }
}
