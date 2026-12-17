import CraCore
import Testing

/// What a link clicked with held keys does in a Peek or a Little Window, as in Arc 1.178 (measured 16 Dec 2026, #1771).
struct WindowLinkClickTests {
    static let shift = KeyChord.Modifiers.shift.rawValue
    static let option = KeyChord.Modifiers.option.rawValue
    static let command = KeyChord.Modifiers.command.rawValue
    static let control = KeyChord.Modifiers.control.rawValue
    static let link = "https://example.com/next"

    static func newTabOrWindow(_ bits: UInt, shiftClick: Bool = false, newTab: Bool = false, age: Double = 0.2,
                               url: String = link, in place: WindowLinkClick.Place = .peek) -> WindowLinkClick.Outcome? {
        WindowLinkClick.newTabOrWindow(url, shiftClick: shiftClick, newTab: newTab, clickModifiers: bits, clickAge: age, in: place,
                                       littleWindowSwitch: true)
    }

    static func outcome(_ bits: UInt, age: Double = 0.2, url: String = link, in place: WindowLinkClick.Place = .peek,
                        littleWindowSwitch: Bool = true) -> WindowLinkClick.Outcome? {
        WindowLinkClick.outcome(of: url, clickModifiers: bits, clickAge: age, in: place, littleWindowSwitch: littleWindowSwitch)
    }

    /// A Shift-clicked link in a Peek opens in a new window in front, also to another site, and so does ⌥⇧ (Chromium's
    /// new window too). Cra loaded it in the Peek.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aShiftClickInAPeekOpensANewWindow() {
        #expect(Self.newTabOrWindow(Self.shift, shiftClick: true) == .newWindow)
        #expect(Self.newTabOrWindow(Self.option | Self.shift, shiftClick: true) == .newWindow)
        #expect(Self.newTabOrWindow(Self.shift, shiftClick: true, url: "http://127.0.0.1:8080/page.html") == .newWindow)
        // Chromium's new window with the click's keys unseen (no click in this page, or long ago): still a new window.
        #expect(Self.newTabOrWindow(0, shiftClick: true, age: -1) == .newWindow)
        #expect(Self.newTabOrWindow(Self.shift, shiftClick: true, age: 5) == .newWindow)
        // A page a window can't take as it is stays where it went.
        #expect(Self.newTabOrWindow(Self.shift, shiftClick: true, url: "about:blank") == nil)
        #expect(Self.newTabOrWindow(Self.shift, shiftClick: true, url: "cra://settings") == nil)
    }

    /// An Option-clicked link in a Peek closes it into Split View with the tab under it, the link focused, and so does
    /// ⌥⇧⌘. Chromium downloaded an Option-clicked link there (a Peek had no split) and opened a ⌥⇧⌘-clicked one in a tab.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func anOptionClickInAPeekSplitsWithItsTab() {
        #expect(Self.outcome(Self.option) == .splitWithTab)
        #expect(Self.outcome(Self.option | Self.shift | Self.command) == .splitWithTab)
        // Chromium asks for ⌥⇧⌘ as a tab in front or a window: the click's keys still split.
        #expect(Self.newTabOrWindow(Self.option | Self.shift | Self.command, newTab: true) == .splitWithTab)
        #expect(Self.newTabOrWindow(Self.option | Self.shift | Self.command, shiftClick: true) == .splitWithTab)
        // A pane opens a site, not a file; an old click doesn't count.
        #expect(Self.outcome(Self.option, url: "file:///tmp/a.html") == nil)
        #expect(Self.outcome(Self.option, age: 3) == nil)
        #expect(Self.outcome(Self.option, age: -1) == nil)
    }

    /// A ⌥⌘-clicked link in a Peek opens a Little Window in front with Settings ▸ Links ▸ "⌥⌘-click opens a Little Window"
    /// on, as in Arc 1.178; with it off (or in an incognito window) Split View with the tab under the Peek, as from a tab.
    /// No hook of the Peek took it on Chromium, and WebKit opened a tab behind.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func anOptionCommandClickInAPeekOpensALittleWindow() {
        #expect(Self.outcome(Self.option | Self.command) == .littleWindow)
        #expect(Self.outcome(Self.option | Self.command, littleWindowSwitch: false) == .splitWithTab)
        #expect(Self.outcome(Self.option | Self.command, url: "file:///tmp/a.html") == nil)
        #expect(Self.outcome(Self.option | Self.command, age: 3) == nil)
    }

    /// A Little Window's keys, as in Arc 1.178: ⌘ and a middle click (a tab behind) load the link in it, where Cra opened
    /// a second Little Window behind; ⇧ and ⌥⇧ open a new browser window, where it loaded in the window; ⌥ loads in it,
    /// where Chromium downloaded; ⌥⌘ opens a second Little Window in front under its switch, and loads in it without.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aLittleWindowsKeysDoWhatArcsDo() {
        #expect(WindowLinkClick.tabBehind(Self.link, in: .littleWindow) == .loadsHere)
        #expect(Self.newTabOrWindow(Self.shift, shiftClick: true, in: .littleWindow) == .newWindow)
        #expect(Self.newTabOrWindow(Self.option | Self.shift, shiftClick: true, in: .littleWindow) == .newWindow)
        #expect(Self.newTabOrWindow(0, shiftClick: true, age: -1, in: .littleWindow) == .newWindow)
        #expect(Self.outcome(Self.shift, in: .littleWindow) == .newWindow, "WebKit asks with the click's keys")
        #expect(Self.outcome(Self.option, in: .littleWindow) == .loadsHere)
        #expect(Self.outcome(Self.option | Self.command, in: .littleWindow) == .littleWindow)
        #expect(Self.outcome(Self.option | Self.command, in: .littleWindow, littleWindowSwitch: false) == .loadsHere)
        // A Peek's tab behind stays a tab in its window; what a window can't load stays where it went.
        #expect(WindowLinkClick.tabBehind(Self.link, in: .peek) == nil)
        #expect(WindowLinkClick.tabBehind("about:blank", in: .littleWindow) == nil)
        #expect(Self.newTabOrWindow(Self.shift, shiftClick: true, url: "about:blank", in: .littleWindow) == nil)
        // A tab in front, a plain click, ⇧⌘ and ⌥⇧⌘ load in it as before (LittleWindowLinks, the engine), whichever
        // Chromium asks for.
        #expect(Self.newTabOrWindow(0, newTab: true, in: .littleWindow) == nil)
        #expect(Self.newTabOrWindow(Self.option | Self.shift | Self.command, shiftClick: true, in: .littleWindow) == nil)
        #expect(Self.newTabOrWindow(Self.option | Self.shift | Self.command, newTab: true, in: .littleWindow) == nil)
        #expect(Self.outcome(Self.shift | Self.command, in: .littleWindow) == nil)
        #expect(Self.outcome(Self.option | Self.shift | Self.command, in: .littleWindow) == nil)
        #expect(Self.outcome(Self.command, in: .littleWindow) == nil)
    }

    /// A Little Window's WebKit page asks for a tab in front for ⇧⌘ and ⌥⇧⌘: the link loads in the window, as Chromium's
    /// does there and as in Arc 1.178, where a second Little Window opened in front. A Peek's goes to a tab in front, as
    /// before, and what a window can't load stays where it went.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aLittleWindowLoadsATabInFrontOnEitherEngine() {
        #expect(WindowLinkClick.tabInFront(Self.link, in: .littleWindow) == .loadsHere)
        #expect(WindowLinkClick.tabInFront("http://127.0.0.1:8080/page.html", in: .littleWindow) == .loadsHere)
        #expect(WindowLinkClick.tabInFront(Self.link, in: .peek) == nil)
        #expect(WindowLinkClick.tabInFront("about:blank", in: .littleWindow) == nil)
        #expect(WindowLinkClick.tabInFront("mailto:someone@example.com", in: .littleWindow) == nil)
    }

    /// The Peek's other links stay as they were: a target=_blank link or ⇧⌘ leaves the Peek for a tab, a plain click
    /// loads in it, ⌃ is a right-click.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aPeeksOtherLinksStayAsTheyWere() {
        #expect(Self.newTabOrWindow(0, newTab: true) == nil)
        #expect(Self.newTabOrWindow(Self.shift | Self.command, newTab: true) == nil)
        #expect(Self.newTabOrWindow(Self.shift) == nil, "no tab or window asked for: the click loads in the Peek")
        #expect(Self.outcome(Self.command) == nil)
        #expect(Self.outcome(0) == nil)
        #expect(Self.outcome(Self.control | Self.shift) == nil)
    }
}
