import CoreGraphics
import CraCore
import Testing

/// The toolbar-hidden sidebar header at Arc's narrower widths (issue #287), against Arc's
/// AX frames (offsets from the sidebar's left edge).
struct SidebarHeaderLayoutTests {
    /// 220 pt: ← → ↻ at 114, 148, 182 (32 pt, 2 pt apart, 6 pt from the edge); the toggle
    /// keeps its place after the traffic lights.
    @Test(.bug("https://github.com/crabrowser/cra/issues/287"))
    func regularDownTo214() {
        #expect(!SidebarHeaderLayout.isNarrow(width: 220))
        #expect(SidebarHeaderLayout.navButtons(width: 220).map(\.x) == [114, 148, 182])
        #expect(SidebarHeaderLayout.navButtons(width: 220).map(\.size) == [32, 32, 32])
        #expect(SidebarHeaderLayout.toggleX(width: 220, afterLights: 77) == 77)
        // 214 pt: still regular, ← at 108 and the toggle moved left to 74 (Arc).
        #expect(!SidebarHeaderLayout.isNarrow(width: 214))
        #expect(SidebarHeaderLayout.navButtons(width: 214).map(\.x) == [108, 142, 176])
        #expect(SidebarHeaderLayout.toggleX(width: 214, afterLights: 77) == 74)
    }

    /// The switch, each width opened on its own: 213 and 212 regular (toggle at 73 and 72),
    /// 211 narrow (Arc's ← → ••• at 121/149/177, Cra's 2 pt nearer the edge). Developer Mode pages: toggle at 71
    /// beside ← at 105.
    @Test(.bug("https://github.com/crabrowser/cra/issues/287"))
    func switchesBetween212And211() {
        #expect(!SidebarHeaderLayout.isNarrow(width: 212))
        #expect(SidebarHeaderLayout.isNarrow(width: 211))
        #expect(SidebarHeaderLayout.toggleX(width: 213, afterLights: 77) == 73)
        #expect(SidebarHeaderLayout.toggleX(width: 212, afterLights: 77) == 72)
        #expect(SidebarHeaderLayout.navButtons(width: 211).map(\.x) == [123, 151, 179])
        #expect(SidebarHeaderLayout.toggleX(width: 212, afterLights: 77, developer: true) == 71)
        #expect(SidebarHeaderLayout.toggleX(width: 260, afterLights: 77, developer: true) == 77)
    }

    /// 208 pt and down to Arc's 164 pt minimum: ← → ••• as touching 28 pt boxes (Arc: 118/146/174 at 208,
    /// 74/102/130 at 164, 6 pt from the edge; Cra's are 4 pt from it, #1472), where Cra's 32 pt row would have
    /// run over the traffic lights and the toggle.
    @Test(.bug("https://github.com/crabrowser/cra/issues/287"))
    func narrowAt208AndDown() {
        #expect(SidebarHeaderLayout.isNarrow(width: 208))
        #expect(SidebarHeaderLayout.navButtons(width: 208).map(\.x) == [120, 148, 176])
        #expect(SidebarHeaderLayout.navButtons(width: 164).map(\.x) == [76, 104, 132])
        #expect(SidebarHeaderLayout.navButtons(width: 164).map(\.size) == [28, 28, 28])
    }

    /// A narrow sidebar sets ← → ••• 4 pt in, docked and floating alike, short of the 3 pt Arc's floating sidebar
    /// shows (#1400): 3 and 4.5 pt in read too far right by eye, 5 and 5.5 pt a little too far left.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1400"))
    func theNarrowHeadersNavSits4ptIn() {
        #expect(SidebarHeaderLayout.navButtons(width: 164).map(\.x) == [76, 104, 132])
        // The regular layout keeps Arc's 6 pt.
        #expect(SidebarHeaderLayout.navButtons(width: 328).map(\.x) == [222, 256, 290])
    }

    @Test func moreMenuFitsEachTitleWithItsShortcut() {
        // Arc's own titles as AppKit measures them: Toggle Sidebar ⌘ S and Force Reload ⇧ ⌘ R stay in Arc's 200 pt.
        #expect(SidebarMoreMenu.width(for: [(94.56, 23.66), (82.14, 40.13)]) == 200)
        let width = SidebarMoreMenu.width(for: [(225.2, 23.4), (100, 55)])
        let keysStart = (width - SidebarMoreMenu.shortcutTrailing - 23.4).rounded()
        #expect(keysStart >= SidebarMoreMenu.titleX + 225.2 + SidebarMoreMenu.shortcutGap)
        #expect(width == SidebarMoreMenu.width(for: [(225.2, 23.4)]))
        #expect(SidebarMoreMenu.width(for: [(225.2, 0)]) == 297)
        #expect(SidebarMoreMenu.width(for: [(100, 55)]) > 200)
    }

    @Test func moreMenuKeepsItsArrowUnderTheButtonAtEitherEdge() {
        let screen = CGRect(x: -1440, y: 0, width: 1440, height: 880)
        let size = CGSize(width: 353, height: 102)
        for window in [screen, screen.insetBy(dx: 160, dy: 0)] {
            for midX in [window.minX + 134, window.midX, window.maxX - 134] {
                let button = CGRect(x: midX - 14, y: 740, width: 28, height: 28)
                let menu = SidebarMoreMenu.placement(button: button, size: size, window: window, screen: screen)
                #expect(window.contains(CGRect(origin: menu.origin, size: size)))
                #expect(menu.origin.x + menu.arrowX == button.midX)
                #expect(menu.origin.y + size.height == button.minY - 10)
            }
        }
    }

    /// The ••• popover's tones from Arc's "Lab" theme (shadedDark 0.437, 0.336, −0.080):
    /// fill (17, 13, 0) and hovered row (81, 70, 26), within a channel step.
    @Test(.bug("https://github.com/crabrowser/cra/issues/287"))
    func moreMenuTones() {
        let ink = RGB(0.437, 0.336, -0.080)
        func bytes(_ c: RGB) -> [Double] { [c.r, c.g, c.b].map { ($0 * 255).rounded() } }
        let fill = bytes(SidebarMoreMenu.fill(shadedDark: ink)), hi = bytes(SidebarMoreMenu.highlight(shadedDark: ink))
        for (got, want) in zip(fill + hi, [17, 13, 0, 81, 70, 26] as [Double]) { #expect(abs(got - want) <= 2) }
        #expect(SidebarMoreMenu.height(rows: 2) == 96)
    }

    /// #822: the ••• menu is Arc's ArcMenu, the + menu's, whose dark tones it measured ((17,13,0) and (81,70,26) on the
    /// gold space, (5,6,39) and (47,51,145) on JYSK, both the + menu's). In Light mode it takes the space's light palette
    /// with black titles, as the + menu does (Arc 1.174.2, 26 Nov 2026); in Dark mode it keeps what was measured.
    @Test(.bug("https://github.com/crabrowser/cra/issues/822"))
    func moreMenuFollowsTheMacsAppearance() {
        let gold = SpaceTheme(colors: ["#E9B300"], intensity: 0.5, noise: 0, appearance: "light")
        let light = SidebarMoreMenu.tones(theme: gold, dark: false)
        #expect(light == ArcMenuTones(theme: gold, dark: false))
        #expect(min(light.fill.r, light.fill.g, light.fill.b) > 0.9, "light fill: \(light.fill)")
        #expect(light.ink == .black)
        let dark = SidebarMoreMenu.tones(theme: gold, dark: true)
        #expect(dark.fill == SidebarMoreMenu.fill(shadedDark: gold.shadedDark))
        #expect(dark.hover == SidebarMoreMenu.highlight(shadedDark: gold.shadedDark))
        #expect(dark.ink == .white && dark.disabled == ArcMenuTones.disabledInk)
    }

    /// A sidebar under 212 pt folds the toggle and Reload into ••• as Arc 1.17x does (measured on Arc from 274 pt down to
    /// its 164 pt minimum, 9 Nov 2026). The report showed a sidebar about 186 pt wide (a 372 px 2x screenshot): Arc's
    /// narrow layout, kept on purpose (#1021). At 212 pt and wider the toggle and ← → ↻ show.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1021"))
    func aSkinnySidebarFoldsReloadIntoMoreAsArcDoes() {
        #expect(SidebarHeaderLayout.isNarrow(width: 186))
        #expect(SidebarHeaderLayout.isNarrow(width: 211))
        #expect(!SidebarHeaderLayout.isNarrow(width: 212))
        let narrow = SidebarHeaderLayout.navButtons(width: 186)
        #expect(narrow.map(\.size) == [28, 28, 28] && narrow.last.map { $0.x + $0.size } == 182, "← → ••• end 4 pt from the edge")
    }

    /// Discussion #1336: on a Developer Mode page Arc's narrow ••• lists Reload ⌘R, Force Reload ⇧⌘R, Clear Cookies and
    /// Toggle Sidebar ⌘S (the reporter's Arc screenshot, 7 Dec 2026); elsewhere only Reload and Toggle Sidebar (Arc 1.17x,
    /// 9 Nov 2026). Rows are key-action ids with Arc's titles, so the shortcuts are the registry's. (The issues URL opens the discussion.)
    @Test(.bug("https://github.com/crabrowser/cra/issues/1336"))
    func developerModeAddsForceReloadAndClearCookiesToMore() {
        #expect(SidebarMoreMenu.rows(developerMode: false).map(\.action) == ["reload", "toggleSidebar"])
        let dev = SidebarMoreMenu.rows(developerMode: true)
        #expect(dev.map(\.action) == ["reload", "hardReload", "clearCookies", "toggleSidebar"])
        #expect(dev.map(\.title) == ["Reload", "Force Reload", "Clear Cookies", "Toggle Sidebar"])
        #expect(dev.map(\.needsTab) == [true, true, true, false], "the page rows dim with no tab, as Reload does")
        #expect(SidebarMoreMenu.height(rows: dev.count) == 176)
    }

    /// Arc's Developer Mode title row, from @giladgd's pixel-aligned captures (1 px = 1 pt, sidebar 262 pt): ← and → are
    /// the toggle's 32 pt squares 2 pt apart, and ↻ ⌄ one split button, 19 + 14 pt, ending 6 pt from the edge.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1730"))
    func developerRowIsArcs32ptSquaresAndASplitReload() {
        let row = SidebarHeaderLayout.developerButtons(width: 262)
        #expect(row.map(\.x) == [155, 189, 223, 242])
        #expect(row.map(\.width) == [32, 32, 19, 14])
        #expect(SidebarHeaderLayout.developerButtonHeight == 32)
        #expect(row[0].x == 262 - 107, "← where toggleX(developer:) expects it")
        #expect(row[2].x + row[2].width == row[3].x, "↻ and ⌄ touch")
        #expect(row[3].x + row[3].width == 262 - SidebarHeaderLayout.edgeInset)
        #expect(row[1].x - (row[0].x + row[0].width) == 2)
    }

    /// Arc's title-row boxes sit 1 pt above the traffic lights' centre while their glyphs stay on it: in @giladgd's
    /// pixel-aligned captures (#942, 1 px = 1 pt) the lights fill y 18..31 and every hover box in Developer Mode's row
    /// (the toggle, ← → and ⌄) fills y 8..39, its glyph y 18..31. Cra's boxes were centred on the lights (y 9..40).
    /// Victor, 15 Dec: the toggle goes 1 pt up, as Arc's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1730"))
    func titleRowBoxesSitAPointAboveTheLightsWithTheGlyphOnThem() {
        let lightsTop = 18.0, lightsBottom = 32.0, centre = (lightsTop + lightsBottom) / 2
        let box = SidebarHeaderLayout.titleRowBox(centre: centre, height: 32)
        #expect(box.y == 8 && box.y + 32 == 40, "Arc's box: y 8..39")
        #expect(box.y + 16 + SidebarHeaderLayout.titleRowBoxRaise == centre, "the glyph, dropped by the raise, is on the lights' centre")
        #expect(SidebarHeaderLayout.titleRowBoxRaise == 1)
    }

    /// With combined tabs (a split) and the toolbar hidden, each pane's bar has ← → and ↻, so the sidebar's title row
    /// keeps only the toggle, as Arc's does; a single tab keeps ← → ↻ there, and the toolbar shown never has them.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1796"))
    func aSplitLeavesTheTitleRowToTheToggle() {
        typealias L = SidebarHeaderLayout
        #expect(L.titleRowButtons(toolbarShown: false, splitShown: true, developerMode: false) == .toggleOnly)
        #expect(L.titleRowButtons(toolbarShown: false, splitShown: false, developerMode: false) == .navigation)
        #expect(L.titleRowButtons(toolbarShown: true, splitShown: false, developerMode: false) == .toggleOnly)
        #expect(L.titleRowButtons(toolbarShown: true, splitShown: true, developerMode: false) == .toggleOnly)
        #expect(L.titleRowButtons(toolbarShown: true, splitShown: false, developerMode: true) == .developer)
        #expect(L.titleRowButtons(toolbarShown: false, splitShown: false, developerMode: true) == .developer)
    }
}
