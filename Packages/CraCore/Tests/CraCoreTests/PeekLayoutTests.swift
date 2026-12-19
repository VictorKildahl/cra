import CoreGraphics
import Foundation
import CraCore
import Testing

/// Arc's Peek as measured (docs/arc-reverse-engineering.md, "Peek and the copy toast's Share
/// button"): a 1728 × 1084 pt window, sidebar edge at 347, AX frames turned y-up.
struct PeekLayoutTests {
    static let window = CGSize(width: 1728, height: 1084)

    @Test func cardMatchesArc() {
        let card = PeekLayout.card(in: PeekLayout.area(window: Self.window, contentMinX: 347))
        // Arc: x 485…1590, 12 pt under the window's top, 12.5 above its bottom.
        #expect(card == CGRect(x: 485, y: 12, width: 1105, height: 1060))
    }

    @Test func buttonsMatchArc() {
        let card = PeekLayout.card(in: PeekLayout.area(window: Self.window, contentMinX: 347))
        let buttons = PeekLayout.buttons(beside: card)
        // Arc's tops, 19 / 63 / 106 pt under the window's top (y down).
        let topsFromWindowTop = buttons.map { Self.window.height - $0.maxY }
        #expect(buttons.allSatisfy { $0.minX == 1603 && $0.size == PeekLayout.buttonSize })
        #expect(zip(topsFromWindowTop, [19.0, 63, 106]).allSatisfy { abs($0 - $1) <= 0.5 })
        #expect(PeekLayout.column(beside: card) == CGRect(x: 1603, y: buttons[2].minY, width: 34, height: buttons[0].maxY - buttons[2].minY))
    }

    /// Settings ▸ Links ▸ "Show Peek buttons on the left" (not in Arc): the same column, Close on top, as far left of
    /// the card as Arc's is right of it, near the window's traffic lights. Right stays the default.
    @Test func buttonsCanSitLeftOfTheCard() {
        let card = PeekLayout.card(in: PeekLayout.area(window: Self.window, contentMinX: 347))
        let right = PeekLayout.buttons(beside: card)
        let left = PeekLayout.buttons(beside: card, side: .left)
        #expect(PeekLayout.buttons(beside: card, side: .right) == right)
        #expect(left.allSatisfy { $0.maxX == card.minX - PeekLayout.buttonGap && $0.size == PeekLayout.buttonSize })
        #expect(left.map(\.minY) == right.map(\.minY))
        #expect(PeekLayout.column(beside: card, side: .left) == left.reduce(CGRect.null) { $0.union($1) })
        #expect(AppSettings().peekButtonsSide == .right)
    }

    /// The choice is kept in settings.json; a file from before it, or with a value this Cra doesn't know, is right.
    @Test func buttonsSideIsKeptInSettingsJSON() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"autoHidePeekToolbar": true}"#.utf8))
        #expect(old.peekButtonsSide == .right)
        let odd = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"peekButtonsSide": "top"}"#.utf8))
        #expect(odd.peekButtonsSide == .right)
        var settings = AppSettings()
        settings.peekButtonsSide = .left
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.peekButtonsSide == .left)
    }

    /// Growing and closing, a column left of the card rides its top-left corner as Arc's rides the top-right.
    @Test func leftColumnRidesTheOtherCorner() {
        let card = PeekLayout.card(in: PeekLayout.area(window: Self.window, contentMinX: 347))
        let column = PeekLayout.column(beside: card, side: .left)
        #expect(PeekLayout.column(column, card: card, frame: card) == column)
        let half = CGRect(x: 600, y: 300, width: card.width / 2, height: 400)
        let c = PeekLayout.column(column, card: card, frame: half)
        #expect(abs(c.width - column.width / 2) < 0.001)
        #expect(abs(half.maxY - c.maxY - PeekLayout.buttonTop) < 0.5)
        #expect(abs(half.minX - c.maxX - PeekLayout.buttonGap / 2) < 0.001)
    }

    @Test func clicksNearTheEdgeResizeLikeArc() {
        // Arc 1.172.1, a 1100 × 760 pt window: 1–3 pt inside an edge resize and keep the Peek, 4 pt
        // in closes it.
        let window = CGRect(x: 100, y: 80, width: 1100, height: 760)
        let area = PeekLayout.dismissArea(covering: window)
        for d: CGFloat in [1, 2, 3 - 0.01] {
            for p in [CGPoint(x: window.maxX - d, y: window.midY), CGPoint(x: window.minX + d, y: window.midY),
                      CGPoint(x: window.midX, y: window.maxY - d), CGPoint(x: window.midX, y: window.minY + d)] {
                #expect(!area.contains(p), "\(d) pt in")
            }
        }
        for p in [CGPoint(x: window.maxX - 4, y: window.midY), CGPoint(x: window.minX + 4, y: window.midY),
                  CGPoint(x: window.midX, y: window.maxY - 4), CGPoint(x: window.midX, y: window.minY + 4)] {
            #expect(area.contains(p))
        }
        #expect(window.contains(area))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/242")) func aClickOnTheSidebarIsTheSidebars() {
        // Arc 1.172.1, 8 Nov: a click on another tab's row with a Peek over the page opens that tab
        // (the Peek waits on its own); only the page area closes the Peek.
        let window = CGRect(x: 0, y: 33, width: 1728, height: 1084)
        let area = PeekLayout.dismissArea(covering: window, contentMinX: 236)
        for x: CGFloat in [1, 6, 114, 235] { #expect(!area.contains(CGPoint(x: x, y: 600)), "sidebar at \(x)") }
        for x: CGFloat in [236, 300, 1724.99] { #expect(area.contains(CGPoint(x: x, y: 600)), "page at \(x)") }
        // The resize band stays out at the top, right and bottom.
        #expect(area.maxX == window.maxX - 3 && area.minY == window.minY + 3 && area.maxY == window.maxY - 3)
        // With the sidebar hidden the page fills the window, and so does the area.
        #expect(PeekLayout.dismissArea(covering: window, contentMinX: 0) == PeekLayout.dismissArea(covering: window))
        #expect(PeekLayout.dismissArea(covering: window, contentMinX: 0).minX == 3)
    }

    @Test func hiddenSidebarCentresOnTheWindow() {
        let card = PeekLayout.card(in: PeekLayout.area(window: Self.window, contentMinX: 0))
        #expect(card.midX == Self.window.width / 2)
        #expect(card.width == (Self.window.width * 0.8).rounded())
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/204")) func withoutALinkItGrowsFromTheArea() {
        // Arc from a link that covers the page (3 Nov): the card starts as the whole area.
        let area = PeekLayout.area(window: Self.window, contentMinX: 347)
        let card = PeekLayout.card(in: area)
        #expect(PeekLayout.opening(from: area, to: card, at: 0).frame == area)
        #expect(PeekLayout.opening(from: area, to: card, at: PeekLayout.openDuration).frame == card)
        #expect(PeekLayout.closing(from: card, to: area, at: PeekLayout.closeToAreaDuration, duration: PeekLayout.closeToAreaDuration).frame == area)
    }

    // MARK: Growing out of the link (Arc 1.171, small links, 60 fps, 6 Nov 2026, GitHub #204)

    static let card = PeekLayout.card(in: PeekLayout.area(window: window, contentMinX: 347))
    /// Link A of the run: x 407, 132 pt under the window's top, 68 × 31.
    static let link = CGRect(x: 407, y: 1084 - 132 - 31, width: 68, height: 31)

    @Test func curvesRunFromZeroToOne() {
        for c in [PeekLayout.Curve.easeOut, .easeOutCubic, .close] {
            #expect(c(0) == 0 && c(1) == 1 && c(-1) == 0 && c(2) == 1)
            #expect(c(0.25) < c(0.5) && c(0.5) < c(0.75))
        }
        // The ease-out cubic's own value, 1 − (1 − u)³, within a hair.
        #expect(abs(PeekLayout.Curve.easeOutCubic(0.5) - 0.875) < 0.02)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/204")) func opensFromTheLinkAndLandsOnTheCard() {
        let start = PeekLayout.opening(from: Self.link, to: Self.card, at: 0)
        #expect(start.frame == Self.link)
        #expect(start.cardOpacity == 0 && start.buttonsOpacity == 0)
        let end = PeekLayout.opening(from: Self.link, to: Self.card, at: PeekLayout.openDuration)
        #expect(end.frame == Self.card)
        #expect(end.cardOpacity == 1 && end.buttonsOpacity == 1)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/204")) func heightLagsWidthAsInArc() {
        // Arc, run A: when the width was 60.3 % of the way, the height was 47.9 %.
        var t = 0.0
        while PeekLayout.opening(from: Self.link, to: Self.card, at: t).frame.width < Self.link.width + 0.603 * (Self.card.width - Self.link.width) { t += 0.0005 }
        let f = PeekLayout.opening(from: Self.link, to: Self.card, at: t).frame
        let q = (f.height - Self.link.height) / (Self.card.height - Self.link.height)
        #expect(abs(q - 0.479) < 0.05)
        // The centre goes with the width.
        let p = (f.midX - Self.link.midX) / (Self.card.midX - Self.link.midX)
        #expect(abs(p - 0.603) < 0.01)
        // The opening card is almost fully visible by then.
        #expect(PeekLayout.opening(from: Self.link, to: Self.card, at: t).cardOpacity > 0.88)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/204")) func closesBackIntoTheLink() {
        let start = PeekLayout.closing(from: Self.card, to: Self.link, at: 0)
        #expect(start.frame == Self.card && start.sourceOpacity == 0 && start.buttonsOpacity == 1)
        let end = PeekLayout.closing(from: Self.card, to: Self.link, at: PeekLayout.closeScaleDuration)
        #expect(end.frame == Self.link && end.buttonsOpacity == 0)
        // Arc, run B: the link picture at about a third when the frame was 80 % of the way.
        var t = 0.0
        while PeekLayout.closing(from: Self.card, to: Self.link, at: t).frame.width > Self.card.width - 0.8 * (Self.card.width - Self.link.width) { t += 0.0005 }
        let a = PeekLayout.closing(from: Self.card, to: Self.link, at: t).sourceOpacity
        #expect(a > 0.15 && a < 0.5)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/204")) func pageScalesWithTheWidthFromTheTopLeft() {
        let frame = PeekLayout.frame(from: Self.link, to: Self.card, p: 0.6, q: 0.48)
        let c = PeekLayout.content(in: frame, card: Self.card)
        #expect(abs(c.width - frame.width) < 0.001)
        #expect(abs(c.maxY - frame.height) < 0.001 && c.minX == 0)
        #expect(abs(c.height / Self.card.height - frame.width / Self.card.width) < 0.001)
        #expect(PeekLayout.content(in: Self.card, card: Self.card) == CGRect(origin: .zero, size: Self.card.size))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/204")) func columnRidesTheCorner() {
        let column = PeekLayout.column(beside: Self.card)
        #expect(PeekLayout.column(column, card: Self.card, frame: Self.card) == column)
        let half = CGRect(x: 600, y: 300, width: Self.card.width / 2, height: 400)
        let c = PeekLayout.column(column, card: Self.card, frame: half)
        #expect(abs(c.width - column.width / 2) < 0.001)
        #expect(abs(half.maxY - c.maxY - PeekLayout.buttonTop) < 0.5)
        #expect(abs(c.minX - half.maxX - PeekLayout.buttonGap / 2) < 0.001)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/204")) func linkFractionsMapOntoThePage() {
        let page = CGRect(x: 347, y: 0, width: 1371, height: 1032)
        // Run A's link: 60, 90, 68 × 31 CSS px in a 1371 × 1032 view.
        let f = CGRect(x: 60.0 / 1371, y: 90.0 / 1032, width: 68.0 / 1371, height: 31.0 / 1032)
        let r = PeekLayout.source(fraction: f, in: page)!
        #expect(abs(r.minX - 407) < 0.001 && abs(r.maxY - (1032 - 90)) < 0.001 && abs(r.width - 68) < 0.001)
        // Off the page, empty or not a number: no source.
        #expect(PeekLayout.source(fraction: CGRect(x: 2, y: 0, width: 0.1, height: 0.1), in: page) == nil)
        #expect(PeekLayout.source(fraction: CGRect(x: 0, y: 0, width: 0, height: 0.1), in: page) == nil)
        #expect(PeekLayout.source(fraction: CGRect(x: .nan, y: 0, width: 0.1, height: 0.1), in: page) == nil)
        // Partly scrolled out: the part on the page.
        #expect(PeekLayout.source(fraction: CGRect(x: 0.5, y: -0.02, width: 0.1, height: 0.05), in: page)?.maxY == page.maxY)
    }

    // MARK: Where it grows from when the page can't say (GitHub #359)

    static let page = CGRect(x: 347, y: 0, width: 1381, height: 1084)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/359")) func aLinkThePageFoundWins() {
        #expect(PeekLayout.origin(link: Self.link, pointer: CGPoint(x: 900, y: 500), sinceMouseDown: 0.1, page: Self.page) == .link(Self.link))
        #expect(PeekLayout.origin(link: Self.link, pointer: nil, sinceMouseDown: .infinity, page: Self.page) == .link(Self.link))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/359")) func aClickThePageCantPlaceGrowsFromThePointer() {
        // A link in a shadow root the page script can't open, in another site's frame, or a page too
        // busy to answer in time: the click was still on the link, so the card grows from there,
        // not from the window's whole area.
        let p = CGPoint(x: 900, y: 500)
        let o = PeekLayout.origin(link: nil, pointer: p, sinceMouseDown: 0.2, page: Self.page)
        #expect(o == .click(CGRect(x: 890, y: 490, width: 20, height: 20)))
        #expect(o?.rect.size == PeekLayout.clickSourceSize)
        // Kept on the page near its edge.
        let edge = PeekLayout.origin(link: nil, pointer: CGPoint(x: Self.page.minX + 2, y: Self.page.maxY - 1), sinceMouseDown: 0.2, page: Self.page)
        #expect(edge.map { Self.page.contains($0.rect) } == true)
        #expect(edge?.rect.size == PeekLayout.clickSourceSize)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/359")) func noClickNoLinkStillGrowsFromTheArea() {
        // Return on a link nobody focused, or a page's own window.open: no click to grow from, so the
        // whole area, as before (withoutALinkItGrowsFromTheArea).
        let p = CGPoint(x: 900, y: 500)
        #expect(PeekLayout.origin(link: nil, pointer: p, sinceMouseDown: PeekLayout.clickRecency + 0.01, page: Self.page) == nil)
        #expect(PeekLayout.origin(link: nil, pointer: nil, sinceMouseDown: 0.1, page: Self.page) == nil)
        // The pointer off the page (on the sidebar) is not where the link was.
        #expect(PeekLayout.origin(link: nil, pointer: CGPoint(x: 100, y: 500), sinceMouseDown: 0.1, page: Self.page) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/359")) func theScriptLooksInsideShadowRoots() {
        // Reddit's post links sit in open shadow roots: elementFromPoint and activeElement stop at the
        // host, and closest() never leaves a root. The script goes in, and back out through hosts.
        let s = PeekLayout.sourceScript(pointer: CGPoint(x: 0.25, y: 0.5))
        #expect(s.contains(".shadowRoot"))
        #expect(s.contains(".host"))
        #expect(!s.contains("e.closest("))
    }

    @Test func scriptAnswersParse() {
        #expect(PeekLayout.fraction(fromScript: ["x": 0.1, "y": 0.2, "width": 0.05, "height": 0.03]) == CGRect(x: 0.1, y: 0.2, width: 0.05, height: 0.03))
        #expect(PeekLayout.fraction(fromScript: ["x": "0.1", "y": 0.2, "width": 0.05, "height": 0.03]) == nil)
        #expect(!PeekLayout.sourceScript(pointer: nil).contains("nan"))
        #expect(PeekLayout.sourceScript(pointer: CGPoint(x: 0.25, y: 0.5)).contains("0.25 * vv.width"))
    }

    /// #682: on X the timeline re-renders while a Peek is open and swaps the link's element for a new one in the same
    /// place; the close asked for the old element, got null and grew out to the whole area. A script that fails is
    /// not a link that's gone either.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/682"))
    func aCloseGoesToTheAreaOnlyWhenTheLinkIsGone() {
        let stored = CGRect(x: 100, y: 500, width: 129, height: 18)
        let moved = CGRect(x: 100, y: 420, width: 129, height: 18)
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        #expect(PeekLayout.closeTarget(.found(moved), stored: stored, area: area) == .link(moved))
        #expect(PeekLayout.closeTarget(.gone, stored: stored, area: area) == .area(area))
        // No answer in time, or an exception: where the link was at open, not the area.
        #expect(PeekLayout.closeTarget(.noAnswer, stored: stored, area: area) == .link(stored))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/682"))
    func aRecycledLinkIsFoundAgainByItsAddress() {
        let open = PeekLayout.sourceScript(pointer: CGPoint(x: 0.25, y: 0.5))
        #expect(open.contains("__craPeekHref"))
        let again = PeekLayout.sourceAgainScript(near: CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.1))
        // The same element while it's there; else a link to the same address at the old spot, else the nearest one.
        #expect(again.contains("a.isConnected"))
        #expect(again.contains("__craPeekHref"))
        #expect(again.contains("elementFromPoint"))
        #expect(again.contains("querySelectorAll"))
        #expect(again.contains("0.2 * vv.width"))
        #expect(!PeekLayout.sourceAgainScript(near: nil).contains("nan"))
    }

    /// The rect a Peek grew from, back as the page measures it (the inverse of `source(fraction:in:)`).
    @Test func aRectGoesBackToItsFraction() {
        let page = CGRect(x: 300, y: 10, width: 1000, height: 800)
        let f = CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.05)
        let r = PeekLayout.source(fraction: f, in: page)!
        let back = PeekLayout.fraction(of: r, in: page)!
        #expect(abs(back.minX - f.minX) < 1e-9 && abs(back.minY - f.minY) < 1e-9)
        #expect(abs(back.width - f.width) < 1e-9 && abs(back.height - f.height) < 1e-9)
        #expect(PeekLayout.fraction(of: r, in: .zero) == nil)
    }

    /// A Peek closed with its button, a key or a click behind it closes as Arc's does, in 0.16 s, already a good way
    /// home a third of the way in; only a close that carries on from a swipe takes the slower, eased path (#1757: every
    /// close into a link took 0.27 s with a slow start, and Cra's Peek closed visibly later than Arc's).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1757"))
    func aPeekClosesAsFastAsArcsUnlessItCarriesOnFromASwipe() {
        let link = PeekLayout.CloseTarget.link(Self.link), area = PeekLayout.CloseTarget.area(Self.card.insetBy(dx: -40, dy: -40))
        #expect(PeekLayout.closeDuration(to: link, swiped: false) == 0.16)
        #expect(PeekLayout.closeDuration(to: area, swiped: false) == 0.16)
        #expect(PeekLayout.closeDuration(to: link, swiped: true) == PeekLayout.originCloseDuration)
        let start = PeekLayout.Moment(frame: Self.card, sourceOpacity: 0, buttonsOpacity: 1)
        let end = PeekLayout.closing(from: start, to: link, swiped: false, at: 0.16)
        #expect(end.frame == Self.link && end.sourceOpacity == 1 && end.buttonsOpacity == 0)
        // A third of the way in, more than a third of the way home (the eased swipe path is barely moving then).
        let third = PeekLayout.closing(from: start, to: link, swiped: false, at: 0.16 / 3)
        let shrunk = (Self.card.width - third.frame.width) / (Self.card.width - Self.link.width)
        #expect(shrunk > 0.33, "\(shrunk)")
        let eased = PeekLayout.closing(from: start, to: link, swiped: true, at: 0.16 / 3)
        #expect((Self.card.width - eased.frame.width) / (Self.card.width - Self.link.width) < shrunk)
        // Out to the area, the buttons keep their column.
        let column = CGRect(x: 10, y: 10, width: 40, height: 100)
        var held = start
        held.column = column
        #expect(PeekLayout.closing(from: held, to: area, swiped: false, at: 0.05).column == column)
    }
}

/// The card behind a Peek, as Arc 1.177 draws it (#1826): the whole card draws back, and it turns see-through
/// rather than darker, so a dark theme is what makes it look dark.
struct PeekBackdropCardTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1826"))
    func theWholeCardDrawsBackAndTurnsSeeThrough() {
        let veiled = PeekLayout.backdrop(veiled: true, edgeToEdge: false)
        let size = CGSize(width: 1381, height: 736)
        #expect(veiled.inset == PeekLayout.pageInset && veiled.scale(of: size).width < 1)
        #expect(veiled.alpha == PeekLayout.pageAlpha && veiled.alpha < 1)
        // Edge to edge there is no card to draw back, only the fade.
        #expect(PeekLayout.backdrop(veiled: true, edgeToEdge: true).scale(of: size) == CGSize(width: 1, height: 1))
        #expect(PeekLayout.backdrop(veiled: false, edgeToEdge: false) == .init(alpha: 1, inset: 0))
    }

    /// Arc 1.177's binary (Aawegg, 17 Dec 2026): the page card goes 9 pt in on every side at any size, by
    /// 1 − 18 / width across and 1 − 18 / height down, to 0.3, on the card's close spring and back on its open one.
    /// Cra's 0.985 both ways put a 1381 × 736 pt page 10.4 pt in at the sides and 5.5 pt at the top and bottom.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1826"), arguments: [CGSize(width: 1381, height: 736), CGSize(width: 700, height: 500), CGSize(width: 2400, height: 1300)])
    func theCardGoesNinePointsInOnEverySide(size: CGSize) {
        let scale = PeekLayout.backdrop(veiled: true, edgeToEdge: false).scale(of: size)
        let bounds = CGRect(origin: .zero, size: size)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let t = PeekLayout.backdropTransform(scale: scale, around: center, anchor: center)
        let corner = CGPoint(x: -center.x, y: -center.y).applying(t)
        #expect(abs(corner.x + center.x - 9) < 1e-9 && abs(corner.y + center.y - 9) < 1e-9)
        #expect(PeekLayout.pageAlpha == 0.3)
        #expect(PeekLayout.backdropSpring(veiled: true) == .init(response: 0.225, dampingFraction: 0.895))
        #expect(PeekLayout.backdropSpring(veiled: false) == .init(response: 0.245, dampingFraction: 0.865))
        // A card too small to draw back stays whole rather than turning inside out.
        #expect(PeekLayout.backdrop(veiled: true, edgeToEdge: false).scale(of: CGSize(width: 30, height: 30)) == CGSize(width: 1, height: 1))
    }
}

/// Expanding a Peek into a tab: the page lands in its card, which bounces a little as Arc's does (#1827).
struct PeekExpandPopTests {
    /// Out to 101.4 % at 0.11 s and back to the card's own size by 0.24 s, rising all the way to the peak and
    /// falling all the way after it (giladgd's Arc 1.177 recording).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1827"))
    func theCardSwellsAndSettlesInArcsTime() {
        #expect(PeekLayout.expandPop(at: 0) == 1)
        #expect(abs(PeekLayout.expandPop(at: 0.11) - 1.014) < 1e-9)
        #expect(PeekLayout.expandPop(at: 0.24) == 1)
        #expect(PeekLayout.expandPop(at: 0.5) == 1)
        let rise = stride(from: 0.0, through: 0.11, by: 0.01).map(PeekLayout.expandPop(at:))
        let fall = stride(from: 0.11, through: 0.24, by: 0.01).map(PeekLayout.expandPop(at:))
        #expect(zip(rise, rise.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(zip(fall, fall.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(rise.allSatisfy { $0 >= 1 && $0 <= 1.014 + 1e-9 })
        // A slight bounce: never more than 1.4 % past the card.
        #expect(PeekLayout.expandPopScale < 1.02)
    }

    /// Arc's card has a soft shadow and no line round it (#2005): the reporter's crops of Arc 1.178 at 1x put the page
    /// 14.5–16 % darker at the card's edge, 7–9 % 2.5 pt out, 2–3 % 5.5 pt out and nothing 10 pt out. Cra's card had the
    /// window server's shadow, still 3 % darker 10 pt out, with a black line at the edge.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2005"))
    func theCardsShadowIsArcs() {
        let at = PeekLayout.shadowDarkness(outside:)
        #expect(at(0.5) > 0.13 && at(0.5) < 0.17)
        #expect(at(2.5) > 0.06 && at(2.5) < 0.10)
        #expect(at(5.5) > 0.01 && at(5.5) < 0.04)
        #expect(at(10) < 0.005)
        // Below the card as beside it: no drop.
        #expect(PeekLayout.shadowDrop == 0)
    }
}
