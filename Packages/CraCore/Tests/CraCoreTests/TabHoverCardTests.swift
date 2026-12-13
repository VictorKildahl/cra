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
        #expect(TabHoverCardMetrics.maxWidth == 198)
        // Screen points, y up: the card's top is half its height above the row's middle.
        #expect(TabHoverCard.cardTop(rowMidY: 400, height: height, windowMinY: 0, windowMaxY: 900, inset: 18) == 445.5)
        // A row near the window's top: the card stays 18 pt below it.
        #expect(TabHoverCard.cardTop(rowMidY: 880, height: height, windowMinY: 0, windowMaxY: 900, inset: 18) == 882)
        // Near the bottom: 18 pt above it.
        #expect(TabHoverCard.cardTop(rowMidY: 30, height: height, windowMinY: 0, windowMaxY: 900, inset: 18) == 109)
        // A window that doesn't start at the screen's origin.
        #expect(TabHoverCard.cardTop(rowMidY: 520, height: height, windowMinY: 500, windowMaxY: 1400, inset: 18) == 609)
    }

    /// Dia's four buttons, as Cra's tab menu and ⌘D have them: Pin (Unpin moves the tab to Today, as ⌘D does, not the
    /// menu's Remove Pin, which archives), Add to Favorites for Dia's bookmark, Open in Split View (Add Split View on the
    /// open tab) and Ask on Page, on the Mac's own model, for Dia's cloud chat.
    @Test func buttonsFollowTheTabMenu() {
        typealias Slot = TabHoverCard.Slot
        let pin = Slot(kind: .pin, enabled: true, symbol: "pin", help: "Pin Tab")
        let favorite = Slot(kind: .favorite, enabled: true, symbol: "star", help: "Add to Favorites")
        let split = Slot(kind: .split, enabled: true, symbol: "rectangle.split.2x1", help: "Open in Split View")
        #expect(TabHoverCard.buttons(for: TabHoverCard.Tab(canSplit: true)) == [pin, favorite, split], "a Today tab")
        var alone = split
        alone.enabled = false
        #expect(TabHoverCard.buttons(for: TabHoverCard.Tab(canSplit: false)) == [pin, favorite, alone],
                "no open tab in its space to split with: dimmed, where the menu leaves the row out")
        #expect(TabHoverCard.buttons(for: TabHoverCard.Tab(pinned: true, canSplit: true)).first
                == Slot(kind: .pin, enabled: true, symbol: "pin.slash", help: "Unpin Tab"), "a pinned tab")
        #expect(TabHoverCard.buttons(for: TabHoverCard.Tab(open: true)).last
                == Slot(kind: .split, enabled: true, symbol: "rectangle.split.2x1", help: "Add Split View"), "the open tab")
        #expect(TabHoverCard.buttons(for: TabHoverCard.Tab(canSplit: true, blank: true)) == [split],
                "a Blank Window has no pinned section and no favorites")

        let ask = Slot(kind: .ask, enabled: true, symbol: "bubble.left", help: "Ask on Page")
        #expect(TabHoverCard.buttons(for: TabHoverCard.Tab(canSplit: true, askOnPage: true, appleIntelligence: true))
                == [pin, favorite, split, ask], "Ask on Page on, and the model there: Dia's fourth slot")
        #expect(TabHoverCard.buttons(for: TabHoverCard.Tab(canSplit: true, askOnPage: true, appleIntelligence: false))
                == [pin, favorite, split], "no model: hidden, as Max's features are")
        #expect(TabHoverCard.buttons(for: TabHoverCard.Tab(canSplit: true, askOnPage: false, appleIntelligence: true))
                == [pin, favorite, split], "Ask on Page off")
    }

    /// Pin says what it would do to the tab where it is: a Today tab gets Pin Tab, a pinned one Unpin Tab. Both get
    /// Add to Favorites. A favorite is a tile in the grid, never a row, so no card opens on one.
    @Test func pinAndFavoritesFollowWhereTheTabIs() {
        func pair(pinned: Bool) -> [String] {
            TabHoverCard.buttons(for: TabHoverCard.Tab(pinned: pinned, canSplit: true))
                .filter { $0.kind == .pin || $0.kind == .favorite }
                .map { "\($0.kind.rawValue) \($0.symbol) \($0.help)" }
        }
        #expect(pair(pinned: false) == ["pin pin Pin Tab", "favorite star Add to Favorites"], "neither pinned nor a favorite")
        #expect(pair(pinned: true) == ["pin pin.slash Unpin Tab", "favorite star Add to Favorites"],
                "a pinned tab can still become a favorite")
    }

    /// Dia 1.60's card puts the page's site under the name ("en.wikipedia.org" under "Arc (web browser)"), 13 pt in the
    /// glyphs' grey, its baseline 17 pt under the name's. Cra's card left that line empty. Dia 1.60 shows it under a name of
    /// two lines too, in a card one line taller, and a page with no host gets no line.
    @Test func siteLineIsTheHostUnderTheName() {
        #expect(TabHoverCard.site(url: "https://en.wikipedia.org/wiki/Arc_(web_browser)") == "en.wikipedia.org")
        #expect(TabHoverCard.site(url: "http://127.0.0.1:52011/page.html?n=one") == "127.0.0.1", "the host, without its port")
        #expect(TabHoverCard.site(url: "https://www.github.com/VictorKildahl/cra") == "github.com",
                "as the URL pill shows it, without www.")
        for url in ["", "about:blank", "file:///Users/someone/page.html", "chrome://settings"] {
            #expect(TabHoverCard.site(url: url) == nil, "no host, no line: \(url)")
        }
        #expect(TabHoverCardMetrics.siteSize == 13)
        #expect(TabHoverCardMetrics.siteBaselineGap == 17, "under the name's baseline")
        // 16 pt is AppKit's line height for 13 pt SF, the name's and the site's.
        #expect(TabHoverCard.siteTop(titleLines: 1, lineHeight: 16) == 32, "17 pt under a name of one line")
        #expect(TabHoverCard.cardHeight(titleLines: 1, showsSite: true, lineHeight: 16) == 91, "a name of one line keeps Dia's card")
        #expect(TabHoverCard.siteTop(titleLines: 2, lineHeight: 16) == 48, "17 pt under the name's second line")
        #expect(TabHoverCard.cardHeight(titleLines: 2, showsSite: true, lineHeight: 16) == 107,
                "a name of two lines and the site: one line taller, so the site keeps its gap above the buttons")
        #expect(TabHoverCard.cardHeight(titleLines: 2, showsSite: false, lineHeight: 16) == 91, "no host, no extra line")
        #expect(TabHoverCardTones(dark: true).site == TabHoverCardTones.Ink(RGB(0x9D / 255, 0x9D / 255, 0x9D / 255)), "Dia's Dark card")
    }

    /// Dia's card fits its name and its site: 168 pt for a short name, wider for a longer one, and 198 pt at most, where a
    /// longer name takes two lines and a longer site is cut (Dia 1.61, 11 Dec 2026). Dia 1.61's page icon left of the
    /// name takes 24 pt of it: the name and the site get 14 pt on each side and the icon's 24 pt, 52 pt in all. Names are
    /// measured in Dia's 13 pt medium.
    @Test func widthFitsTheNameAsDiaDoes() {
        #expect(TabHoverCardMetrics.minWidth == 168)
        #expect(TabHoverCardMetrics.maxWidth == 198)
        #expect(TabHoverCard.width(name: 10.1) == 168, "one character")
        #expect(TabHoverCard.width(name: 68.4, site: 50.8) == 168, "\"Short page\" on 127.0.0.1")
        #expect(TabHoverCard.width(name: 116) == 168, "52 pt round a 116 pt name is 168 pt")
        #expect(TabHoverCard.width(name: 116.2) == 169, "whole points, so the name still fits on its line")
        #expect(TabHoverCard.width(name: 140, site: 50.8) == 192, "Dia 1.61: a 140 pt name gets 192 pt")
        #expect(TabHoverCard.width(name: 146) == 198, "the longest name of one line")
        #expect(TabHoverCard.width(name: 147.6) == 198, "Dia 1.61: a 148 pt name takes two lines")
        #expect(TabHoverCard.width(name: 305.4) == 198, "a name of two lines")
        #expect(TabHoverCard.width(name: 22.6, site: 116) == 168, "a site that fits in 168 pt")
        #expect(TabHoverCard.width(name: 22.6, site: 127.8) == 180,
                "a site wider than its name sets the width: Dia 1.61 gives this site 179 pt, Cra rounds up")
        #expect(TabHoverCard.width(name: 35.4, site: 292.2) == 198, "a site too long is cut")
        #expect(TabHoverCard.slotCenters(count: 4, width: TabHoverCard.width(name: 68.4)) == [21, 63, 105, 147],
                "Dia's four buttons on its 168 pt card: 22, 63, 105 and 147 pt")
    }

    /// Dia 1.61 puts the page's icon left of the name: 16 pt, 14 pt in from the left, the name 8 pt after it, the icon's
    /// middle halfway between the name's top and the site's bottom (11 Dec 2026, 2x: Wikipedia's icon 23.5 to 39.5 pt down
    /// beside a name of one line, and the globe 8 pt lower beside a name of two lines).
    @Test func iconSitsLeftOfTheNameAsInDia() {
        #expect(TabHoverCardMetrics.iconSize == 16)
        #expect(TabHoverCardMetrics.titleInset + TabHoverCardMetrics.iconColumn == 38, "the name starts 38 pt in")
        // 16 pt is AppKit's line height for 13 pt SF, the name's and the site's.
        #expect(TabHoverCard.iconMidY(titleLines: 1, showsSite: true, lineHeight: 16) == 31.5, "a name of one line and its site")
        #expect(TabHoverCard.iconMidY(titleLines: 2, showsSite: true, lineHeight: 16) == 39.5, "half a line lower beside two")
        #expect(TabHoverCard.iconMidY(titleLines: 1, showsSite: false, lineHeight: 16) == 23, "no site: the name's line alone")
        #expect(TabHoverCard.iconMidY(titleLines: 2, showsSite: false, lineHeight: 16) == 31, "no site: the name's two lines")
    }

    @Test func slotsSplitTheCardEvenly() {
        #expect(TabHoverCard.slotCenters(count: 4, width: 198) == [24.75, 74.25, 123.75, 173.25])
        #expect(TabHoverCard.slotCenters(count: 3, width: 198) == [33, 99, 165])
        #expect(TabHoverCard.slotCenters(count: 1, width: 198) == [99])
        #expect(TabHoverCard.slotCenters(count: 0, width: 198).isEmpty)
        #expect(TabHoverCardMetrics.buttonSize == 28)
        #expect(TabHoverCardMetrics.buttonCenterY == 18.5, "above the card's bottom")
    }
}
