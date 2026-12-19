import CoreGraphics
import CraCore
import Foundation
import Testing

/// A tab pinned to one side of the window (SideTab): its column, the panes beside it, and windows.json.
struct SideTabTests {
    static let bounds = CGRect(x: 0, y: 0, width: 1200, height: 800)

    @Test func leftColumnSitsLeftOfThePanes() {
        let f = SideTabLayout.frames(in: Self.bounds, side: .left, width: 400, gap: 10, pages: 400)
        #expect(f.column == CGRect(x: 0, y: 0, width: 400, height: 800))
        #expect(f.panes == CGRect(x: 410, y: 0, width: 790, height: 800))
    }

    @Test func rightColumnSitsRightOfThePanes() {
        let f = SideTabLayout.frames(in: Self.bounds, side: .right, width: 400, gap: 10, pages: 400)
        #expect(f.column == CGRect(x: 800, y: 0, width: 400, height: 800))
        #expect(f.panes == CGRect(x: 0, y: 0, width: 790, height: 800))
    }

    /// A content area that starts past the sidebar (or left of the extension side panel) keeps the column inside it.
    @Test func columnStaysInsideAnOffsetArea() {
        let area = CGRect(x: 300, y: 0, width: 900, height: 800)
        let left = SideTabLayout.frames(in: area, side: .left, width: 300, gap: 10, pages: 400)
        #expect(left.column.minX == 300 && left.panes.minX == 610 && left.panes.maxX == 1200)
        let right = SideTabLayout.frames(in: area, side: .right, width: 300, gap: 10, pages: 400)
        #expect(right.column.maxX == 1200 && right.panes.minX == 300 && right.panes.maxX == 890)
    }

    /// Dragged too wide, the column leaves the pages their room; too narrow, it keeps a split pane's minimum.
    @Test func widthStaysWithinLimitsAndLeavesThePagesRoom() {
        #expect(SideTabLayout.clamp(2000, container: 1200, gap: 10, pages: 400) == 790)
        #expect(SideTabLayout.clamp(50, container: 1200, gap: 10, pages: 400) == SideTabLayout.minimumWidth)
        // A window too narrow for both: the column keeps its minimum, the panes get the rest.
        let f = SideTabLayout.frames(in: CGRect(x: 0, y: 0, width: 500, height: 800), side: .left, width: 400, gap: 10, pages: 400)
        #expect(f.column.width == 220 && f.panes.width == 270)
    }

    /// Settings ▸ Links ▸ "Pin tabs to the side of the window": off unless turned on, and kept in settings.json.
    @Test func settingIsOffByDefault() throws {
        #expect(AppSettings().sideTabs == false)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).sideTabs == false)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data(#"{"sideTabs": true}"#.utf8)).sideTabs == true)
    }

    @Test func rowSaysWhichSide() {
        #expect(SideTab(tabID: UUID(), side: .left).rowSubtitle == "Pinned to Left Side")
        #expect(SideTab(tabID: UUID(), side: .right).rowSubtitle == "Pinned to Right Side")
    }

    /// Saved with its window and loaded back; a window saved before side tabs, or with a broken one, has none.
    @Test func sideTabIsKeptInWindowsJSON() throws {
        let tab = UUID()
        var prefs = WindowPrefs()
        prefs.windows[0].sideTab = SideTab(tabID: tab, side: .right, width: 512)
        let data = try JSONEncoder().encode(prefs)
        let back = try JSONDecoder().decode(WindowPrefs.self, from: data)
        #expect(back.windows[0].sideTab == SideTab(tabID: tab, side: .right, width: 512))

        let none = try JSONDecoder().decode(WindowSession.self, from: Data(#"{"sidebarVisible": true}"#.utf8))
        #expect(none.sideTab == nil)
        let broken = try JSONDecoder().decode(WindowSession.self, from: Data(#"{"sideTab": {"side": "left"}}"#.utf8))
        #expect(broken.sideTab == nil, "no tab id: no side tab, and the window still loads")
        let partial = try JSONDecoder().decode(SideTab.self, from: Data(#"{"tabID": "\#(tab.uuidString)"}"#.utf8))
        #expect(partial == SideTab(tabID: tab, side: .left, width: SideTabLayout.initialWidth))
        // No side tab: the window is written as before, without the key.
        let plain = try JSONEncoder().encode(WindowSession())
        #expect(!String(decoding: plain, as: UTF8.self).contains("sideTab"))
    }
}
