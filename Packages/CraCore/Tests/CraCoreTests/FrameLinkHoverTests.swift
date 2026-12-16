import CraCore
import Testing

/// The link under the pointer on a WebKit page, reported by each of its frames (#1771).
struct FrameLinkHoverTests {
    /// A link in a frame shows, and the top frame's "" after it, which can come late, leaves it; the frame's own "" clears it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1771"))
    func aFramesNoneClearsOnlyItsOwnLink() {
        var hover = FrameLinkHover()
        #expect(hover.report("https://a.example/", frame: "top") == "https://a.example/")
        #expect(hover.report("https://b.example/", frame: "inner") == "https://b.example/")
        #expect(hover.report("", frame: "top") == nil)
        #expect(hover.link == "https://b.example/")
        #expect(hover.report("", frame: "inner") == "")
        #expect(hover.link == "")
    }

    /// A frame that had no link says nothing new, and the same link again changes nothing.
    @Test func repeatsAndStrayNonesChangeNothing() {
        var hover = FrameLinkHover()
        #expect(hover.report("", frame: "top") == nil)
        #expect(hover.report("https://a.example/", frame: "top") == "https://a.example/")
        #expect(hover.report("https://a.example/", frame: "top") == nil)
        // The other way across: the top frame's link came first, then the frame's late "".
        #expect(hover.report("", frame: "inner") == nil)
        #expect(hover.report("", frame: "top") == "")
    }
}
