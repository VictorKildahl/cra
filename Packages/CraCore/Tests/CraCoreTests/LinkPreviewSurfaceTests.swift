import CraCore
import Testing

/// The link preview says what a click with the held keys does where the link is: a tab, a tab whose links peek, a
/// Peek or a Little Window (#1771). A Peek and a Little Window showed no preview, and the words were a tab's everywhere.
struct LinkPreviewSurfaceTests {
    static let shift = KeyChord.Modifiers.shift.rawValue
    static let option = KeyChord.Modifiers.option.rawValue
    static let command = KeyChord.Modifiers.command.rawValue
    static let control = KeyChord.Modifiers.control.rawValue
    static let link = "https://example.com/hovered"
    static let address = "example.com/hovered"

    /// Every key set, ⌃ for all the ⌃ ones: a ⌃-click is a right-click on a Mac.
    static let keys: [(name: String, bits: UInt)] = [
        ("none", 0), ("⇧", shift), ("⌥", option), ("⌘", command), ("⌥⇧", option | shift), ("⇧⌘", shift | command),
        ("⌥⌘", option | command), ("⌥⇧⌘", option | shift | command), ("⌃", control),
    ]

    static func shown(_ surface: LinkPreview.Surface, _ bits: UInt, littleWindowSwitch: Bool = false, groupSwitch: Bool = false) -> String {
        LinkPreview.text(link, modifiers: bits, surface: surface, peekOnShiftClick: true, optionShiftOpensTab: groupSwitch,
                         optionCommandOpensLittleWindow: littleWindowSwitch).string
    }

    static func expectTable(_ surface: LinkPreview.Surface, _ table: [String: String], littleWindowSwitch: Bool = false,
                            groupSwitch: Bool = false) {
        for (name, bits) in keys {
            let words = table[name].map { "Open \(link) \($0)" } ?? address
            #expect(shown(surface, bits, littleWindowSwitch: littleWindowSwitch, groupSwitch: groupSwitch) == words,
                    "\(surface) \(name)")
        }
    }

    /// A tab: what the browser window's preview said before, now one line of the table each. ⌥⇧⌘ is Split View, as ⌥ is
    /// (LinkSplitClick, as in Arc 1.178); it said "in a new tab and focus it".
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aTabSaysWhatEachKeySetDoesThere() {
        Self.expectTable(.tab, ["⇧": "in Peek", "⌥": "in Split View", "⌘": "in a new tab", "⌥⇧": "in Peek",
                           "⇧⌘": "in a new tab and focus it", "⌥⌘": "in Split View", "⌥⇧⌘": "in Split View"])
        Self.expectTable(.tab, ["⇧": "in Peek", "⌥": "in Split View", "⌘": "in a new tab", "⌥⇧": "in a new tab",
                           "⇧⌘": "in a new tab and focus it", "⌥⌘": "in a Little Window", "⌥⇧⌘": "in Split View"],
                    littleWindowSwitch: true, groupSwitch: true)
    }

    /// A tab whose links peek (a pinned tab or a favorite, or every tab with "Peek in every tab"): a new tab asked for in
    /// front is a Peek there (PeekTrigger.popUpPeeks), so ⇧⌘ says "in Peek", where it said "in a new tab and focus it".
    /// ⌥⇧⌘ is Split View, as on any tab.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aTabWhoseLinksPeekSaysPeekForATabInFront() {
        Self.expectTable(.peekingTab, ["⇧": "in Peek", "⌥": "in Split View", "⌘": "in a new tab", "⌥⇧": "in Peek",
                                  "⇧⌘": "in Peek", "⌥⌘": "in Split View", "⌥⇧⌘": "in Split View"])
        Self.expectTable(.peekingTab, ["⇧": "in Peek", "⌥": "in Split View", "⌘": "in a new tab", "⌥⇧": "in a new tab",
                                  "⇧⌘": "in Peek", "⌥⌘": "in a Little Window", "⌥⇧⌘": "in Split View"],
                    littleWindowSwitch: true, groupSwitch: true)
    }

    /// A Peek: ⇧ loads in the Peek, ⌥ is Chromium's download (a Peek has no split), ⌘ a tab behind in its window, ⇧⌘
    /// leaves the Peek for a tab in front. The browser window's switches don't reach it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aPeekSaysOnlyTheTabsItOpens() {
        let table = ["⌘": "in a new tab", "⇧⌘": "in a new tab and focus it", "⌥⇧⌘": "in a new tab and focus it"]
        Self.expectTable(.peek, table)
        Self.expectTable(.peek, table, littleWindowSwitch: true, groupSwitch: true)
    }

    /// A Little Window: what asks for a new window or a tab in front loads in it (LittleWindowLinks), ⌥ is Chromium's
    /// download, and ⌘ opens another Little Window behind it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aLittleWindowSaysOnlyTheLittleWindowItOpens() {
        Self.expectTable(.littleWindow, ["⌘": "in a Little Window"])
        Self.expectTable(.littleWindow, ["⌘": "in a Little Window"], littleWindowSwitch: true, groupSwitch: true)
    }

    /// A link in a frame of a page on Safari's engine: WebKitBrowser loads a click there in the frame unless it asks for a
    /// Little Window, a split or a tab, so ⇧ and ⌥⇧ name nothing, the group switch on or not. They said "in Peek" or "in
    /// a new tab", a tab's words, which the click didn't do. ⌥⇧⌘ is Split View, as ⌥ is.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aLinkInAFrameOnWebKitSaysOnlyWhatLeavesTheFrame() {
        Self.expectTable(.webKitFrame, ["⌥": "in Split View", "⌘": "in a new tab", "⇧⌘": "in a new tab and focus it",
                                   "⌥⌘": "in Split View", "⌥⇧⌘": "in Split View"])
        Self.expectTable(.webKitFrame, ["⌥": "in Split View", "⌘": "in a new tab", "⇧⌘": "in a new tab and focus it",
                                   "⌥⌘": "in a Little Window", "⌥⇧⌘": "in Split View"],
                    littleWindowSwitch: true, groupSwitch: true)
    }

    /// A mail or script link opens in none of them, on any surface.
    @Test func noSurfaceNamesAClickOnALinkThatIsNotAWebAddress() {
        for surface in [LinkPreview.Surface.tab, .peekingTab, .webKitFrame, .peek, .littleWindow] {
            #expect(LinkPreview.click("mailto:someone@example.com", modifiers: Self.command, surface: surface, peekOnShiftClick: true) == nil)
            #expect(LinkPreview.text("javascript:void(0)", modifiers: Self.shift | Self.command, surface: surface,
                                     peekOnShiftClick: true).string == "javascript:void(0)")
        }
    }

    /// A tab is `.peekingTab` where Settings ▸ Links peeks its links to other sites and Chromium makes its new tabs.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aTabPeeksItsNewTabsWhereItsLinksPeek() {
        var s = AppSettings()
        #expect(LinkPreview.surface(pinned: true, webKit: false, settings: s) == .peekingTab)
        #expect(LinkPreview.surface(pinned: false, webKit: false, settings: s) == .tab)
        // A WebKit page opens a tab in front itself (WebKitBrowser's ⌘ branch).
        #expect(LinkPreview.surface(pinned: true, webKit: true, settings: s) == .tab)
        s.peekInEveryTab = true
        #expect(LinkPreview.surface(pinned: false, webKit: false, settings: s) == .peekingTab)
        s.peekLinksToOtherSites = false
        #expect(LinkPreview.surface(pinned: true, webKit: false, settings: s) == .tab)
    }

    /// A link in a frame below the top one is `.webKitFrame` on Safari's engine, pinned or not; Chromium's frames are their
    /// tab's (FrameLinkHover.inFrame is WebKit's).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aFrameOfAWebKitPageIsItsOwnSurface() {
        let s = AppSettings()
        #expect(LinkPreview.surface(pinned: false, webKit: true, inFrame: true, settings: s) == .webKitFrame)
        #expect(LinkPreview.surface(pinned: true, webKit: true, inFrame: true, settings: s) == .webKitFrame)
        #expect(LinkPreview.surface(pinned: true, webKit: true, inFrame: false, settings: s) == .tab)
        #expect(LinkPreview.surface(pinned: true, webKit: false, inFrame: true, settings: s) == .peekingTab)
    }
}
