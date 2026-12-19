import CoreGraphics
import CraCore
import Foundation
import Testing

/// App Settings ▸ Duo Layout (#1734): on an iPhone Duo, Cra's buttons in the side column beside the camera (#1682),
/// or in the bar along the bottom with the page the full width, as on other iPhones.
struct MobileDuoLayoutTests {
    static let closed = CGSize(width: 466, height: 678)
    static let open = CGSize(width: 951, height: 669)

    /// Bottom Bar: no rail, closed and upright or open, so the page has the full width and the bar its bottom.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1734")) func theBottomBarGivesTheDuoNoRail() {
        #expect(MobileSideRail.rail(size: Self.closed, safeLeft: 0, safeRight: 84, layout: .bottomBar) == nil)
        #expect(MobileSideRail.rail(size: Self.closed, safeLeft: 84, safeRight: 0, layout: .bottomBar) == nil)
        #expect(MobileSideRail.rail(size: Self.open, safeLeft: 0, safeRight: 69, layout: .bottomBar) == nil)
    }

    /// Side Column keeps #1682's rail, where it was.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1734")) func theSideColumnKeepsTheRail() {
        #expect(MobileSideRail.rail(size: Self.closed, safeLeft: 0, safeRight: 84, layout: .sideColumn) == .init(edge: .right, width: 84))
        #expect(MobileSideRail.rail(size: Self.open, safeLeft: 0, safeRight: 69, layout: .sideColumn) == .init(edge: .right, width: 69))
    }

    /// The setting shows only where the Duo's column is (`column`), whichever layout is picked: not on an iPhone,
    /// upright or on its side, not on an iPad, not on the closed Duo on its side, which keeps its bar either way.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1734")) func onlyTheDuoOffersTheSetting() {
        #expect(MobileSideRail.column(size: Self.closed, safeLeft: 0, safeRight: 84) != nil)
        #expect(MobileSideRail.column(size: Self.open, safeLeft: 69, safeRight: 0) != nil)
        #expect(MobileSideRail.column(size: CGSize(width: 678, height: 466), safeLeft: 0, safeRight: 84) == nil)
        #expect(MobileSideRail.column(size: CGSize(width: 402, height: 874), safeLeft: 0, safeRight: 0) == nil)
        #expect(MobileSideRail.column(size: CGSize(width: 874, height: 402), safeLeft: 62, safeRight: 62) == nil)
        #expect(MobileSideRail.column(size: CGSize(width: 1032, height: 1376), safeLeft: 0, safeRight: 0) == nil)
    }

    /// With the bottom bar the page runs under the open Duo's column, and still gets no room to slide sideways by
    /// the column's width (the bug #1734 reported, which the rail had fixed).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1734")) func theBottomBarStillGivesPagesNoRoomToSlideSideways() {
        let rail = MobileSideRail.rail(size: Self.open, safeLeft: 0, safeRight: 69, layout: .bottomBar)
        #expect(rail == nil)
        #expect(MobileSideInsets.pageScroll(size: Self.open, safeLeft: 0, safeRight: 69) == (0, 0))
    }

    /// settings.json from a build before the setting loads with the side column; a picked layout is kept.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1734")) func settingsKeepTheLayoutAndOlderFilesLoadTheSideColumn() throws {
        let older = try JSONDecoder().decode(MobileSettings.self, from: Data(#"{"searchEngine":"bing"}"#.utf8))
        #expect(older.duoLayout == .sideColumn)
        var settings = older
        settings.duoLayout = .bottomBar
        let saved = try JSONDecoder().decode(MobileSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.duoLayout == .bottomBar)
        let unknown = try JSONDecoder().decode(MobileSettings.self, from: Data(#"{"duoLayout":"floating"}"#.utf8))
        #expect(unknown.duoLayout == .sideColumn)
        #expect(MobileDuoLayout.allCases.map(\.label) == ["Side Column", "Bottom Bar", "Bar When Closed"])
    }

    /// Bar When Closed (#1916): the rail on the open screen, where the page has room beside it, and the bar
    /// along the bottom on the closed one, where the column would cut the page short.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1916")) func barWhenClosedKeepsTheRailOnlyOpen() {
        #expect(MobileSideRail.rail(size: Self.open, safeLeft: 0, safeRight: 69, layout: .barWhenClosed) == .init(edge: .right, width: 69))
        #expect(MobileSideRail.rail(size: Self.open, safeLeft: 69, safeRight: 0, layout: .barWhenClosed) == .init(edge: .left, width: 69))
        #expect(MobileSideRail.rail(size: Self.closed, safeLeft: 0, safeRight: 84, layout: .barWhenClosed) == nil)
        #expect(MobileSideRail.rail(size: Self.closed, safeLeft: 84, safeRight: 0, layout: .barWhenClosed) == nil)
        // Elsewhere there's no column to keep: an iPhone, an iPad.
        #expect(MobileSideRail.rail(size: CGSize(width: 402, height: 874), safeLeft: 0, safeRight: 0, layout: .barWhenClosed) == nil)
        #expect(MobileSideRail.rail(size: CGSize(width: 1032, height: 1376), safeLeft: 0, safeRight: 0, layout: .barWhenClosed) == nil)
    }

    /// The pick is kept in settings.json. A Cra from before it reads the unknown value as the side column, its default.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1916")) func barWhenClosedIsSaved() throws {
        var settings = MobileSettings()
        settings.duoLayout = .barWhenClosed
        let json = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        #expect(json.contains(#""duoLayout":"barWhenClosed""#))
        #expect(try JSONDecoder().decode(MobileSettings.self, from: Data(json.utf8)).duoLayout == .barWhenClosed)
    }
}
