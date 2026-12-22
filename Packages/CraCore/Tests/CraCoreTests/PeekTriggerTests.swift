import CraCore
import Testing

/// The links Arc peeked from a pinned tab (docs/arc-reverse-engineering.md, "Peek and the copy
/// toast's Share button"), on the lab page at 127.0.0.1.
struct PeekTriggerTests {
    static let page = "http://127.0.0.1:8765/lab.html"
    static let other = "http://localhost:8765/other.html"
    static let same = "http://127.0.0.1:8765/same.html"

    static func opens(_ url: String, shift: Bool = false, newTab: Bool = false, pinned: Bool = true,
                      _ change: (inout AppSettings) -> Void = { _ in }) -> Bool {
        var s = AppSettings()
        change(&s)
        return PeekTrigger.opens(url, from: page, shiftClick: shift, newTab: newTab, fromPinned: pinned, settings: s)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/12"))
    func pinnedTabPeeksAtOtherHosts() {
        #expect(Self.opens(Self.other))
        #expect(Self.opens(Self.other, newTab: true))
        #expect(!Self.opens(Self.same))
    }

    @Test func aNewTabLinkPeeksEvenOnTheSameHost() {
        #expect(Self.opens(Self.same, newTab: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/12"))
    func todayTabsLoadUnlessEveryTabIsOn() {
        #expect(!Self.opens(Self.other, pinned: false))
        #expect(!Self.opens(Self.same, newTab: true, pinned: false))
        #expect(Self.opens(Self.other, pinned: false) { $0.peekInEveryTab = true })
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/12"))
    func shiftClickPeeksFromAnyTab() {
        #expect(Self.opens(Self.same, shift: true, pinned: false))
        #expect(!Self.opens(Self.same, shift: true) { $0.peekOnShiftClick = false })
    }

    @Test func settingsAndSchemes() {
        #expect(!Self.opens(Self.other) { $0.peekLinksToOtherSites = false })
        #expect(!Self.opens("file:///tmp/a.html", newTab: true))
        #expect(!Self.opens("cra://settings", shift: true))
    }

    /// A ⇧- or ⌥⇧-clicked link in a frame of a page on Safari's engine asks for a Peek, as the same click in the top frame
    /// does and as Arc 1.178's peeks (measured 16 Dec 2026, #1771); WebKit loaded it in the frame. A plain click in a frame
    /// still loads there, and every click in the top frame still asks. The delegate's
    /// `browser(_:opensPeekForURL:shiftClick:newTab:)` then decides, as for the top frame. A frame's ⇧-click on a data:,
    /// blob: or about: link still loads in the frame: asked, a Peek or a Little Window loaded it in the whole window.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1771"))
    func aShiftClickInAFrameOnWebKitAsksForAPeekAsInTheTopFrame() {
        #expect(PeekTrigger.webKitAsks(Self.other, mainFrame: false, shiftClick: true), "a ⇧-click in a frame loaded there, with no Peek")
        #expect(!PeekTrigger.webKitAsks(Self.other, mainFrame: false, shiftClick: false))
        #expect(PeekTrigger.webKitAsks(Self.other, mainFrame: true, shiftClick: true))
        #expect(PeekTrigger.webKitAsks(Self.other, mainFrame: true, shiftClick: false))
        for link in ["data:text/html,frame", "blob:https://example.com/6e1a3b2c-0f4d-4c1e-9a7b-2d5e8f0a1b3c", "about:blank"] {
            #expect(!PeekTrigger.webKitAsks(link, mainFrame: false, shiftClick: true), "\(link) in a frame went to the window")
            #expect(PeekTrigger.webKitAsks(link, mainFrame: true, shiftClick: true), "\(link) in the top frame")
        }
    }

    /// A ⇧-click on Safari's engine that no Peek takes (Shift-click Peek off) opens a tab in front from the top frame, as
    /// Chrome's new window, and loads in the frame from a frame below it, as before #1771; any other click loads where it
    /// is (peek-shift-click-frame-webkit-off).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1771"))
    func aShiftClickNoPeekTakesOpensATabInFrontOnlyFromTheTopFrame() {
        for (mainFrame, shiftClick, tab) in [(true, true, true), (false, true, false), (true, false, false), (false, false, false)] {
            #expect(PeekTrigger.webKitOpensTabInFront(mainFrame: mainFrame, shiftClick: shiftClick) == tab,
                    "main frame \(mainFrame), ⇧ \(shiftClick)")
        }
    }

    /// A pinned tab's or favorite's pop-up, a sign-in window window.open made with features (Colab's Mount Drive asks
    /// Google so, GitHub #1371), peeks as the tab's new-tab links do. Not one behind the page (a middle click) or one
    /// the blocked pop-ups button opens (Open All goes to tabs, #357), and not an about:blank a script fills in later.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1371"))
    func aPinnedTabsPopUpPeeks() {
        func peeks(_ url: String = Self.other, background: Bool = false, reopened: Bool = false, pinned: Bool = true,
                   _ change: (inout AppSettings) -> Void = { _ in }) -> Bool {
            var s = AppSettings()
            change(&s)
            return PeekTrigger.popUpPeeks(url, from: Self.page, inBackground: background, reopenedFromBlocked: reopened,
                                          fromPinned: pinned, settings: s)
        }
        #expect(peeks())
        #expect(peeks(Self.same))
        #expect(!peeks(pinned: false))
        #expect(peeks(pinned: false) { $0.peekInEveryTab = true })
        #expect(!peeks(background: true))
        #expect(!peeks(reopened: true))
        #expect(!peeks { $0.peekLinksToOtherSites = false })
        #expect(!peeks("about:blank"))
        #expect(!peeks(""))
    }

    /// Inside the Peek (GitHub #202).
    @Test(.bug("https://github.com/crabrowser/cra/issues/202")) func aNewTabLinkInsideThePeekLeavesIt() {
        #expect(PeekTrigger.leavesPeek(Self.other, shiftClick: false, newTab: true))
        #expect(PeekTrigger.leavesPeek(Self.same, shiftClick: false, newTab: true))
        #expect(PeekTrigger.leavesPeek("HTTPS://example.org/", shiftClick: false, newTab: true))
        #expect(PeekTrigger.leavesPeek("file:///tmp/a.html", shiftClick: false, newTab: true))
        // A plain link loads in the Peek, and so does a Shift-click.
        #expect(!PeekTrigger.leavesPeek(Self.other, shiftClick: false, newTab: false))
        #expect(!PeekTrigger.leavesPeek(Self.other, shiftClick: true, newTab: false))
        // Pages a tab can't take without the opener, or that a page must not open.
        #expect(!PeekTrigger.leavesPeek("about:blank", shiftClick: false, newTab: true))
        #expect(!PeekTrigger.leavesPeek("", shiftClick: false, newTab: true))
        #expect(!PeekTrigger.leavesPeek("cra://settings", shiftClick: false, newTab: true))
        #expect(!PeekTrigger.leavesPeek("javascript:alert(1)", shiftClick: false, newTab: true))
    }

    /// A pinned Reddit tab's comment picture (target=_blank to preview.redd.it) peeked the comment again: the Peek
    /// loaded the picture's address afresh, with no referrer, and Reddit sends such a request to the comment.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1545"))
    func aNewTabLinksPeekHostsTheEnginesPage() {
        #expect(PeekPage.engineMakes(newTab: true, shiftClick: false, webKit: false))
        // The Peek it fills is the one the link always took: popUpPeeks decides as opens does for a new-tab link.
        var settings = AppSettings()
        settings.peekLinksToOtherSites = true
        settings.peekInEveryTab = false
        #expect(PeekTrigger.popUpPeeks(Self.page, from: Self.page, inBackground: false, reopenedFromBlocked: false,
                                       fromPinned: true, settings: settings)
                == PeekTrigger.opens(Self.page, from: Self.page, shiftClick: false, newTab: true, fromPinned: true, settings: settings))
        // A plain link to another host, a Shift-click and WebKit's link: the Peek loads the address.
        #expect(!PeekPage.engineMakes(newTab: false, shiftClick: false, webKit: false))
        #expect(!PeekPage.engineMakes(newTab: false, shiftClick: true, webKit: false))
        #expect(!PeekPage.engineMakes(newTab: true, shiftClick: false, webKit: true))
    }

    /// A pinned tab's sign-in link opened in a Peek without what the site had kept for the tab, so the sign-in came back
    /// to the site signed out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2322"))
    func aPeekInTheTabsPlaceStartsWithItsSession() {
        #expect(PeekPage.startsWithTheTabsSession(newTab: false, shiftClick: false, webKit: false), "the link would have loaded in the tab")
        #expect(!PeekPage.startsWithTheTabsSession(newTab: true, shiftClick: false, webKit: false), "target=_blank: a page of its own")
        #expect(!PeekPage.startsWithTheTabsSession(newTab: false, shiftClick: true, webKit: false), "Shift-click: a page of its own")
        #expect(!PeekPage.startsWithTheTabsSession(newTab: false, shiftClick: false, webKit: true), "WebKit's pages can't share theirs")
    }

    /// A ⇧⌘-clicked link on a pinned tab or a favorite opens in a Today tab in front, as in Arc 1.178, to the same host or
    /// another; a Chromium page's link with target=_blank peeked, as its pop-up does (popUpPeeks, #1771).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1771"))
    func aShiftCommandClickAsksForATabNotAPeek() {
        let shift = KeyChord.Modifiers.shift.rawValue, command = KeyChord.Modifiers.command.rawValue
        let option = KeyChord.Modifiers.option.rawValue, capsLock: UInt = 1 << 16
        #expect(PeekPage.clickAsksForTab(clickModifiers: shift | command, clickAge: 0.1))
        #expect(PeekPage.clickAsksForTab(clickModifiers: shift | command | capsLock, clickAge: 0.1))
        // Other keys: a ⌘-click's tab behind, a ⇧-click's Peek, ⌥⇧⌘'s Split View, no click: the pop-up still peeks.
        #expect(!PeekPage.clickAsksForTab(clickModifiers: command, clickAge: 0.1))
        #expect(!PeekPage.clickAsksForTab(clickModifiers: shift, clickAge: 0.1))
        #expect(!PeekPage.clickAsksForTab(clickModifiers: option | shift | command, clickAge: 0.1))
        #expect(!PeekPage.clickAsksForTab(clickModifiers: 0, clickAge: 0.1))
        // A pop-up long after the click, or with no click in the page (-1), isn't the click's.
        #expect(!PeekPage.clickAsksForTab(clickModifiers: shift | command, clickAge: 5))
        #expect(!PeekPage.clickAsksForTab(clickModifiers: shift | command, clickAge: -1))
    }
}
