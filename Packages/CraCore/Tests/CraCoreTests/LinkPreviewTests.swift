import CraCore
import Testing

/// The link preview at the page's bottom left, as Arc 1.17x shows it (GitHub #689).
struct LinkPreviewTests {
    static let option = KeyChord.Modifiers.option.rawValue
    static let command = KeyChord.Modifiers.command.rawValue
    static let shift = KeyChord.Modifiers.shift.rawValue
    static let control = KeyChord.Modifiers.control.rawValue
    /// Caps Lock (NSEvent.ModifierFlags.capsLock).
    static let capsLock: UInt = 1 << 16
    static let link = "https://adblock-tester.com/ad-blockers/"

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/689"))
    func withNoKeyHeldTheAddressShowsWithoutItsSchemeOrTrailingSlash() {
        // Arc's capsule over adblock-tester.com: "adblock-tester.com/ad-blockers".
        #expect(LinkPreview.text(Self.link, modifiers: 0, peekOnShiftClick: true)
                == .init(lead: "", emphasis: "", trail: "adblock-tester.com/ad-blockers"))
        #expect(LinkPreview.shortAddress("http://example.com/") == "example.com")
        #expect(LinkPreview.shortAddress("https://example.com") == "example.com")
        #expect(LinkPreview.shortAddress("https://www.example.com/a/b?q=1#top") == "www.example.com/a/b?q=1#top")
        #expect(LinkPreview.shortAddress("https://example.com/search?q=a/") == "example.com/search?q=a/")
        // Other schemes and text that isn't an address show as the page gave them.
        #expect(LinkPreview.shortAddress("mailto:someone@example.com") == "mailto:someone@example.com")
        #expect(LinkPreview.shortAddress("javascript:void(0)") == "javascript:void(0)")
        #expect(LinkPreview.shortAddress("file:///Users/me/a.html") == "file:///Users/me/a.html")
        #expect(LinkPreview.shortAddress("Loading…") == "Loading…")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/689"))
    func aHeldKeySaysWhatAClickWillDo() {
        // Arc: "Open <the whole address> in Peek / in Split View / in a new tab", the address bright.
        #expect(LinkPreview.text(Self.link, modifiers: Self.shift, peekOnShiftClick: true)
                == .init(lead: "Open ", emphasis: Self.link, trail: " in Peek"))
        #expect(LinkPreview.text(Self.link, modifiers: Self.option, peekOnShiftClick: true)
                == .init(lead: "Open ", emphasis: Self.link, trail: " in Split View"))
        #expect(LinkPreview.text(Self.link, modifiers: Self.command, peekOnShiftClick: true)
                == .init(lead: "Open ", emphasis: Self.link, trail: " in a new tab"))
        // Caps Lock doesn't change it.
        #expect(LinkPreview.click(Self.link, modifiers: Self.option | Self.capsLock, peekOnShiftClick: true) == .splitView)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/689"))
    func theHintFollowsWhatCraDoesWithTheClick() {
        // ⌘⌥ is Chromium's split view click and ⌘⇧ a front tab (LinkSplitClick, Chromium's dispositions).
        #expect(LinkPreview.click(Self.link, modifiers: Self.command | Self.option, peekOnShiftClick: true) == .splitView)
        #expect(LinkPreview.click(Self.link, modifiers: Self.command | Self.shift, peekOnShiftClick: true) == .newTab)
        // ⌥⇧ is a Shift-click to Chromium.
        #expect(LinkPreview.click(Self.link, modifiers: Self.option | Self.shift, peekOnShiftClick: true) == .peek)
        // With Settings ▸ Links' Shift-click Peek off (or in incognito), Shift isn't a Peek: no hint.
        #expect(LinkPreview.click(Self.link, modifiers: Self.shift, peekOnShiftClick: false) == nil)
        #expect(LinkPreview.text(Self.link, modifiers: Self.shift, peekOnShiftClick: false).trail == "adblock-tester.com/ad-blockers")
        // ⌃-click is a right-click on a Mac.
        #expect(LinkPreview.click(Self.link, modifiers: Self.control, peekOnShiftClick: true) == nil)
        #expect(LinkPreview.click(Self.link, modifiers: Self.control | Self.command, peekOnShiftClick: true) == nil)
        // A mail or script link doesn't open in a Peek, a split or a tab.
        #expect(LinkPreview.click("mailto:someone@example.com", modifiers: Self.command, peekOnShiftClick: true) == nil)
        #expect(LinkPreview.click("javascript:void(0)", modifiers: Self.option, peekOnShiftClick: true) == nil)
        #expect(LinkPreview.click("Loading…", modifiers: Self.shift, peekOnShiftClick: true) == nil)
    }

    /// Settings ▸ Links ▸ "⌥⇧-click opens tab in group": where it takes a ⌥⇧-click (the switch on, the page's tab in a
    /// group, GroupLinkClick), ⌥⇧ says a new tab, not a Peek. ⇧ alone and the other keys say what they always say.
    @Test func optionShiftSaysANewTabWhereTheGroupSwitchTakesIt() {
        #expect(LinkPreview.click(Self.link, modifiers: Self.option | Self.shift, peekOnShiftClick: true, optionShiftOpensTab: true) == .newTab)
        #expect(LinkPreview.text(Self.link, modifiers: Self.option | Self.shift, peekOnShiftClick: false, optionShiftOpensTab: true)
                == .init(lead: "Open ", emphasis: Self.link, trail: " in a new tab"))
        #expect(LinkPreview.click(Self.link, modifiers: Self.option | Self.shift | Self.capsLock, peekOnShiftClick: true, optionShiftOpensTab: true) == .newTab)
        #expect(LinkPreview.click(Self.link, modifiers: Self.option | Self.shift, peekOnShiftClick: true, optionShiftOpensTab: false) == .peek)
        #expect(LinkPreview.click(Self.link, modifiers: Self.shift, peekOnShiftClick: true, optionShiftOpensTab: true) == .peek)
        #expect(LinkPreview.click(Self.link, modifiers: Self.option, peekOnShiftClick: true, optionShiftOpensTab: true) == .splitView)
        #expect(LinkPreview.click(Self.link, modifiers: Self.option | Self.shift | Self.control, peekOnShiftClick: true, optionShiftOpensTab: true) == nil)
        #expect(LinkPreview.click("mailto:someone@example.com", modifiers: Self.option | Self.shift, peekOnShiftClick: true, optionShiftOpensTab: true) == nil)
    }
}

/// Arc's link preview with ⇧⌘ and over a site's root, from giladgd's Arc screenshots (#1771): "Open https://fast.com in a
/// new tab and focus it".
struct LinkPreviewArcWordsTests {
    static let command = KeyChord.Modifiers.command.rawValue
    static let shift = KeyChord.Modifiers.shift.rawValue
    static let option = KeyChord.Modifiers.option.rawValue

    /// ⇧⌘-click opens the tab in front, and Arc says so; ⌘ alone stays "in a new tab".
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func commandShiftSaysTheNewTabComesToTheFront() {
        #expect(LinkPreview.text("https://fast.com/", modifiers: Self.command | Self.shift, peekOnShiftClick: true)
                == .init(lead: "Open ", emphasis: "https://fast.com", trail: " in a new tab and focus it"))
        #expect(LinkPreview.text("https://fast.com/", modifiers: Self.command, peekOnShiftClick: true).trail == " in a new tab")
        // ⌥⇧ where "⌥⇧-click opens tab in group" takes it: a tab, as before.
        #expect(LinkPreview.text("https://fast.com/a", modifiers: Self.option | Self.shift, peekOnShiftClick: true,
                                 optionShiftOpensTab: true).trail == " in a new tab")
    }

    /// A link to a site's root reads without the slash Chromium adds ("https://fast.com"); a path keeps its address as
    /// the page gave it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aSitesRootReadsWithoutItsSlash() {
        #expect(LinkPreview.text("https://fast.com/", modifiers: Self.command, peekOnShiftClick: true).emphasis == "https://fast.com")
        #expect(LinkPreview.text("https://fast.com/a/", modifiers: Self.command, peekOnShiftClick: true).emphasis == "https://fast.com/a/")
        #expect(LinkPreview.text("https://fast.com/?q=1", modifiers: Self.command, peekOnShiftClick: true).emphasis == "https://fast.com/?q=1")
    }

    /// ⌘⌥ opens a Little Window where Settings ▸ Links' switch takes the click (on by default, as Arc's), and the preview
    /// says so, as Arc's "Open https://fast.com in Little Arc"; with the switch off it is Split View, as ⌥ alone is.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func commandOptionSaysLittleWindowWhereTheSwitchTakesIt() {
        #expect(LinkPreview.text("https://fast.com/", modifiers: Self.command | Self.option, peekOnShiftClick: true,
                                 optionCommandOpensLittleWindow: true)
                == .init(lead: "Open ", emphasis: "https://fast.com", trail: " in a Little Window"))
        #expect(LinkPreview.text("https://fast.com/", modifiers: Self.command | Self.option, peekOnShiftClick: true).trail == " in Split View")
        #expect(LinkPreview.text("https://fast.com/", modifiers: Self.option, peekOnShiftClick: true,
                                 optionCommandOpensLittleWindow: true).trail == " in Split View")
        #expect(LinkPreview.click("mailto:a@b.c", modifiers: Self.command | Self.option, peekOnShiftClick: true,
                                  optionCommandOpensLittleWindow: true) == nil)
    }

    /// Arc's capsule is the space colour at HSL lightness 0.065, opaque (live Arc 1.177, 16 Dec 2026): a yellow
    /// space came out (33, 26, 0), a colourless one #121212 as on the reporter's capture; Cra drew it black before.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func theCapsuleIsTheSpaceColourDarkenedAsArcs() {
        func bytes(_ c: RGB) -> [Int] { [c.r, c.g, c.b].map { Int(($0 * 255).rounded()) } }
        let yellow = bytes(LinkPreview.fill(themeColor: "#F7D459"))
        #expect(zip(yellow, [33, 26, 0]).allSatisfy { abs($0 - $1) <= 2 })
        #expect(bytes(LinkPreview.fill(themeColor: nil)) == [18, 18, 18])
        #expect(bytes(LinkPreview.fill(themeColor: "#808080")) == [18, 18, 18])
        let blue = LinkPreview.fill(themeColor: "#2F6BFF")
        #expect(blue.b > blue.r && blue.b > blue.g && max(blue.r, blue.g, blue.b) < 0.14)
    }

    /// Arc's preview grows to the whole address once the pointer has stayed on a link (Arc 1.177, 0.94 s, rounded).
    @Test func thePreviewWaitsASecondBeforeShowingTheWholeAddress() {
        #expect(LinkPreview.expandDelay == 1.0)
    }

    /// The pointer stays on one link: the wait that started for it ends with the whole address.
    @Test func aLinkThePointerStaysOnExpands() {
        let link = "https://download.example.com/stable/release/26.08.2/macos/exampleapp.dmg"
        var e = LinkPreviewExpansion()
        let waits = e.linkChanged(to: link)
        #expect(waits && !e.expanded)
        let grows = e.waitEnded(for: link, cut: true)
        #expect(grows && e.expanded)
        // The page reports the same link again: it stays whole, and no new wait starts.
        let waitsAgain = e.linkChanged(to: link)
        #expect(!waitsAgain && e.expanded)
    }

    /// The pointer moves on before the wait ends: the old link's wait doesn't expand the new one, which waits its own.
    @Test func anotherLinkCutsTheAddressShortAndWaitsAgain() {
        var e = LinkPreviewExpansion()
        _ = e.linkChanged(to: "https://example.com/a")
        _ = e.waitEnded(for: "https://example.com/a", cut: true)
        let waits = e.linkChanged(to: "https://example.com/b")
        #expect(waits && !e.expanded)
        let oldWaitGrows = e.waitEnded(for: "https://example.com/a", cut: true)
        #expect(!oldWaitGrows && !e.expanded)
        let grows = e.waitEnded(for: "https://example.com/b", cut: true)
        #expect(grows && e.expanded)
    }

    /// The pointer leaves the links: nothing waits, and a wait that started before doesn't expand.
    @Test func leavingTheLinksEndsTheWait() {
        var e = LinkPreviewExpansion()
        _ = e.linkChanged(to: "https://example.com/a")
        let waits = e.linkChanged(to: "")
        let oldWaitGrows = e.waitEnded(for: "https://example.com/a", cut: true)
        #expect(!waits && !oldWaitGrows && !e.expanded)
    }

    /// Off the links the preview waits to go and fades out (LinkPreviewFade): a whole address stays whole as it does, and
    /// back on that link in time it is still whole, with no new wait.
    @Test func aWholeAddressStaysWholeAsThePreviewGoes() {
        let link = "https://example.com/a"
        var e = LinkPreviewExpansion()
        _ = e.linkChanged(to: link)
        _ = e.waitEnded(for: link, cut: true)
        let waits = e.linkChanged(to: "")
        #expect(!waits && e.expanded)
        let waitsBack = e.linkChanged(to: link)
        #expect(!waitsBack && e.expanded)
    }

    /// Back on a link before its address grew: the wait starts over, and the one before doesn't count.
    @Test func backOnTheLinkTheWaitStartsOver() {
        let link = "https://example.com/a"
        var e = LinkPreviewExpansion()
        _ = e.linkChanged(to: link)
        _ = e.linkChanged(to: "")
        let waits = e.linkChanged(to: link)
        #expect(waits && !e.expanded)
        let grows = e.waitEnded(for: link, cut: true)
        #expect(grows && e.expanded)
    }

    /// Once the preview has gone off screen, even the same link shows cut short first and waits again.
    @Test func theNextPreviewStartsCutShort() {
        let link = "https://example.com/a"
        var e = LinkPreviewExpansion()
        _ = e.linkChanged(to: link)
        _ = e.waitEnded(for: link, cut: true)
        _ = e.linkChanged(to: "")
        e.gone()
        #expect(!e.expanded)
        let waits = e.linkChanged(to: link)
        #expect(waits && !e.expanded)
    }

    /// An address the preview shows whole already doesn't grow: its strip stays as narrow.
    @Test func anAddressThatFitsDoesntGrow() {
        var e = LinkPreviewExpansion()
        _ = e.linkChanged(to: "https://example.com/short")
        let grows = e.waitEnded(for: "https://example.com/short", cut: false)
        #expect(!grows && !e.expanded)
    }
}
