import Foundation
import Testing
@testable import CraCore

/// Interface size (Ideas #1754; Cra's own, not in Arc): Cra's own chrome at 85 % to 125 % of Arc's, every length Arc's
/// times the size, rounded once to a whole point. The sidebar's rows and favorites first.
@Suite struct InterfaceSizeTests {
    static let sizes = stride(from: 85, through: 125, by: 5).map { InterfaceSize(Double($0) / 100) }
    static let heights = Array(stride(from: TabSize.heightRange.lowerBound, through: TabSize.heightRange.upperBound, by: 1))
    static let texts = Array(stride(from: TabSize.textRange.lowerBound, through: TabSize.textRange.upperBound, by: 1))

    /// San Francisco's line at `points`, as a label measures it: about 1.2 × the size, up to a whole point (14 → 17).
    static func line(_ points: CGFloat) -> CGFloat { (points * 1.2).rounded(.up) }

    /// Arc's 100 % by default; an older settings.json without the key loads it; a stored value draws as the nearest
    /// step and anything unreadable is Arc's, with the rest of the file still loading.
    @Test func arcByDefaultAndTolerantlyRead() throws {
        #expect(AppSettings().interfaceSize == 1 && AppSettings().tabSize.interfaceSize == .arc)
        let fresh = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(fresh.interfaceSize == 1 && fresh.tabSize == .arc)
        let garbage = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"interfaceSize":"big","translucentSidebar":true}"#.utf8))
        #expect(garbage.interfaceSize == 1 && garbage.translucentSidebar, "an unreadable size is Arc's and the file still loads")
        let between = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"interfaceSize":1.13}"#.utf8))
        #expect(between.interfaceSize == 1.15 && between.tabSize.interfaceSize == InterfaceSize(1.15))
        let past = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"interfaceSize":3}"#.utf8))
        #expect(past.interfaceSize == 1.25)
        var s = AppSettings()
        s.interfaceSize = 1.2
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.interfaceSize == 1.2 && back.tabSize.rowHeight == 48)
    }

    /// Reported like the sidebar's other sizes, and only when it isn't Arc's.
    @Test func reported() {
        #expect(UsageStats.reportedSettings.contains("interfaceSize"))
        #expect(UsageStats.changedSettings(AppSettings())["interfaceSize"] == nil)
        var s = AppSettings()
        s.interfaceSize = 1.1
        #expect(UsageStats.changedSettings(s)["interfaceSize"] == "1.1")
    }

    /// The nearest 5 % step within 85–125 %; anything unreadable is Arc's.
    @Test(arguments: [(0.5, 0.85), (0.85, 0.85), (0.87, 0.85), (0.88, 0.9), (1, 1), (1.02, 1), (1.13, 1.15), (1.24, 1.25),
                      (1.3, 1.25), (.nan, 1), (.infinity, 1), (-.infinity, 1)])
    func clamps(stored: Double, drawn: Double) {
        #expect(InterfaceSize.clamped(stored) == drawn)
        #expect(InterfaceSize(stored).value == drawn)
    }

    @Test func stepsAndRange() {
        #expect(InterfaceSize.range == 0.85...1.25 && InterfaceSize.step == 0.05)
        #expect(Self.sizes.map(\.percent) == [85, 90, 95, 100, 105, 110, 115, 120, 125])
        #expect(InterfaceSize.arc.value == 1 && InterfaceSize.range.contains(InterfaceSize.arc.value))
    }

    /// Arc's length times the size, rounded once to a whole point; at 100 % Arc's own.
    @Test func scalesToWholePoints() {
        #expect(InterfaceSize(1.25).scaled(47) == 59 && InterfaceSize(0.85).scaled(47) == 40)
        #expect(InterfaceSize(0.85).scaled(10) == 9, "8.5 rounds up, not to the even 8")
        #expect(InterfaceSize(1.1).scaled(7.5) == 8 && InterfaceSize(1.2).scaled(13.5) == 16)
        for arc in stride(from: 0.0, through: 60, by: 0.25) {
            #expect(InterfaceSize.arc.scaled(CGFloat(arc)) == CGFloat(arc).rounded(), "100 % is Arc's (\(arc))")
            for size in Self.sizes {
                let v = size.scaled(CGFloat(arc))
                #expect(v == v.rounded() && abs(v - CGFloat(arc) * CGFloat(size.value)) <= 0.5 + 1e-9)
            }
        }
    }

    /// One rounding to pixels: whole pixels at 1x and half points at 2x.
    @Test func pixelSnap() {
        #expect(PixelSnap.snap(10.3, scale: 1) == 10 && PixelSnap.snap(10.3, scale: 2) == 10.5)
        #expect(PixelSnap.snap(10.76, scale: 2) == 11 && PixelSnap.snap(10.74, scale: 2) == 10.5)
        #expect(PixelSnap.snap(10.4, scale: 3) == CGFloat(31) / 3)
        #expect(PixelSnap.snap(10.6, scale: 0) == 11, "no scale yet reads as 1x")
    }

    /// At 100 % every size the sidebar draws is today's, for every Tab height and Text size.
    @Test func arcsSizeChangesNothing() {
        for h in Self.heights {
            for t in Self.texts {
                let s = TabSize(height: h, text: t, interfaceSize: .arc)
                let row = CGFloat(h)
                #expect(s == TabSize(height: h, text: t))
                #expect(s.rowHeight == row && s.textSize == CGFloat(t) && s.rowSpacing == 1)
                #expect(s.rowCorner == (row / 4).rounded())
                #expect(s.tabFillCorner == ((row - 2 * TabSize.fillInset) / 3).rounded())
                #expect(s.tileHeight == (47 - (40 - row) * 11 / 8).rounded())
                #expect(s.arcRowHeight == row && s.arcTextSize == CGFloat(t))
            }
        }
        #expect(TabSize.arc.rowHeight == 40 && TabSize.arc.textSize == 14 && TabSize.arc.rowCorner == 10
                && TabSize.arc.tabFillCorner == 12 && TabSize.arc.tileHeight == 47)
        #expect(SidebarWidth.minimum(for: .arc) == 164 && SidebarResize.snapWidth(for: .arc) == SidebarResize.snapWidth)
        for perRow in FavoritesLayout.perRowRange {
            for narrow in [false, true] {
                let size = TabSize(narrow: narrow, favoritesPerRow: perRow)
                let grid = FavoritesLayout(count: 6, width: 312, size: size)
                #expect(grid.spacing == (grid.dense ? 6 : 8) && grid.leastTileWidth == (grid.dense ? 32 : 47))
            }
        }
    }

    /// Tab height and Text size keep their meaning in Arc's points: a 36 pt row is 36 × the size, the same share of
    /// Arc's 40 at every size. The 1 pt gap between rows and the fill's 2 pt inset stay.
    @Test func tabSizeFollowsTheSize() {
        let s = TabSize(height: 36, text: 13, interfaceSize: InterfaceSize(1.25))
        #expect(s.arcRowHeight == 36 && s.rowHeight == 45 && s.textSize == 16 && s.rowSpacing == 1)
        #expect(s.rowCorner == 11 && s.tabFillCorner == 13 && s.tileHeight == 52)
        let arc = TabSize(interfaceSize: InterfaceSize(0.85))
        #expect(arc.rowHeight == 34 && arc.textSize == 12 && arc.rowCorner == 9 && arc.tabFillCorner == 10 && arc.tileHeight == 40)
        #expect(arc.height(rows: 2) == 69)
        #expect(TabSize(interfaceSize: InterfaceSize(1.1)) != TabSize.arc, "a size change reaches the windows' compare-and-push")
    }

    /// Every size, Tab height and Text size: whole points, corners that keep a straight edge, tiles that hold their
    /// favicon, titles that fit the row, and nothing smaller at a larger size.
    @Test func everySizeIsWholeAndFits() {
        func whole(_ v: CGFloat) -> Bool { v == v.rounded() }
        for size in Self.sizes {
            for h in Self.heights {
                for t in Self.texts {
                    let s = TabSize(height: h, text: t, interfaceSize: size)
                    let at = "\(size.percent) % h\(h) t\(t)"
                    #expect([s.rowHeight, s.textSize, s.rowSpacing, s.rowCorner, s.tabFillCorner, s.tileHeight].allSatisfy(whole), "\(at)")
                    #expect(s.rowCorner * 2 < s.rowHeight, "\(at)")
                    #expect(s.tabFillCorner * 2 < s.rowHeight - 2 * TabSize.fillInset, "a tab's fill keeps a straight edge, \(at)")
                    #expect(s.tileHeight >= size.scaled(16) + 2 * size.scaled(6), "a tile holds its favicon with room, \(at)")
                    #expect(s.rowHeight >= Self.line(s.textSize) + 2 * size.scaled(4), "the title fits the row, \(at)")
                    if h > Self.heights[0] {
                        let lower = TabSize(height: h - 1, text: t, interfaceSize: size)
                        #expect(s.rowHeight >= lower.rowHeight && s.tileHeight >= lower.tileHeight && s.rowCorner >= lower.rowCorner, "\(at)")
                    }
                    if size.percent > 85 {
                        let smaller = TabSize(height: h, text: t, interfaceSize: InterfaceSize(size.value - 0.05))
                        #expect(s.rowHeight >= smaller.rowHeight && s.textSize >= smaller.textSize && s.tileHeight >= smaller.tileHeight, "\(at)")
                    }
                }
            }
        }
    }

    /// The line under a title (#1174) follows the same rule at every size, on the drawn row and labels: Arc's 40 pt row
    /// with its 14 pt title has room for it, a taller row or a smaller title never loses it, and where it starts to fit
    /// stays within a point of 100 %'s 36 pt (the fill's 2 pt inset doesn't scale, so rounding moves it by one).
    @Test func subtitleRuleHoldsAtEverySize() {
        func fits(_ s: TabSize) -> Bool {
            TabSize.fitsSubtitle(rowHeight: s.rowHeight, titleLine: Self.line(s.textSize),
                                 subtitleLine: Self.line(s.interfaceSize.scaled(11)))
        }
        #expect(fits(TabSize(height: 36)) && !fits(TabSize(height: 35)), "100 %: Arc's title just fits at 36 pt (#1174)")
        for size in Self.sizes {
            #expect(fits(TabSize(interfaceSize: size)), "Arc's row keeps its second line at \(size.percent) %")
            let first = Self.heights.first { fits(TabSize(height: $0, interfaceSize: size)) }
            #expect(first.map { abs($0 - 36) <= 1 } == true, "\(size.percent) %: from \(String(describing: first))")
            for t in Self.texts {
                var fitted = false
                for h in Self.heights {
                    let now = fits(TabSize(height: h, text: t, interfaceSize: size))
                    #expect(!fitted || now, "a taller row keeps the line, \(size.percent) % h\(h) t\(t)")
                    fitted = now
                    if t > Self.texts[0], now {
                        #expect(fits(TabSize(height: h, text: t - 1, interfaceSize: size)), "a smaller title keeps it too")
                    }
                }
            }
        }
    }

    /// The narrowest sidebar follows the size; the widest stays Arc's 500 pt, and a width in range stays as dragged.
    @Test func sidebarMinimumScales() {
        #expect(SidebarWidth.minimum(for: InterfaceSize(0.85)) == 139 && SidebarWidth.minimum(for: InterfaceSize(1.25)) == 205)
        #expect(SidebarWidth.clamped(150, size: InterfaceSize(0.85)) == 150 && SidebarWidth.clamped(150) == 164)
        #expect(SidebarWidth.clamped(180, size: InterfaceSize(1.25)) == 205 && SidebarWidth.clamped(600, size: InterfaceSize(1.25)) == 500)
        #expect(SidebarWidth.clamped(240, size: InterfaceSize(1.25)) == 240)
        var r = SidebarResize(startWidth: 300, size: InterfaceSize(1.25))
        #expect(r.update(translation: -200, speed: 400) == .width(205), "a drag stops at the larger minimum")
        #expect(r.update(translation: -250, speed: 400) == .hidden, "and still hides under Arc's 82 pt")
    }

    /// The drag's snap and the double click's width are where four favorites fit at that size, added up from the grid's
    /// own scaled parts: four columns there, and a point narrower Arc's 2 × 2.
    @Test func snapIsWhereFourFavoritesFit() {
        #expect(SidebarResize.snapWidth(for: InterfaceSize(1.25)) == 286 && SidebarResize.snapWidth(for: InterfaceSize(0.85)) == 195)
        for size in Self.sizes {
            let snap = SidebarResize.snapWidth(for: size), inset = Double(size.scaled(8))
            #expect(SidebarResize.doubleClickWidth(for: size) == snap)
            let tabSize = TabSize(interfaceSize: size)
            #expect(FavoritesLayout(count: 4, width: CGFloat(snap - 2 * inset), size: tabSize).columns == 4, "\(size.percent) %")
            #expect(FavoritesLayout(count: 4, width: CGFloat(snap - 1 - 2 * inset), size: tabSize).columns == 2, "\(size.percent) %")
            var r = SidebarResize(startWidth: 400, size: size)
            #expect(r.update(translation: snap + 5 - 400, speed: 10) == .width(snap), "\(size.percent) %")
        }
    }

    /// A row of favorites is its tiles and gaps added up, so it never runs past the sidebar and wraps: every
    /// size, Favorites per row, narrow sidebar on and off, stretch on and off, and every width from
    /// the size's narrowest sidebar to Arc's widest. One size a case, so the sizes run side by side.
    @Test(arguments: sizes) func favoritesRowsNeverOverflow(size: InterfaceSize) {
        var failures: [String] = []
        let inset = size.scaled(8)
        let narrowest = Int(SidebarWidth.minimum(for: size)), widest = Int(SidebarWidth.maximum)
        for h in [28.0, 44] {
            for perRow in FavoritesLayout.perRowRange {
                for narrow in [false, true] {
                    for stretch in [false, true] {
                        let tabSize = TabSize(height: h, narrow: narrow, favoritesPerRow: perRow,
                                              stretchLastFavoritesRow: stretch, interfaceSize: size)
                        for sidebar in narrowest...widest {
                            let width = CGFloat(sidebar) - 2 * inset
                            for count in [1, 4, 5, 9, 13] {
                                if let f = Self.overflow(FavoritesLayout(count: count, width: width, size: tabSize)) {
                                    failures.append("h\(h) perRow \(perRow) narrow \(narrow) stretch \(stretch) sidebar \(sidebar) count \(count): \(f)")
                                }
                            }
                        }
                    }
                }
            }
        }
        #expect(failures.isEmpty, "\(size.percent) %: \(failures.count) grids overflow, first: \(failures.prefix(3))")
    }

    /// What's wrong with `g`, or nil: n tiles and n − 1 gaps fill the row exactly, a tile is no narrower than the
    /// grid's least unless there is only one column, every tile lies inside the row (Arc places each on a half point, so
    /// a quarter point of slack), tiles never overlap, rows are whole points, and the rows are as many as the columns
    /// leave.
    static func overflow(_ g: FavoritesLayout) -> String? {
        let n = g.columns, spacing = g.spacing
        if n < 1 || (g.dense && n > g.size.favoritesPerRow) || (!g.dense && n > FavoritesLayout.arcPerRow) { return "columns \(n)" }
        if abs(CGFloat(n) * g.tileWidth + CGFloat(n - 1) * spacing - g.width) > 1e-6 { return "row \(g.tileWidth) × \(n)" }
        if n > 1, g.tileWidth < g.leastTileWidth { return "tile \(g.tileWidth) under \(g.leastTileWidth)" }
        if g.rows != (g.count + n - 1) / n { return "rows \(g.rows)" }
        if g.rowHeight != g.rowHeight.rounded() || spacing != spacing.rounded() || g.gridHeight != g.gridHeight.rounded() {
            return "fractional row \(g.rowHeight) gap \(spacing)"
        }
        var previous: CGRect?
        for i in 0..<g.count {
            let f = g.frame(at: i)
            if f.minX < 0 || f.maxX > g.width + 0.25 { return "tile \(i) at \(f.minX)–\(f.maxX) of \(g.width)" }
            if f.minY != CGFloat(i / n) * (g.rowHeight + spacing) { return "tile \(i) wrapped to y \(f.minY)" }
            if let p = previous, p.minY == f.minY, p.maxX > f.minX { return "tiles \(i - 1) and \(i) overlap" }
            previous = f
        }
        return nil
    }
}
