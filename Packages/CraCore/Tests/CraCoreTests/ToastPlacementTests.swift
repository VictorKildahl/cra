import CoreGraphics
import CraCore
import Testing

/// Arc's toast at the top right of the page, inside the window when the page runs past it (the Library open).
struct ToastPlacementTests {
    let toast = CGSize(width: 270, height: 42)
    let window = CGRect(x: 0, y: 0, width: 1280, height: 800)

    @Test func sitsAtThePagesTopRight() {
        // The tab sidebar at 328 pt, the card 10 pt in from the window's edges.
        let page = CGRect(x: 328, y: 10, width: 942, height: 780)
        #expect(ToastPlacement.frame(size: toast, page: page, window: window) == CGRect(x: 991, y: 740, width: 270, height: 42))
        // The sidebar on the right (#464): the page ends 328 pt short of the window's edge, and so does the toast.
        let left = CGRect(x: 10, y: 10, width: 942, height: 780)
        #expect(ToastPlacement.frame(size: toast, page: left, window: window).maxX == 943)
    }

    @Test func staysInsideTheWindowBesideTheLibrary() {
        // The Library at 417 pt; the page keeps the width it had beside a 328 pt tab sidebar and ends 79 pt past
        // the window's edge (LibraryWidth.page). The toast ends 9 pt in from the window's edge, not 70 pt past it.
        let width = LibraryWidth.page(window: 1280, library: 417, tabSidebar: 328, inset: 10)
        let page = CGRect(x: 417, y: 10, width: width, height: 780)
        #expect(page.maxX == 1359)
        let frame = ToastPlacement.frame(size: toast, page: page, window: window)
        #expect(frame == CGRect(x: 1001, y: 740, width: 270, height: 42))
        #expect(window.contains(frame))
    }

    @Test func aToastTooWideForTheWindowIsCutToFit() {
        // Cra's narrowest window (640 pt) with the Library open, and "Tab restored to <space>. Click to view." for a
        // 60-character space name: 635 pt. The page shows up to 630 pt, so the toast would start 14 pt left of the
        // window (#1129). It starts 9 pt in from the window's left edge instead, as from its right.
        let narrow = CGRect(x: 0, y: 0, width: 640, height: 420)
        let library = LibraryWidth.sidebar(window: 640)
        let page = CGRect(x: library, y: 10, width: LibraryWidth.page(window: 640, library: library, tabSidebar: 328, inset: 10), height: 400)
        #expect(page.maxX == 630)
        let frame = ToastPlacement.frame(size: CGSize(width: 635, height: 42), page: page, window: narrow)
        #expect(frame == CGRect(x: 9, y: 360, width: 612, height: 42))
        #expect(narrow.contains(frame))
    }

    /// Every page a toast sits over, in each window at its narrowest: the browser window (640 × 420) with the tab
    /// sidebar (328 pt) on the left, on the right (#464), hidden, and with the Library open; the Little Window
    /// (480 × 360), over its whole content; Settings (684 × 650, which does not resize), under its 89 pt tab bar.
    static let placements: [(String, CGRect, CGRect)] = {
        let browser = CGRect(x: 0, y: 0, width: 640, height: 420)
        let library = LibraryWidth.sidebar(window: 640)
        let besideLibrary = LibraryWidth.page(window: 640, library: library, tabSidebar: 328, inset: 10)
        return [
            ("sidebar on the left", browser, CGRect(x: 328, y: 10, width: 302, height: 400)),
            ("sidebar on the right", browser, CGRect(x: 10, y: 10, width: 302, height: 400)),
            ("sidebar hidden", browser, CGRect(x: 10, y: 10, width: 620, height: 400)),
            ("Library open", browser, CGRect(x: library, y: 10, width: besideLibrary, height: 400)),
            ("Little Window", CGRect(x: 0, y: 0, width: 480, height: 360), CGRect(x: 0, y: 0, width: 480, height: 360)),
            ("Settings", CGRect(x: 0, y: 0, width: 684, height: 650), CGRect(x: 0, y: 0, width: 684, height: 561)),
        ]
    }()

    /// "Still waiting for <host> to respond" for a 40-character host, with Stop Loading and ✕, is 649 pt; a toast
    /// wider than any of Cra's windows is 700 pt. Each ends where it did, 9 pt in from what the window shows of the page,
    /// and starts no nearer than 9 pt to the window's left edge. A 270 pt toast fits each and keeps its size.
    @Test(arguments: placements)
    func aLongToastStaysInsideTheWindow(placement: String, window: CGRect, page: CGRect) {
        let right = min(page.maxX, window.maxX) - 9
        for width: CGFloat in [649, 700] {
            let frame = ToastPlacement.frame(size: CGSize(width: width, height: 42), page: page, window: window)
            #expect(frame.maxX == right, "\(placement): a \(width) pt toast ends where it did")
            #expect(frame.width == min(width, right - 9), "\(placement): a \(width) pt toast is cut only as far as it must")
            #expect(frame.minX >= window.minX + 9 && window.contains(frame), "\(placement): a \(width) pt toast at \(frame)")
        }
        let fits = ToastPlacement.frame(size: toast, page: page, window: window)
        #expect(fits == CGRect(x: right - 270, y: min(page.maxY, window.maxY) - 50, width: 270, height: 42), "\(placement)")
    }

    /// The Safari engine notice hangs under the compass in the toolbar's address (SafariEngineNotice), not at the page's
    /// top right, where it covered tv.apple.com's Sign In. The toolbar is 32 pt over the page, the compass's 24 pt box
    /// 4 pt from its top and bottom; the pill is centred under the compass, 8 pt into the page, its caret on the compass.
    @Test func theEngineNoticeHangsUnderTheCompassNotAtTheTopRight() {
        let page = CGRect(x: 328, y: 10, width: 942, height: 748)
        let compass = CGRect(x: 700, y: page.maxY + 4, width: 24, height: 24)
        let notice = CGSize(width: 280, height: 42)
        let hung = ToastPlacement.hanging(size: notice, under: compass, page: page, window: window, corner: 12, caretHalfWidth: 9)
        #expect(hung.frame == CGRect(x: 572, y: page.maxY - 8 - 42, width: 280, height: 42))
        #expect(hung.frame.minX + hung.caretX == compass.midX)
        // Clear of the top right, where the toast was and the site's Sign In is.
        let topRight = ToastPlacement.frame(size: notice, page: page, window: window)
        #expect(!hung.frame.intersects(topRight))
    }

    /// With the toolbar hidden the compass is in the sidebar's address field, lower than the page's top: the notice
    /// hangs 8 pt under it, kept 9 pt inside the window, and its caret points as near the compass as the pill's
    /// rounded corner lets it.
    @Test func theEngineNoticeHangsFromTheSidebarsField() {
        let page = CGRect(x: 328, y: 10, width: 942, height: 780)
        let compass = CGRect(x: 15, y: 724, width: 24, height: 24)
        let hung = ToastPlacement.hanging(size: CGSize(width: 280, height: 42), under: compass, page: page, window: window,
                                          corner: 12, caretHalfWidth: 9)
        #expect(hung.frame == CGRect(x: 9, y: 724 - 8 - 42, width: 280, height: 42))
        #expect(hung.caretX == 21)
        #expect(abs(hung.frame.minX + hung.caretX - compass.midX) <= 3)
    }

    /// A window narrower than the notice: cut to 9 pt in from either edge, as the top right toast is, its caret
    /// still over the compass.
    @Test func theEngineNoticeIsCutToANarrowWindow() {
        let narrow = CGRect(x: 0, y: 0, width: 300, height: 420)
        let page = CGRect(x: 10, y: 10, width: 280, height: 368)
        let compass = CGRect(x: 120, y: page.maxY + 4, width: 24, height: 24)
        let hung = ToastPlacement.hanging(size: CGSize(width: 320, height: 42), under: compass, page: page, window: narrow,
                                          corner: 12, caretHalfWidth: 9)
        #expect(hung.frame == CGRect(x: 9, y: page.maxY - 50, width: 282, height: 42))
        #expect(hung.frame.minX + hung.caretX == compass.midX)
        #expect(narrow.contains(hung.frame))
    }

    /// A notice of an odd width ("Apple TV plays with Safari's engine" is 261 pt) starts on a whole point, where AppKit
    /// puts its window, not at 481.5, which AppKit moves to 481 and so takes the caret half a point off the compass.
    @Test func anOddWidthNoticeStartsOnAWholePointWithItsCaretOnTheCompass() {
        let page = CGRect(x: 0, y: 0, width: 1280, height: 388)
        let compass = CGRect(x: 600, y: 392, width: 24, height: 24)
        let hung = ToastPlacement.hanging(size: CGSize(width: 261, height: 42), under: compass, page: page, window: window,
                                          corner: 12, caretHalfWidth: 9)
        #expect(hung.frame.minX == 481)
        #expect(hung.frame.minX + hung.caretX == compass.midX)
        #expect(abs(hung.frame.midX - compass.midX) <= 0.5)
    }

    /// The cut comes off the words after a key cap first, then off the words before it; an uncut toast keeps both.
    @Test func theCutComesOffTheLastTextFirst() {
        // "You can use [⌘S] to easily show and hide your Sidebar!": 80 pt before the cap, 247 pt after it.
        #expect(ToastPlacement.texts([80, 247], cut: 0) == [80, 247])
        #expect(ToastPlacement.texts([80, 247], cut: 100) == [80, 147])
        #expect(ToastPlacement.texts([80, 247], cut: 267) == [60, 0])
        // A toast with one text, with or without buttons: the text gives up the whole cut.
        #expect(ToastPlacement.texts([611], cut: 23) == [588])
    }
}
