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
        WindowLinkClick.newTabOrWindow(url, shiftClick: shiftClick, newTab: newTab, clickModifiers: bits, clickAge: age, in: place)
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
        #expect(WindowLinkClick.outcome(of: Self.link, clickModifiers: Self.option, clickAge: 0.2, in: .peek) == .splitWithTab)
        #expect(WindowLinkClick.outcome(of: Self.link, clickModifiers: Self.option | Self.shift | Self.command, clickAge: 0.2,
                                        in: .peek) == .splitWithTab)
        // Chromium asks for ⌥⇧⌘ as a tab in front or a window: the click's keys still split.
        #expect(Self.newTabOrWindow(Self.option | Self.shift | Self.command, newTab: true) == .splitWithTab)
        #expect(Self.newTabOrWindow(Self.option | Self.shift | Self.command, shiftClick: true) == .splitWithTab)
        // A pane opens a site, not a file; an old click doesn't count.
        #expect(WindowLinkClick.outcome(of: "file:///tmp/a.html", clickModifiers: Self.option, clickAge: 0.2, in: .peek) == nil)
        #expect(WindowLinkClick.outcome(of: Self.link, clickModifiers: Self.option, clickAge: 3, in: .peek) == nil)
        #expect(WindowLinkClick.outcome(of: Self.link, clickModifiers: Self.option, clickAge: -1, in: .peek) == nil)
    }

    /// The Peek's other links stay as they were: a target=_blank link or ⇧⌘ leaves the Peek for a tab, a plain click
    /// loads in it, ⌃ is a right-click.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aPeeksOtherLinksStayAsTheyWere() {
        #expect(Self.newTabOrWindow(0, newTab: true) == nil)
        #expect(Self.newTabOrWindow(Self.shift | Self.command, newTab: true) == nil)
        #expect(Self.newTabOrWindow(Self.shift) == nil, "no tab or window asked for: the click loads in the Peek")
        #expect(WindowLinkClick.outcome(of: Self.link, clickModifiers: Self.command, clickAge: 0.2, in: .peek) == nil)
        #expect(WindowLinkClick.outcome(of: Self.link, clickModifiers: 0, clickAge: 0.2, in: .peek) == nil)
        #expect(WindowLinkClick.outcome(of: Self.link, clickModifiers: Self.control | Self.shift, clickAge: 0.2, in: .peek) == nil)
    }
}
