import CoreGraphics
import CraCore
import Testing

/// GitHub #346: a screenshot app's "window under the pointer" over a page is the main window,
/// whose card draws the page, not a clear window laid over it.
struct ScreenshotPickTests {
    /// A 1200×800 window at (100, 50) from the top left; its page area 862×780 at (428, 60).
    static let main = ScreenshotPick.Window(number: 1, frame: CGRect(x: 100, y: 50, width: 1200, height: 800))
    static let page = CGRect(x: 428, y: 60, width: 862, height: 780)
    static let pageCentre = CGPoint(x: 859, y: 450)

    /// The status bubble's strip in screen coordinates from the top left.
    static var strip: CGRect {
        let s = StatusBubbleStrip.frame(inPage: CGRect(origin: .zero, size: page.size))
        return CGRect(x: page.minX + s.minX, y: page.maxY - s.maxY, width: s.width, height: s.height)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/346")) func aPickOverThePageTakesTheMainWindow() {
        // Front to back, as Cra orders its children: status panel, then the page's Chrome window.
        let windows = [
            ScreenshotPick.Window(number: 3, frame: Self.strip),
            ScreenshotPick.Window(number: 2, frame: Self.page, shared: false),
            Self.main,
        ]
        #expect(ScreenshotPick.window(at: Self.pageCentre, in: windows) == Self.main)
        // The bubble's own strip is still a window of its own, as small as the bubble.
        let inStrip = CGPoint(x: Self.page.minX + 10, y: Self.page.maxY - 10)
        #expect(ScreenshotPick.window(at: inStrip, in: windows)?.number == 3)
    }

    @Test func aPageSizedClearWindowWasTheOneTaken() {
        // What 0.1.38 had: both clear windows covered the whole page and could be captured.
        let windows = [
            ScreenshotPick.Window(number: 3, frame: Self.page),
            ScreenshotPick.Window(number: 2, frame: Self.page),
            Self.main,
        ]
        #expect(ScreenshotPick.window(at: Self.pageCentre, in: windows)?.number == 3)
    }

    @Test func pickersSkipOtherLevelsHiddenWindowsAndPointsOutside() {
        let windows = [
            ScreenshotPick.Window(number: 5, frame: Self.page, layer: 101),
            ScreenshotPick.Window(number: 4, frame: Self.page, alpha: 0),
            Self.main,
        ]
        #expect(ScreenshotPick.window(at: Self.pageCentre, in: windows) == Self.main)
        #expect(ScreenshotPick.window(at: CGPoint(x: 10, y: 10), in: windows) == nil)
    }

    @Test func theStripIsTheBubbleAtThePagesBottomLeft() {
        #expect(StatusBubbleStrip.frame(inPage: CGRect(x: 0, y: 0, width: 862, height: 780)) == CGRect(x: 0, y: 0, width: 540, height: 34))
        #expect(StatusBubbleStrip.frame(inPage: CGRect(x: 20, y: 30, width: 300, height: 20)) == CGRect(x: 20, y: 30, width: 300, height: 20))
        #expect(StatusBubbleStrip.frame(inPage: .zero) == .zero)
    }

    /// Once the preview shows the whole address the strip runs the page's width, still only its bottom 34 pt: a long
    /// address isn't cut at 540 pt, and a pick over the rest of the page still takes the page (#346).
    @Test func theExpandedStripRunsThePagesWidth() {
        #expect(StatusBubbleStrip.frame(inPage: CGRect(x: 0, y: 0, width: 862, height: 780), expanded: true) == CGRect(x: 0, y: 0, width: 862, height: 34))
        #expect(StatusBubbleStrip.frame(inPage: CGRect(x: 20, y: 30, width: 300, height: 20), expanded: true) == CGRect(x: 20, y: 30, width: 300, height: 20))
        #expect(StatusBubbleStrip.frame(inPage: CGRect(x: 0, y: 0, width: 862, height: 780), expanded: false).width == 540)
    }
}

/// GitHub #346 on the engine (0.1.48): pickers that list windows through ScreenCaptureKit see no
/// sharing state and no alpha, so the window holding a profile's pages, laid over the whole Cra
/// window, was the one they took, and its capture was blank (grey).
struct ScreenshotPickScreenCaptureKitTests {
    static let main = ScreenshotPickTests.main
    /// A point in the sidebar, one on the toolbar and the page's centre: the whole window.
    static let points = [CGPoint(x: 200, y: 450), CGPoint(x: 800, y: 70), ScreenshotPickTests.pageCentre]

    @Test(.bug("https://github.com/crabrowser/cra/issues/346"))
    func aWindowLeftOutOfCaptureIsStillTakenByScreenCaptureKitPickers() {
        // 0.1.48: the hidden page host, alpha 0 and left out of capture, over the whole window.
        let windows = [
            ScreenshotPick.Window(number: 3, frame: ScreenshotPickTests.strip),
            ScreenshotPick.Window(number: 2, frame: Self.main.frame, alpha: 0, shared: false),
            Self.main,
        ]
        for p in Self.points {
            #expect(ScreenshotPick.window(at: p, in: windows, readsSharing: false)?.number == 2)
            // A window-list picker that reads the sharing state skips it, which is all 0.1.39 checked.
            #expect(ScreenshotPick.window(at: p, in: windows, readsSharing: true) == Self.main)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/346"))
    func withTheHostAStripOnTheTopEdgeEveryPickerTakesTheMainWindow() {
        // Screen coordinates from the top left, as the window list gives them: the strip lies near the
        // window's top left, clear of its resize edges (#1711).
        let appKitMain = CGRect(x: 100, y: 1117 - 850, width: 1200, height: 800)
        let host = PageHostStrip.frame(over: appKitMain)
        let topLeftHost = CGRect(x: host.minX, y: 1117 - host.maxY, width: host.width, height: host.height)
        #expect(topLeftHost == CGRect(x: 108, y: 58, width: 1184, height: 1))
        let windows = [
            ScreenshotPick.Window(number: 3, frame: ScreenshotPickTests.strip),
            ScreenshotPick.Window(number: 2, frame: topLeftHost, alpha: 0, shared: false),
            Self.main,
        ]
        for p in Self.points {
            #expect(ScreenshotPick.window(at: p, in: windows, readsSharing: false) == Self.main)
            #expect(ScreenshotPick.window(at: p, in: windows, readsSharing: true) == Self.main)
        }
    }

    @Test func theHostStripLiesNearTheWindowsTopLeft() {
        #expect(PageHostStrip.frame(over: CGRect(x: 0, y: 33, width: 1728, height: 1084)) == CGRect(x: 8, y: 1108, width: 1712, height: 1))
        #expect(PageHostStrip.frame(over: CGRect(x: -1920, y: 0, width: 800, height: 600)) == CGRect(x: -1912, y: 591, width: 784, height: 1))
        #expect(PageHostStrip.frame(over: .zero) == .zero)
        // Too small to hold it clear of the edges: the top row, as before.
        #expect(PageHostStrip.frame(over: CGRect(x: 10, y: 10, width: 12, height: 40)) == CGRect(x: 10, y: 49, width: 12, height: 1))
    }

    /// GitHub #1711 (ikoshura, 1.0.0 on macOS 27.3): no resize cursor over the window's top edge, only a press in the
    /// right spot resized. The page host strip lay on the top row, and a window over an edge takes that edge's resize
    /// band from the window server whether or not it takes the mouse. The strip stays clear of the top, left and right
    /// bands: 3 pt inside each edge, and the 3 pt around the strip that it takes.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1711"))
    func theHostStripLeavesEveryResizeEdgeFree() {
        for window in [CGRect(x: 100, y: 50, width: 1200, height: 800), CGRect(x: -1920, y: 0, width: 640, height: 420),
                       CGRect(x: 0, y: 33, width: 1728, height: 1084)] {
            let strip = PageHostStrip.frame(over: window)
            #expect(strip.height == PageHostStrip.height)
            #expect(PageHostStrip.leavesResizeEdgesFree(strip, in: window))
        }
        // What 1.0 did: the window's top row takes the top edge.
        let window = CGRect(x: 100, y: 50, width: 1200, height: 800)
        #expect(!PageHostStrip.leavesResizeEdgesFree(CGRect(x: 100, y: 849, width: 1200, height: 1), in: window))
        // 8 pt down but the window's whole width: its ends take the left and right edges on that row.
        #expect(!PageHostStrip.leavesResizeEdgesFree(CGRect(x: 100, y: 841, width: 1200, height: 1), in: window))
        // Within the band and what the strip takes around itself (6 pt), or outside the window.
        #expect(!PageHostStrip.leavesResizeEdgesFree(CGRect(x: 108, y: 844, width: 1184, height: 1), in: window))
        #expect(!PageHostStrip.leavesResizeEdgesFree(CGRect(x: 108, y: 851, width: 1184, height: 1), in: window))
        #expect(PageHostStrip.leavesResizeEdgesFree(CGRect(x: 106, y: 843, width: 1188, height: 1), in: window))
    }

    /// crash-page-host-layout-loop (1.0.3, macOS 27.4): the page host's own layout grew it back each time the strip
    /// shrank it, from inside the host's layout pass, until AppKit stopped Cra. The strip waits a turn for a change it
    /// didn't make, and keeps the room the host's layout insists on.
    @Test(.bug(id: "crash-page-host-layout-loop"))
    func theStripGivesWayToAHostThatKeepsGrowingBack() {
        let window = CGRect(x: 100, y: 50, width: 1200, height: 800)
        let strip = PageHostStrip.frame(over: window)
        var fit = PageHostFit()
        // The bridge lays the host over the window: the strip, right away.
        #expect(!fit.changedByOthers(host: window, over: window))
        #expect(fit.frame(host: window, over: window, now: 0) == strip)
        // AppKit grows it to the 40 pt its layout needs, keeping its width: a change the strip didn't make.
        let grown = CGRect(x: strip.minX, y: strip.maxY - 40, width: strip.width, height: 40)
        #expect(fit.changedByOthers(host: grown, over: window))
        #expect(fit.frame(host: grown, over: window, now: 0.02) == strip)
        #expect(fit.minimum == .zero)
        // Again, over the same window: the strip keeps 40 pt, its top and sides where they were.
        let kept = fit.frame(host: grown, over: window, now: 0.04)
        #expect(kept == nil)
        #expect(fit.minimum == CGSize(width: 0, height: 40))
        #expect(!fit.changedByOthers(host: grown, over: window))
        // Grown back from its bottom edge, it moves up to the strip's top, still 40 pt.
        let low = grown.offsetBy(dx: 0, dy: -40)
        let moved = CGRect(x: strip.minX, y: strip.maxY - 40, width: strip.width, height: 40)
        var fit2 = PageHostFit()
        _ = fit2.frame(host: window, over: window, now: 0)
        _ = fit2.frame(host: low, over: window, now: 0.02)
        #expect(fit2.frame(host: low, over: window, now: 0.04) == moved)
        // The window resizes: the strip follows, still as tall as the host needs, as wide as the window allows.
        let narrower = CGRect(x: 100, y: 50, width: 700, height: 600)
        let followed = fit.frame(host: grown, over: narrower, now: 5)
        #expect(followed == CGRect(x: 108, y: 642 - 40, width: 684, height: 40))
        #expect(PageHostStrip.leavesResizeEdgesFree(followed!, in: narrower))
    }

    /// Chrome moving the host now and then over the same window isn't AppKit insisting: growths seconds apart, or one
    /// the strip's own frame came between, still end in the 1 pt strip.
    @Test(.bug(id: "crash-page-host-layout-loop"))
    func occasionalGrowthsStillGetTheStrip() {
        let window = CGRect(x: 0, y: 33, width: 1728, height: 1084)
        let strip = PageHostStrip.frame(over: window)
        var fit = PageHostFit()
        #expect(fit.frame(host: window, over: window, now: 0) == strip)
        #expect(fit.frame(host: window, over: window, now: 10) == strip)
        #expect(fit.frame(host: window, over: window, now: 20) == strip)
        #expect(fit.minimum == .zero)
        // Moved or shrunk by others: fitted again, nothing learnt.
        #expect(fit.frame(host: strip.offsetBy(dx: 30, dy: 0), over: window, now: 20.1) == strip)
        #expect(fit.frame(host: CGRect(x: 8, y: 1108, width: 100, height: 1), over: window, now: 20.2) == strip)
        #expect(fit.minimum == .zero)
        // A growth while the window moved belongs to the move: the count starts over.
        let moved = window.offsetBy(dx: 50, dy: 0)
        #expect(fit.frame(host: moved, over: moved, now: 20.3) == PageHostStrip.frame(over: moved))
        #expect(fit.minimum == .zero)
    }

    /// crash-page-host-no-window (1.0.4): between two Cra windows the host has none, and its own frame stood in for it. A
    /// host that keeps a size was never at the strip over its own frame, so every fit moved it on, without end.
    @Test(.bug(id: "crash-page-host-no-window"))
    func aHostWithNoWindowIsPlacedOnce() {
        let window = CGRect(x: 100, y: 50, width: 1200, height: 800)
        let strip = PageHostStrip.frame(over: window)
        var fit = PageHostFit()
        _ = fit.frame(host: window, over: window, now: 0)
        let grown = CGRect(x: strip.minX, y: strip.maxY - 40, width: 1300, height: 40)
        _ = fit.frame(host: grown, over: window, now: 0.02)
        _ = fit.frame(host: grown, over: window, now: 0.04)
        #expect(fit.minimum == CGSize(width: 1300, height: 40))
        // Off its window and laid over the next one's frame: the strip there, once.
        let next = CGRect(x: 400, y: 90, width: 900, height: 600)
        #expect(!fit.changedByOthers(host: next, over: nil))
        let there = fit.frame(host: next, over: nil, now: 5)
        #expect(there == PageHostStrip.frame(over: next, atLeast: fit.minimum))
        #expect(!fit.changedByOthers(host: there!, over: nil))
        #expect(fit.frame(host: there!, over: nil, now: 5) == nil)
        // It joins that window: already in place.
        #expect(fit.frame(host: there!, over: next, now: 5.1) == nil)
    }

    /// Laid over a window with the frame of the one it left, twice within a second: not the host's layout growing back.
    @Test(.bug(id: "crash-page-host-no-window"))
    func movingBetweenWindowsWithOneFrameTeachesNoMinimum() {
        let window = CGRect(x: 0, y: 0, width: 1728, height: 1117), strip = PageHostStrip.frame(over: window)
        var fit = PageHostFit()
        for i in 0..<6 {
            let now = Double(i) * 0.1
            #expect(fit.frame(host: window, over: nil, now: now) == strip)
            #expect(fit.frame(host: strip, over: window, now: now) == nil)
        }
        #expect(fit.minimum == .zero)
    }

    @Test func theStripAtLeastAMinimumKeepsItsTopLeft() {
        let window = CGRect(x: 100, y: 50, width: 1200, height: 800)
        #expect(PageHostStrip.frame(over: window, atLeast: .zero) == PageHostStrip.frame(over: window))
        #expect(PageHostStrip.frame(over: window, atLeast: CGSize(width: 1500, height: 30))
                == CGRect(x: 108, y: 842 - 30, width: 1500, height: 30))
    }

    @Test func pickersStillSkipOtherLevels() {
        let windows = [ScreenshotPick.Window(number: 5, frame: Self.main.frame, layer: 101), Self.main]
        #expect(ScreenshotPick.window(at: ScreenshotPickTests.pageCentre, in: windows, readsSharing: false) == Self.main)
    }
}
