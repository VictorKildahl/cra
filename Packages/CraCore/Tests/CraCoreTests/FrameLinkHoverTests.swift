import CraCore
import Testing

/// The link under the pointer on a WebKit page, reported by each of its frames (#1771).
struct FrameLinkHoverTests {
    /// A link in a frame shows, and the top frame's "" after it, which can come late, leaves it; the frame's own "" clears it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aFramesNoneClearsOnlyItsOwnLink() {
        var hover = FrameLinkHover()
        #expect(hover.report("https://a.example/", frame: "top", top: true) == "https://a.example/")
        #expect(hover.report("https://b.example/", frame: "inner", top: false) == "https://b.example/")
        #expect(hover.report("", frame: "top", top: true) == nil)
        #expect(hover.link == "https://b.example/")
        #expect(hover.report("", frame: "inner", top: false) == "")
        #expect(hover.link == "")
    }

    /// A frame that had no link says nothing new, and the same link again changes nothing.
    @Test func repeatsAndStrayNonesChangeNothing() {
        var hover = FrameLinkHover()
        #expect(hover.report("", frame: "top", top: true) == nil)
        #expect(hover.report("https://a.example/", frame: "top", top: true) == "https://a.example/")
        #expect(hover.report("https://a.example/", frame: "top", top: true) == nil)
        // The other way across: the top frame's link came first, then the frame's late "".
        #expect(hover.report("", frame: "inner", top: false) == nil)
        #expect(hover.report("", frame: "top", top: true) == "")
    }

    /// A link in a frame below the top one says so, where WebKitBrowser loads a plain click in that frame; the top frame's
    /// doesn't, and the same address moving between them is told again (LinkPreview.Surface.webKitFrame).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aLinkInAFrameSaysItIsNotInTheTopFrame() {
        var hover = FrameLinkHover()
        #expect(hover.report("https://a.example/", frame: "inner", top: false) == "https://a.example/")
        #expect(hover.inFrame)
        #expect(hover.report("https://a.example/", frame: "top", top: true) == "https://a.example/")
        #expect(!hover.inFrame)
        #expect(hover.report("https://a.example/", frame: "top", top: true) == nil)
        #expect(hover.report("https://b.example/", frame: "inner", top: false) == "https://b.example/")
        #expect(hover.report("", frame: "inner", top: false) == "")
        #expect(!hover.inFrame)
    }

    /// A link clicked in a frame loads there: the frame's page clears its link as it goes (pagehide), and the frame's next
    /// page, under a new name, shows the same link again when the pointer is on it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aFramesPageThatGoesClearsItsLink() {
        var hover = FrameLinkHover()
        #expect(hover.report("https://a.example/", frame: "old", top: false) == "https://a.example/")
        #expect(hover.report("", frame: "old", top: false) == "")
        #expect(hover.report("https://a.example/", frame: "new", top: false) == "https://a.example/")
    }

    /// A new page in the top frame clears every frame's link, and a frame of the old page that says "" late changes
    /// nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aNewPageClearsEveryFramesLink() {
        var hover = FrameLinkHover()
        #expect(hover.pageCommitted() == nil)
        #expect(hover.report("https://a.example/", frame: "inner", top: false) == "https://a.example/")
        #expect(hover.pageCommitted() == "")
        #expect(hover.link == "" && !hover.inFrame)
        #expect(hover.report("", frame: "inner", top: false) == nil)
        #expect(hover.report("https://b.example/", frame: "top", top: true) == "https://b.example/")
    }
}
