import CraCore
import Foundation
import Testing

/// Settings ▸ Design ▸ Sidebar ▸ "Panels too" (Ideas #290): the panels round the pages turn to the translucent
/// sidebar's glass, or to Liquid Glass where the sidebar's controls wear it. Off, every surface is Arc's as before.
struct SurfaceLookTests {
    static let gold = SpaceTheme(colors: ["#E9B300"], intensity: 0.5, noise: 0, appearance: "dark", solid: true)

    static func settings(translucent: Bool = true, panels: Bool = true, liquidGlass: Bool = false, opacity: Double = 65) -> AppSettings {
        var s = AppSettings()
        s.translucentSidebar = translucent
        s.glassPanels = panels
        s.liquidGlassSidebarControls = liquidGlass
        s.sidebarGlassOpacity = opacity
        return s
    }

    struct Case: CustomTestStringConvertible, Sendable {
        var surface: ChromeSurface
        var dark: Bool
        var reduce: Bool
        var available: Bool
        var panels: Bool
        var testDescription: String { "\(surface) dark=\(dark) reduce=\(reduce) liquid=\(available) panels=\(panels)" }
    }

    static let cases: [Case] = ChromeSurface.allCases.flatMap { surface in
        [false, true].flatMap { dark in [false, true].flatMap { reduce in [false, true].flatMap { available in
            [false, true].map { Case(surface: surface, dark: dark, reduce: reduce, available: available, panels: $0) }
        } } }
    }

    /// Every surface × light/dark × Reduce transparency × Liquid Glass there or not × "Panels too", with the sidebar's
    /// Liquid Glass controls on (so availability decides) at the default opacity.
    @Test(arguments: cases)
    func everySurfaceTakesItsLook(c: Case) {
        let look = SurfaceLook.resolve(c.surface, settings: Self.settings(panels: c.panels, liquidGlass: true), theme: Self.gold,
                                       dark: c.dark, reduceTransparency: c.reduce, liquidGlassAvailable: c.available)
        let tint = ArcThemeData.Color(RGB(0xE9 / 255.0, 0xB3 / 255.0, 0), SidebarGlass.alpha(intensity: 0.5))
        guard c.panels else {
            #expect(look == .arc)
            return
        }
        if c.reduce {
            // Flat for every surface, the sidebar's reduced fill under the same colour.
            #expect(look == .backdrop(.init(ground: c.dark ? SidebarGlass.darkReduced : SidebarGlass.lightReduced, tint: tint, dark: c.dark)))
            if case .backdrop(let b) = look { #expect(b.isFlat) }
        } else if c.available && c.surface.isPanel {
            #expect(look == .liquidGlass(.init(style: .regular, tint: tint, opacity: 1, dark: c.dark)))
        } else {
            #expect(look == .backdrop(.init(ground: c.dark ? SidebarGlass.dark : SidebarGlass.light, tint: tint, dark: c.dark)))
            if case .backdrop(let b) = look { #expect(!b.isFlat && b.ground.source == .blur) }
        }
    }

    /// Default off keeps every colour as it is: whatever else is set, each surface draws its own background.
    @Test(arguments: ChromeSurface.allCases)
    func panelsOffIsArcForEverySurface(surface: ChromeSurface) {
        for dark in [false, true] {
            for reduce in [false, true] {
                for available in [false, true] {
                    for liquidGlass in [false, true] {
                        let look = SurfaceLook.resolve(surface, settings: Self.settings(panels: false, liquidGlass: liquidGlass),
                                                       theme: Self.gold, dark: dark, reduceTransparency: reduce,
                                                       liquidGlassAvailable: available)
                        #expect(look == .arc)
                    }
                }
            }
        }
        #expect(SurfaceLook.resolve(surface, settings: AppSettings(), theme: nil, dark: true, reduceTransparency: false,
                                    liquidGlassAvailable: true) == .arc)
    }

    /// "Panels too" hangs on Translucent sidebar: left on with the sidebar opaque, it changes nothing.
    @Test(arguments: ChromeSurface.allCases)
    func translucentSidebarOffIsArcEvenWithPanelsOn(surface: ChromeSurface) {
        for dark in [false, true] {
            for available in [false, true] {
                let look = SurfaceLook.resolve(surface, settings: Self.settings(translucent: false, panels: true, liquidGlass: true),
                                               theme: Self.gold, dark: dark, reduceTransparency: false, liquidGlassAvailable: available)
                #expect(look == .arc)
            }
        }
    }

    /// Liquid Glass follows the sidebar controls' switch and slider: off, or at 0 %, the panels are Cra's backdrop.
    /// Above 0 % the panel's glass is whole: a glass view below full opacity lets the page under it show through
    /// sharp, so the bar's rows sat on the page's own text and pictures.
    @Test func liquidGlassFollowsTheSidebarControls() {
        func look(_ s: AppSettings) -> SurfaceLook {
            SurfaceLook.resolve(.commandBar, settings: s, theme: Self.gold, dark: true, reduceTransparency: false, liquidGlassAvailable: true)
        }
        guard case .backdrop = look(Self.settings(liquidGlass: false)) else { Issue.record("controls off: backdrop"); return }
        guard case .backdrop = look(Self.settings(liquidGlass: true, opacity: 0)) else { Issue.record("0 %: backdrop"); return }
        guard case .liquidGlass(let g) = look(Self.settings(liquidGlass: true, opacity: 40)) else { Issue.record("40 %: glass"); return }
        #expect(g.opacity == 1)
        for percent in [10.0, 40, 65, 100] {
            guard case .liquidGlass(let g) = look(Self.settings(liquidGlass: true, opacity: percent)) else { Issue.record("\(percent) %: glass"); return }
            #expect(g.opacity == 1, "\(percent) %")
        }
        #expect(g.style == .regular)
    }

    /// The toolbar is part of the window's ground, never a Liquid Glass panel over it.
    @Test func theToolbarIsTheGroundNotAPanel() {
        #expect(!ChromeSurface.toolbar.isPanel)
        #expect(ChromeSurface.allCases.filter { !$0.isPanel } == [.toolbar])
        let look = SurfaceLook.resolve(.toolbar, settings: Self.settings(liquidGlass: true), theme: Self.gold, dark: false,
                                       reduceTransparency: false, liquidGlassAvailable: true)
        #expect(look == .backdrop(.init(ground: SidebarGlass.light, tint: .init(RGB(0xE9 / 255.0, 0xB3 / 255.0, 0), SidebarGlass.alpha(intensity: 0.5)), dark: false)))
    }

    /// The tint is the space's first colour at the sidebar glass's opacity, so the window reads as one sheet: thicker for a
    /// more intense theme, the third colour (an overlay) ignored, a space without colours the palette's grey.
    @Test func theTintIsTheSidebarGlasssColour() {
        func tint(_ theme: SpaceTheme?) -> ArcThemeData.Color? {
            if case .backdrop(let b) = SurfaceLook.resolve(.findBar, settings: Self.settings(), theme: theme, dark: true,
                                                           reduceTransparency: false, liquidGlassAvailable: false) { return b.tint }
            return nil
        }
        let thin = tint(SpaceTheme(colors: ["#0000FF"], intensity: 0, noise: 0, appearance: "dark"))
        let thick = tint(SpaceTheme(colors: ["#0000FF"], intensity: 1, noise: 0, appearance: "dark"))
        #expect(thin?.rgb == RGB(0, 0, 1))
        #expect(thin?.alpha == SidebarGlass.alpha(intensity: 0))
        #expect(thick?.alpha == SidebarGlass.alpha(intensity: 1))
        #expect((thin?.alpha ?? 1) < (thick?.alpha ?? 0))
        #expect(tint(SpaceTheme(colors: ["#FF0000", "#00FF00", "#0000FF"], intensity: 1, noise: 0, appearance: "dark"))?.rgb == RGB(1, 0, 0))
        let grey = 0xDD / 255.0
        #expect(tint(SpaceTheme(colors: [], intensity: 1, noise: 0, appearance: "dark"))?.rgb == RGB(grey, grey, grey))
        #expect(tint(nil)?.rgb == RGB(grey, grey, grey))
    }

    /// Off by default; a settings.json from before the key loads it off, an unreadable value too, and it saves.
    @Test func offByDefaultAndRemembered() throws {
        let decoder = JSONDecoder()
        #expect(!AppSettings().glassPanels)
        #expect(try !decoder.decode(AppSettings.self, from: Data("{}".utf8)).glassPanels)
        let legacy = try decoder.decode(AppSettings.self, from: Data(#"{"translucentSidebar":true}"#.utf8))
        #expect(legacy.translucentSidebar && !legacy.glassPanels)
        let unreadable = try decoder.decode(AppSettings.self, from: Data(#"{"glassPanels":"yes","translucentSidebar":true}"#.utf8))
        #expect(!unreadable.glassPanels && unreadable.translucentSidebar, "an unreadable value is off and the file still loads")
        var s = AppSettings()
        s.glassPanels = true
        #expect(try decoder.decode(AppSettings.self, from: JSONEncoder().encode(s)).glassPanels)
        #expect(UsageStats.reportedSettings.contains("glassPanels"))
    }

    /// The row shows only while Translucent sidebar is on, right under it; hidden, a search for it lights that row.
    @Test func theRowHangsOnTranslucentSidebar() {
        var s = AppSettings()
        #expect(!SettingsGate.glassPanels.isOpen(.init(settings: s)))
        s.translucentSidebar = true
        #expect(SettingsGate.glassPanels.isOpen(.init(settings: s)))
        #expect(SettingsGate.glassPanels.title == "Panels too")
        #expect(SettingsGate.glassPanels.parent == "Translucent sidebar")
    }
}
