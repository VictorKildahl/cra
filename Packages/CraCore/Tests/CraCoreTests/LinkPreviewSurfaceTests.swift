import CraCore
import Testing

/// The link preview says what a click with the held keys does where the link is: a tab, a frame of a WebKit page, a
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

    /// A Peek: ⇧ and ⌥⇧ open a new window, ⌥ and ⌥⇧⌘ Split View with the tab under the Peek, ⌥⌘ a Little Window under
    /// its switch, else Split View, as in Arc 1.178 (WindowLinkClick), ⌘ a tab behind in its window, ⇧⌘ leaves the Peek
    /// for a tab in front. The group switch doesn't reach it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aPeekSaysOnlyTheTabsItOpens() {
        var table = ["⇧": "in a new window", "⌥": "in Split View", "⌥⇧": "in a new window", "⌘": "in a new tab",
                     "⇧⌘": "in a new tab and focus it", "⌥⌘": "in Split View", "⌥⇧⌘": "in Split View"]
        Self.expectTable(.peek, table)
        table["⌥⌘"] = "in a Little Window"
        Self.expectTable(.peek, table, littleWindowSwitch: true, groupSwitch: true)
    }

    /// A Little Window, as in Arc 1.178 (WindowLinkClick): ⇧ and ⌥⇧ open a new window, ⌥⌘ a second Little Window under
    /// its switch, and ⌘, ⌥ and a tab in front load in it, so they name nothing. ⌘ said "in a Little Window", one behind.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aLittleWindowSaysOnlyTheLittleWindowItOpens() {
        Self.expectTable(.littleWindow, ["⇧": "in a new window", "⌥⇧": "in a new window"])
        Self.expectTable(.littleWindow, ["⇧": "in a new window", "⌥⇧": "in a new window", "⌥⌘": "in a Little Window"],
                         littleWindowSwitch: true, groupSwitch: true)
    }

    /// A link in a frame of a page on Safari's engine: WebKitBrowser loads a click there in the frame unless it asks for a
    /// Little Window, a split, a tab or a Peek. ⇧ and ⌥⇧ ask for a Peek, or ⌥⇧ for the group's tab, as in the top frame
    /// and as Arc 1.178's peek (PeekTrigger.webKitAsks); they named nothing while WebKit loaded them in the frame. ⌥⇧⌘ is
    /// Split View, as ⌥ is.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aLinkInAFrameOnWebKitSaysOnlyWhatLeavesTheFrame() {
        Self.expectTable(.webKitFrame, ["⇧": "in Peek", "⌥": "in Split View", "⌘": "in a new tab", "⌥⇧": "in Peek",
                                   "⇧⌘": "in a new tab and focus it", "⌥⌘": "in Split View", "⌥⇧⌘": "in Split View"])
        Self.expectTable(.webKitFrame, ["⇧": "in Peek", "⌥": "in Split View", "⌘": "in a new tab", "⌥⇧": "in a new tab",
                                   "⇧⌘": "in a new tab and focus it", "⌥⌘": "in a Little Window", "⌥⇧⌘": "in Split View"],
                    littleWindowSwitch: true, groupSwitch: true)
    }

    /// A frame's ⇧ and ⌥⇧ name what the top frame of the same page names for them, the switches on or off, and with
    /// Shift-click Peek off nothing, where the frame loads the click (#1771).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aFrameOnWebKitSaysWhatItsTopFrameSaysForShiftAndOptionShift() {
        let top = LinkPreview.surface(webKit: true, inFrame: false), frame = LinkPreview.surface(webKit: true, inFrame: true)
        for bits in [Self.shift, Self.option | Self.shift] {
            for (peek, group) in [(true, false), (true, true), (false, false), (false, true)] {
                func click(_ surface: LinkPreview.Surface) -> LinkPreview.Click? {
                    LinkPreview.click(Self.link, modifiers: bits, surface: surface, peekOnShiftClick: peek, optionShiftOpensTab: group)
                }
                #expect(click(frame) == click(top), "keys \(bits) peek \(peek) group \(group)")
            }
        }
        #expect(LinkPreview.click(Self.link, modifiers: Self.shift, surface: frame, peekOnShiftClick: false) == nil)
    }

    /// A mail or script link opens in none of them, on any surface.
    @Test func noSurfaceNamesAClickOnALinkThatIsNotAWebAddress() {
        for surface in [LinkPreview.Surface.tab, .webKitFrame, .peek, .littleWindow] {
            #expect(LinkPreview.click("mailto:someone@example.com", modifiers: Self.command, surface: surface, peekOnShiftClick: true) == nil)
            #expect(LinkPreview.text("javascript:void(0)", modifiers: Self.shift | Self.command, surface: surface,
                                     peekOnShiftClick: true).string == "javascript:void(0)")
        }
    }

    /// A Chromium page's surface is a tab's whatever its tab is: `surface` takes no pin, so a pinned tab or a favorite says
    /// a tab's words, and ⇧⌘ there says a tab in front, as in Arc 1.178 (PeekPage.clickAsksForTab). The preview had a
    /// surface of its own for a tab whose links peek, which said "in Peek". Scenario link-preview-pinned-tab reads a pinned
    /// tab's preview.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aChromiumPageIsATabSurfaceAndSaysATabInFrontForShiftCommand() {
        #expect(LinkPreview.surface(webKit: false) == .tab)
        #expect(Self.shown(LinkPreview.surface(webKit: false), Self.shift | Self.command)
                == "Open \(Self.link) in a new tab and focus it")
    }

    /// A link in a frame below the top one is `.webKitFrame` on Safari's engine, pinned or not; Chromium's frames are their
    /// tab's (FrameLinkHover.inFrame is WebKit's).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aFrameOfAWebKitPageIsItsOwnSurface() {
        #expect(LinkPreview.surface(webKit: true, inFrame: true) == .webKitFrame)
        #expect(LinkPreview.surface(webKit: true, inFrame: false) == .tab)
        #expect(LinkPreview.surface(webKit: false, inFrame: true) == .tab)
    }
}
