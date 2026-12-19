import Foundation
import Testing
@testable import CraCore

/// Discussions #637: a compact sidebar, its rows closer together than Arc's.
@Suite struct SidebarDensityTests {
    /// Arc's by default, an older settings.json without the key loads Arc's, and it's not reported.
    @Test func arcByDefault() throws {
        #expect(AppSettings().sidebarDensity == .arc)
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(s.sidebarDensity == .arc)
        #expect(UsageStats.reportedSettings.contains("sidebarDensity"))
    }

    /// Saved and read back; a value from a newer Cra loads Arc's instead of failing the file.
    @Test func savedAndReadBack() throws {
        var s = AppSettings()
        s.sidebarDensity = .compact
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.sidebarDensity == .compact)
        let unknown = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"sidebarDensity":"tiny","translucentSidebar":true}"#.utf8))
        #expect(unknown.sidebarDensity == .arc, "an unknown density falls back to Arc's")
        #expect(unknown.translucentSidebar, "and the rest of the file still loads")
    }

    /// Arc's rows are Arc 1.168's 40 pt on a 41 pt pitch; compact's are 32 on 33, so 30 tabs take
    /// 989 pt where Arc's take 1,229, about a quarter more tabs in the same height.
    @Test func compactFitsAQuarterMore() {
        #expect(SidebarDensity.arc.rowHeight == 40 && SidebarDensity.arc.rowSpacing == 1 && SidebarDensity.arc.rowCorner == 10,
                "Arc's density keeps Arc's measured row")
        #expect(SidebarDensity.compact.rowHeight == 32 && SidebarDensity.compact.rowCorner == 8)
        #expect(SidebarDensity.arc.height(rows: 30) == 1229)
        #expect(SidebarDensity.compact.height(rows: 30) == 989)
        #expect(SidebarDensity.compact.height(rows: 0) == 0 && SidebarDensity.compact.height(rows: 1) == 32)
        let screen: CGFloat = 700
        let fit = { (d: SidebarDensity) in Int((screen + d.rowSpacing) / (d.rowHeight + d.rowSpacing)) }
        #expect(fit(.arc) == 17 && fit(.compact) == 21, "a 13-inch sidebar's 700 pt of tabs holds 21 rows, not 17")
    }
}

/// Discussions #637: compact favorites are shorter, not narrower, so the grid keeps Arc's columns.
@Suite struct CompactFavoritesTests {
    @Test func shorterTilesSameColumns() {
        let arc = FavoritesLayout(count: 6, width: 312)
        let compact = FavoritesLayout(count: 6, width: 312, density: .compact)
        #expect(arc.columns == compact.columns && arc.tileWidth == compact.tileWidth, "the columns stay Arc's")
        #expect(arc.frame(at: 4).height == 47 && compact.frame(at: 4).height == 36)
        #expect(arc.gridHeight == 2 * 47 + 8 && compact.gridHeight == 2 * 36 + 8)
        #expect(compact.frame(at: 3).minY == CGFloat(44), "the second row starts under the shorter first")
        #expect(compact.slot(at: CGPoint(x: 1, y: 40)) == 3 && arc.slot(at: CGPoint(x: 1, y: 40)) == 0,
                "a drop 40 pt down lands in compact's second row, Arc's first")
    }
}

/// Settings ▸ Tabs ▸ Tab height and Text size (Discussions #637 and SherpaScott on Discord, 30 Nov 2026): two
/// sliders in whole points that end at Arc's row and title, replacing the Compact tabs switch.
@Suite struct TabSizeTests {
    /// Arc's 40 pt row and 14 pt title by default, and an older settings.json without the keys loads Arc's.
    @Test func arcByDefault() throws {
        #expect(AppSettings().tabSize == .arc)
        #expect(TabSize.arc.rowHeight == 40 && TabSize.arc.textSize == 14 && TabSize.arc.rowCorner == 10 && TabSize.arc.tileHeight == 47)
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(s.tabHeight == 40 && s.tabTextSize == 14 && s.sidebarDensity == .arc)
        #expect(UsageStats.reportedSettings.isSuperset(of: ["tabHeight", "tabTextSize"]))
    }

    /// Cra 0.1.60's Compact tabs switch loads as a 32 pt Tab height, so nobody's sidebar changes on update.
    @Test func compactSwitchLoadsAs32() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"sidebarDensity":"compact"}"#.utf8))
        #expect(s.tabHeight == 32 && s.tabTextSize == 14)
        #expect(s.tabSize.rowHeight == SidebarDensity.compact.rowHeight && s.tabSize.rowCorner == 8 && s.tabSize.tileHeight == 36,
                "the same rows and tiles the switch drew")
        let saved = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"sidebarDensity":"compact","tabHeight":38}"#.utf8))
        #expect(saved.tabHeight == 38, "a saved height wins over the old switch")
    }

    /// Saved and read back; the old switch is written in step, so an older Cra keeps close rows for any lower
    /// height and Arc's at 40.
    @Test func savedAndReadBackWithTheOldSwitch() throws {
        var s = AppSettings()
        s.tabHeight = 30
        s.tabTextSize = 12
        #expect(s.sidebarDensity == .compact)
        let data = try JSONEncoder().encode(s)
        let back = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(back.tabHeight == 30 && back.tabTextSize == 12 && back.sidebarDensity == .compact)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["sidebarDensity"] as? String == "compact", "what Cra 0.1.60 reads")
        s.tabHeight = 40
        #expect(s.sidebarDensity == .arc)
        s.tabHeight = 39
        #expect(s.sidebarDensity == .compact)
        let unreadable = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"tabHeight":"tall","tabTextSize":true,"translucentSidebar":true}"#.utf8))
        #expect(unreadable.tabSize == .arc && unreadable.translucentSidebar, "an unreadable value is Arc's and the file still loads")
    }

    /// A stored value outside a slider draws as the nearest one, in whole points.
    @Test(arguments: [(-5.0, 28.0), (27.4, 28), (33.6, 34), (40, 40), (43.6, 44), (90, 44), (.nan, 40), (.infinity, 40)])
    func heightClamps(stored: Double, drawn: Double) {
        #expect(TabSize.clampedHeight(stored) == drawn)
        #expect(TabSize(height: stored).rowHeight == CGFloat(drawn))
    }

    @Test(arguments: [(0.0, 11.0), (10.6, 11), (12.4, 12), (13, 13), (15.6, 16), (20, 16), (.nan, 14)])
    func textClamps(stored: Double, drawn: Double) {
        #expect(TabSize.clampedText(stored) == drawn)
        #expect(TabSize(text: stored).textSize == CGFloat(drawn))
    }

    /// The corner and favorite tiles follow the height: Arc's at 40, the switch's at 32, never a tile lower than
    /// a favicon with room round it.
    @Test func cornerAndTilesFollowTheHeight() {
        let at = { (h: Double) in TabSize(height: h) }
        #expect(at(40).rowCorner == 10 && at(32).rowCorner == 8 && at(28).rowCorner == 7)
        #expect(at(40).tabFillCorner == 12 && at(32).tabFillCorner == 9 && at(28).tabFillCorner == 8,
                "Arc 1.177's 12 pt on its 36 pt tab fill, a third of the fill at Cra's other heights (PR #1690)")
        #expect(at(40).tileHeight == 47 && at(32).tileHeight == 36 && at(28).tileHeight == 31)
        for h in stride(from: 28.0, through: TabSize.heightRange.upperBound, by: 1) {
            let s = at(h)
            #expect(s.tileHeight >= 16 + 2 * 6 && s.rowCorner * 2 < s.rowHeight)
            #expect(s.tabFillCorner * 2 < s.rowHeight - 2 * TabSize.fillInset, "a tab's fill keeps a straight edge")
            #expect(h == 28 || s.tileHeight >= at(h - 1).tileHeight, "taller rows never make shorter tiles")
        }
        #expect(FavoritesLayout(count: 6, width: 312, size: at(28)).frame(at: 4).height == 31)
        #expect(FavoritesLayout(count: 6, width: 312, size: at(28)).columns == FavoritesLayout(count: 6, width: 312).columns)
    }

    /// Text size past Arc's 14 pt grows the favorite tiles, their icons and the space's name with the titles (#1919,
    /// Victor on Discord); Arc's and smaller keep Arc's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1919")) func favoritesAndSpaceNameGrowWithTheTextSize() {
        let at = { (text: Double) in TabSize(text: text) }
        for text in [11.0, 12, 13, 14] {
            #expect(at(text).tileHeight == 47 && at(text).tileFavicon == 16 && at(text).spaceNameSize == 13, "\(text) pt keeps Arc's")
        }
        #expect(at(15).tileHeight == 50 && at(15).tileFavicon == 17 && at(15).spaceNameSize == 14)
        #expect(at(16).tileHeight == 54 && at(16).tileFavicon == 18 && at(16).spaceNameSize == 15)
        #expect(TabSize(height: 32, text: 16).tileHeight == 41, "a lower row's shorter tile grows the same way")
        #expect(FavoritesLayout(count: 4, width: 312, size: at(16)).gridHeight == 54, "the grid takes the taller tiles")
    }

    /// On a high-resolution MacBook Arc's 40 pt row and 14 pt title, the sliders' ends, still looked small (#1152): both
    /// go a little further, to 44 pt and 16 pt. The defaults stay Arc's, and a saved size loads as it was.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1152"))
    func theSlidersGoALittlePastArcs() throws {
        #expect(TabSize.heightRange == 28...44)
        #expect(TabSize.textRange == 11...16)
        #expect(TabSize.clampedHeight(44) == 44 && TabSize.clampedHeight(90) == 44)
        #expect(TabSize.clampedText(16) == 16 && TabSize.clampedText(20) == 16)
        #expect(AppSettings().tabHeight == 40 && AppSettings().tabTextSize == 14)
        let fresh = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(fresh.tabSize == TabSize.arc && TabSize.arc.rowHeight == 40 && TabSize.arc.textSize == 14)
        let saved = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"tabHeight": 36, "tabTextSize": 13}"#.utf8))
        #expect(saved.tabSize.rowHeight == 36 && saved.tabSize.textSize == 13)
        // The tallest row: Arc's 1 pt gap, the corner and tiles on the same lines as below it; the largest text grows
        // the tiles by 8/7 (#1919), so 53 pt at Arc's text size and 60 at 16 pt.
        let tallest = TabSize(height: 44, text: 16)
        #expect(tallest.rowCorner == 11 && TabSize(height: 44).tileHeight == 53 && tallest.tileHeight == 60 && tallest.height(rows: 2) == 89)
    }

    /// Every pair fits: the largest title's line and the favicon both stand inside the lowest row.
    @Test func everyPairFits() {
        let line = TabSize.textRange.upperBound * 1.2  // San Francisco's line at 16 pt, ascender less descender, about 19.2 pt
        #expect(TabSize.heightRange.lowerBound >= line + 2 * 4)
        #expect(TabSize.heightRange.lowerBound >= 16 + 2 * 6)
        #expect(TabSize.heightRange.contains(TabSize.arcHeight) && TabSize.textRange.contains(TabSize.arcText),
                "Arc's sizes are on each slider (#1152 took them a little past)")
    }
}

/// Settings ▸ Tabs ▸ Space header (SherpaScott on Discord, 30 Nov 2026): off, the header goes with any number of
/// spaces and the space icons stay; Arc's single-space mode keeps hiding both with one space.
@Suite struct SpaceHeaderVisibilityTests {
    @Test func onByDefaultAndReported() throws {
        #expect(AppSettings().showSpaceHeader)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).showSpaceHeader)
        var s = AppSettings()
        s.showSpaceHeader = false
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).showSpaceHeader == false)
        #expect(UsageStats.reportedSettings.contains("showSpaceHeader"))
        let v = SpaceHeaderVisibility(AppSettings(), spaceCount: 3)
        #expect(!v.hidesHeader(standalone: false) && !v.hidesSpaceIcons(standalone: false))
    }

    @Test func offHidesTheHeaderButNotTheIcons() {
        for count in [1, 2, 5] {
            let v = SpaceHeaderVisibility(showSpaceHeader: false, showOnSingleSpace: true, spaceCount: count)
            #expect(v.hidesHeader(standalone: false), "hidden with \(count) spaces")
            #expect(!v.hidesSpaceIcons(standalone: false), "the icons change space, so they stay")
            #expect(!v.hidesHeader(standalone: true), "a Blank Window keeps its header")
            #expect(v.showAction == .showSpaceHeader)
        }
    }

    /// Arc's single-space mode, unchanged: one space hides the header and the lone icon, two spaces show both.
    @Test func arcsSingleSpaceModeUnchanged() {
        let one = SpaceHeaderVisibility(showSpaceHeader: true, showOnSingleSpace: false, spaceCount: 1)
        #expect(one.hidesHeader(standalone: false) && one.hidesSpaceIcons(standalone: false) && one.showAction == .showOnSingleSpace)
        #expect(!one.hidesHeader(standalone: true) && !one.hidesSpaceIcons(standalone: true))
        let two = SpaceHeaderVisibility(showSpaceHeader: true, showOnSingleSpace: false, spaceCount: 2)
        #expect(!two.hidesHeader(standalone: false) && !two.hidesSpaceIcons(standalone: false))
        let both = SpaceHeaderVisibility(showSpaceHeader: false, showOnSingleSpace: false, spaceCount: 1)
        #expect(both.hidesHeader(standalone: false) && both.hidesSpaceIcons(standalone: false))
    }

    /// The header's chevron is the only toggle on screen for a space's pinned tabs and folders (#1715): with the header
    /// hidden they show, and come back collapsed with it. A Blank Window keeps its header, so it keeps its collapse.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1715")) func pinnedTabsShowWhileTheHeaderIsHidden() {
        let shown = SpaceHeaderVisibility(AppSettings(), spaceCount: 3)
        #expect(shown.pinnedCollapsed(stored: true, standalone: false))
        #expect(!shown.pinnedCollapsed(stored: false, standalone: false))
        for hidden in [SpaceHeaderVisibility(showSpaceHeader: false, showOnSingleSpace: true, spaceCount: 3),
                       SpaceHeaderVisibility(showSpaceHeader: true, showOnSingleSpace: false, spaceCount: 1)] {
            #expect(!hidden.pinnedCollapsed(stored: true, standalone: false), "no chevron, nothing hidden behind it")
            #expect(hidden.pinnedCollapsed(stored: true, standalone: true), "a Blank Window shows its header")
            #expect(!hidden.canCollapsePinned(standalone: false))
        }
        #expect(shown.canCollapsePinned(standalone: false))
    }
}
