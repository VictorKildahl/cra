import CraCore
import CoreGraphics
import Foundation
import Testing

/// Settings ▸ Tabs ▸ "Tab card on hover", after Dia (Cra's own, not in Arc, off by default): a pointer resting on a tab
/// row opens a card right of the sidebar with the tab's full name.
struct TabHoverCardTests {
    @Test func offByDefaultAndReported() throws {
        #expect(!AppSettings().tabHoverCard, "off by default: Arc's row, its ✕ and its name tip")
        #expect(UsageStats.reportedSettings.contains("tabHoverCard"), "reported like every switch")
        let decoder = JSONDecoder()
        #expect(try !decoder.decode(AppSettings.self, from: Data("{}".utf8)).tabHoverCard)
        #expect(try decoder.decode(AppSettings.self, from: Data(#"{"tabHoverCard": true}"#.utf8)).tabHoverCard, "kept once switched on")
    }

    @Test func opensOnlyOnAPlainRestingRow() {
        // Row holds nothing about the tab itself, so a pinned tab, the open one and one shown under a closed folder open
        // their cards as a Today tab does.
        let today = TabHoverCard.Row()
        #expect(TabHoverCard.opens(setting: true, row: today), "a tab row at rest")

        #expect(!TabHoverCard.opens(setting: false, row: today), "off: Arc's row")
        #expect(!TabHoverCard.opens(setting: true, row: TabHoverCard.Row(renaming: true)), "a rename takes the row")
        #expect(!TabHoverCard.opens(setting: true, row: TabHoverCard.Row(dragging: true)), "a drag is on")
        #expect(!TabHoverCard.opens(setting: true, row: TabHoverCard.Row(buttonDown: true)), "a press, which may start a drag")
        #expect(!TabHoverCard.opens(setting: true, row: TabHoverCard.Row(scrolling: true)), "the list scrolled less than 0.2 s ago")
        #expect(TabHoverCard.opens(setting: true, row: TabHoverCard.Row(picks: 1)), "one pick is the row itself")
        #expect(!TabHoverCard.opens(setting: true, row: TabHoverCard.Row(picks: 2)), "two or more picked: their menu acts on all of them")
        #expect(!TabHoverCard.opens(setting: true, row: TabHoverCard.Row(previewCard: true)), "a pinned tab's Previews card wins")
    }

    @Test func cardCentresOnTheRowInsideTheWindow() {
        let height = TabHoverCardMetrics.height
        #expect(height == 91)
        #expect(TabHoverCardMetrics.width == 198)
        // Screen points, y up: the card's top is half its height above the row's middle.
        #expect(TabHoverCard.cardTop(rowMidY: 400, height: height, windowMinY: 0, windowMaxY: 900, inset: 18) == 445.5)
        // A row near the window's top: the card stays 18 pt below it.
        #expect(TabHoverCard.cardTop(rowMidY: 880, height: height, windowMinY: 0, windowMaxY: 900, inset: 18) == 882)
        // Near the bottom: 18 pt above it.
        #expect(TabHoverCard.cardTop(rowMidY: 30, height: height, windowMinY: 0, windowMaxY: 900, inset: 18) == 109)
        // A window that doesn't start at the screen's origin.
        #expect(TabHoverCard.cardTop(rowMidY: 520, height: height, windowMinY: 500, windowMaxY: 1400, inset: 18) == 609)
    }
}
