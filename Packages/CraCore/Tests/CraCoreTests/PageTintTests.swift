import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs ▸ "Sidebar follows the page" (Cra's own, not Arc's): the sidebar takes the colour the toolbar
/// takes from the page (ToolbarColor), as Safari's bar does, so sidebar and toolbar read as one band.
struct PageTintTests {
    let space = SpaceTheme(colors: ["#8389FF", "#8389FF"], intensity: 0.5, noise: 0.1, appearance: "light", accent: "#8389FF",
                           solid: true, key: ["#8389FF"])

    /// Off, or no colour Cra can read: the space's own theme, untouched.
    @Test(arguments: [
        ("#0D1117" as String?, false),
        (nil, true),
        ("", true),
        ("none", true),
        ("rgb(1, 2, 3)", true),
        ("#12345", true),
    ] as [(String?, Bool)])
    func theSpaceKeepsItsThemeWithoutAColour(pageColor: String?, enabled: Bool) {
        #expect(PageTint.theme(space: space, pageColor: pageColor, enabled: enabled) == space)
    }

    /// A light page gives a light sidebar of exactly its colour: two equal stops, or the palette's second stop
    /// would drift 15 % from the toolbar's colour; not vibrant nor solid, so no material shows through.
    @Test func aLightPageGivesALightSidebarOfItsColour() {
        let t = PageTint.theme(space: space, pageColor: "#F6F8FA", enabled: true)
        #expect(t.colors == ["#F6F8FA", "#F6F8FA"])
        #expect(t.appearance == "light")
        #expect(!t.isDark)
        #expect(t.intensity == 1)
        #expect(t.noise == 0)
        #expect(!t.vibrant && !t.solid && !t.drawnOverMaterial)
        #expect(t.accent == nil && t.key == nil && t.dark == nil)
    }

    /// A dark page gives a dark sidebar: white text, as on a dark space.
    @Test func aDarkPageGivesADarkSidebar() {
        let t = PageTint.theme(space: space, pageColor: "#0D1117", enabled: true)
        #expect(t.colors == ["#0D1117", "#0D1117"])
        #expect(t.appearance == "dark")
        #expect(t.isDark)
    }

    /// The sidebar flips light or dark where the toolbar does (ToolbarColor.isLight), so ink and buttons agree.
    @Test(arguments: ["#FFFFFF", "#F6F8FA", "#24292F", "#000000", "#FF0000", "#4078C0", "#FFD700"])
    func flipsWhereTheToolbarFlips(hex: String) {
        #expect(PageTint.theme(space: space, pageColor: hex, enabled: true).isDark == !ToolbarColor.isLight(hex: hex))
    }

    /// The same colour gives an equal theme, so the window's refresh redraws nothing while the page stays.
    @Test func theSameColourGivesAnEqualTheme() {
        #expect(PageTint.theme(space: space, pageColor: "#24292F", enabled: true)
            == PageTint.theme(space: SpaceTheme.presets[0], pageColor: "#24292F", enabled: true))
    }

    /// An Auto space follows the page whatever macOS shows: the tint has no dark half.
    @Test func anAutoSpaceStillFollowsThePage() {
        let auto = SpaceTheme(light: space, dark: SpaceTheme(colors: ["#101010"], intensity: 1, noise: 0, appearance: "dark"))
        let t = PageTint.theme(space: auto, pageColor: "#F6F8FA", enabled: true)
        #expect(t.resolved(systemDark: true) == t)
        #expect(!t.resolved(systemDark: true).isDark)
    }

    /// Off by default, an older settings.json without the key loads it off, and its switch is counted like the others.
    @Test func offByDefault() throws {
        #expect(!AppSettings().sidebarFollowsPage)
        #expect(!(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))).sidebarFollowsPage)
        let on = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode({ var s = AppSettings(); s.sidebarFollowsPage = true; return s }()))
        #expect(on.sidebarFollowsPage, "saved and read back")
        #expect(UsageStats.reportedSettings.contains("sidebarFollowsPage"))
    }

    /// Under "Translucent sidebar" (Ideas #366) the page's colour at the glass's thin opacity read as another colour
    /// than the opaque toolbar beside it. The ground is the page's colour, opaque across the toolbar's band at the top,
    /// then eases into the glass further down, so the band runs across the window and the tabs keep their glass.
    @Test func underTheGlassTheBandIsOpaqueThenFadesToTheGlass() {
        let stops = PageTint.glassFade(height: 1000, bottom: 0.44)
        let first = stops[0], last = stops[stops.count - 1]
        #expect(first.location == 0 && first.alpha == 1)
        // Opaque through the toolbar's band.
        let bandEnd: Double = PageTint.opaqueBand / 1000
        #expect(stops.contains { s in s.location == bandEnd && s.alpha == 1 })
        // The glass's opacity from the end of the fade to the bottom.
        let fadeEnd: Double = (PageTint.opaqueBand + PageTint.fadeLength) / 1000
        #expect(stops.contains { s in s.location == fadeEnd && s.alpha == 0.44 })
        #expect(last.location == 1 && last.alpha == 0.44)
        let downward = zip(stops, stops.dropFirst()).allSatisfy { a, b in a.location <= b.location && a.alpha >= b.alpha }
        #expect(downward, "down, never back up")
    }

    /// A window too short for the whole fade still starts opaque and ends at the glass, its stops inside 0…1.
    @Test func aShortWindowKeepsItsStopsInside() {
        let stops = PageTint.glassFade(height: 200, bottom: 0.3)
        #expect(stops.allSatisfy { (0...1).contains($0.location) })
        #expect(stops[0].alpha == 1 && stops[stops.count - 1].alpha == 0.3)
        #expect(PageTint.glassFade(height: 0, bottom: 0.3).allSatisfy { $0.alpha == 1 }, "no frame yet: nothing faded")
    }

    /// No fade (bottom 1) is a mask that changes nothing.
    @Test func noFadeIsOpaqueAllTheWay() {
        #expect(PageTint.glassFade(height: 800, bottom: 1).allSatisfy { $0.alpha == 1 })
    }

    /// A swipe between a space that fades (the page's colour under the glass) and one that doesn't moves the fade's
    /// bottom with the fingers; with neither, there is none.
    @Test func aSwipeMovesTheFadeWithTheFingers() {
        #expect(PageTint.fadeBottom(0.4, nil, progress: 0) == 0.4)
        #expect(PageTint.fadeBottom(0.4, nil, progress: 1) == 1)
        #expect(abs((PageTint.fadeBottom(0.4, nil, progress: 0.5) ?? 0) - 0.7) < 1e-9)
        #expect(abs((PageTint.fadeBottom(nil, 0.4, progress: 0.25) ?? 0) - 0.85) < 1e-9)
        #expect(PageTint.fadeBottom(nil, nil, progress: 0.5) == nil)
    }

    /// View ▸ Appearance forced to Dark put white text on dark glass over a white page's colour, unreadable (Aurélien's
    /// test, 12 Dec): the page's light or dark decides, as for the toolbar. A space's own theme still takes the forced one.
    @Test func thePageDecidesOverAForcedAppearance() {
        let white = PageTint.theme(space: space, pageColor: "#FFFFFF", enabled: true)
        let black = PageTint.theme(space: space, pageColor: "#0D1117", enabled: true)
        #expect(!SidebarGlass.isDark(white, systemDark: true, forcedDark: PageTint.forcedDark(true, tinted: true)))
        #expect(SidebarGlass.isDark(black, systemDark: false, forcedDark: PageTint.forcedDark(false, tinted: true)))
        #expect(SidebarGlass.isDark(space, systemDark: false, forcedDark: PageTint.forcedDark(true, tinted: false)))
        #expect(PageTint.forcedDark(nil, tinted: false) == nil)
    }

    /// Arc's grey under an opaque light theme (#1401, 18 % at intensity 1) turned a light page's F6F8FA into 244/245/247,
    /// a band off the toolbar beside it: a page's colour is drawn without it, a space's own theme keeps it.
    @Test func aPagesColourGoesWithoutArcsGrey() {
        #expect(!PageTint.arcGround(tinted: true))
        #expect(PageTint.arcGround(tinted: false))
        let f6 = 246.0 / 255
        #expect(abs(OpaqueThemeLight.channel(f6, intensity: 1) * 255 - 244) < 0.5, "what the grey makes of the page's 246")
    }

    /// The reporter's steps: two Spaces on the same dark theme, a white page in front in each. Both Spaces take their
    /// page's colour, the one behind from what Cra remembered, so the swipe stays white instead of darkening.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1850")) func everyPagedSpaceTakesItsFrontPagesColour() {
        let earth = UUID(), moon = UUID(), blank = UUID()
        let fronts: [UUID: (reported: String?, remembered: String?)] = [
            earth: (reported: "#FFFFFF", remembered: nil),
            moon: (reported: nil, remembered: "#FFFFFF"),
            blank: (reported: nil, remembered: nil),
        ]
        #expect(PageTint.colors(enabled: true, fronts: fronts) == [earth: "#FFFFFF", moon: "#FFFFFF"], "a Space with no colour keeps its theme")
        #expect(PageTint.colors(enabled: true, fronts: [moon: (reported: "#0D1117", remembered: "#FFFFFF")]) == [moon: "#0D1117"],
                "what the page reports now wins over what was remembered")
        #expect(PageTint.colors(enabled: true, fronts: [moon: (reported: "none", remembered: "#zzz")]).isEmpty, "malformed counts as unknown")
        #expect(PageTint.colors(enabled: false, fronts: fronts).isEmpty, "switched off, every Space shows its own theme")
    }

    /// The second case of #1850: selecting an unvisited Favorite in the same Space has no reported or remembered
    /// colour yet, so the Space keeps its previous page colour until the new page reports one instead of flashing
    /// its own theme while it loads. An empty Space or blank tab (omitted from `fronts`) returns to its theme.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1850")) func keepsPreviousColourWhileAnUnvisitedPageLoads() {
        let space = UUID(), fresh = UUID()
        let held = [space: "#FFFFFF"]
        #expect(PageTint.colors(enabled: true, fronts: [space: (reported: nil, remembered: nil)], keeping: held) == [space: "#FFFFFF"],
                "a loading page with no colour yet keeps the Space's previous page colour")
        #expect(PageTint.colors(enabled: true, fronts: [space: (reported: "#0D1117", remembered: nil)], keeping: held) == [space: "#0D1117"],
                "once the new page reports a colour it replaces the held one")
        #expect(PageTint.colors(enabled: true, fronts: [space: (reported: nil, remembered: "#0D1117")], keeping: held) == [space: "#0D1117"],
                "a remembered colour replaces the held one at once")
        #expect(PageTint.colors(enabled: true, fronts: [:], keeping: held).isEmpty,
                "an empty Space or blank tab drops the held colour and shows the Space's theme")
        #expect(PageTint.colors(enabled: true, fronts: [fresh: (reported: nil, remembered: nil)], keeping: held).isEmpty,
                "a Space with no previous page colour keeps its own theme while its first page loads")
        #expect(PageTint.colors(enabled: true, fronts: [space: (reported: nil, remembered: nil)], keeping: [space: "none"]).isEmpty,
                "a malformed previous colour is ignored")
        #expect(PageTint.colors(enabled: false, fronts: [space: (reported: nil, remembered: nil)], keeping: held).isEmpty,
                "switched off, the held colour is dropped too")
    }
}
