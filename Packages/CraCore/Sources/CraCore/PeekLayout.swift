import CoreGraphics
import Foundation

/// Where Arc's Peek card and its buttons go in a browser window (y up, as in AppKit).
///
/// Arc 1.171 (offline Arc, 1728 × 1084 pt window with a 347 pt sidebar, AX frames, 3 Nov 2026): the
/// card is centred on the area right of the sidebar (sidebar edge to the window's edge, not the page
/// card's), 80 % of its width (1105 of 1381 pt), 12 pt in from the window's top and bottom. Close,
/// Expand and Add To Split are 34 × 33 pt round buttons in a column 13 pt right of the card, the
/// first 7 pt below its top, 43.5 pt apart. The card has 8 pt corners and a 32 pt bar. The page
/// behind fades to 30 % and draws back 9 pt on every side (Arc 1.177's binary, #1826).
///
/// The motion (Arc 1.171, offline Arc, small links in two corners, 60 fps recordings, 6 Nov 2026,
/// GitHub #204): the card grows out of the clicked link and closes back into it. A picture of the
/// link fills the card's frame at first and fades out over it; closing, it fades back in as the card
/// lands on the link. The 3 Nov run that read "from the whole area" used a page that was one big
/// link, so the link was the area. Arc 1.172 only moved Chromium.
public enum PeekLayout {
    public static let widthFraction: CGFloat = 0.8
    public static let verticalInset: CGFloat = 12
    public static let cornerRadius: CGFloat = 8
    /// The card's shadow, the card's own and the open and close pictures' (#2005): Arc's card has a soft shadow and no
    /// edge line. Measured from the reporter's Arc 1.178 crops at 1x, on a dark page and a light one: the page 14.5–16 %
    /// darker at the card's edge beside it and below it, then 11, 8, 6, 4, 2.5 and 1 % a point further out each, a
    /// Gaussian of σ 3.5 pt at 33 % with no drop. The window server's shadow, which the card had, drew a black line
    /// round it (a white one inside it over a dark page), 30 % below it and reached 15 pt out.
    public static let shadowRadius: CGFloat = 4
    public static let shadowOpacity: Float = 0.33
    public static let shadowDrop: CGFloat = 0

    /// How much the card's shadow darkens the page `d` points out from a straight edge of the card, far from its
    /// corners: Core Animation spreads a shadow as a Gaussian of σ 0.94 × its radius at its full opacity, as Cra's own
    /// card measured on a 2x screen over the dim (at 0.4: 18, 14, 11, 7.8, 5.2, 3.1 % at 0.5 to 5.5 pt).
    public static func shadowDarkness(outside d: Double) -> Double {
        let sigma = 0.94 * Double(shadowRadius)
        return Double(shadowOpacity) * 0.5 * erfc((d + Double(shadowDrop)) / (sigma * 2.0.squareRoot()))
    }
    public static let barHeight: CGFloat = 32
    public static let buttonSize = CGSize(width: 34, height: 33)
    public static let buttonGap: CGFloat = 13
    public static let buttonTop: CGFloat = 7
    public static let buttonPitch: CGFloat = 43.5
    public static let buttonCount = 3
    /// The page under a Peek fades to this. Arc 1.177's binary (`Arc.WindowContentViewController`, read statically,
    /// #1826) sets 0.3; the 0.28 measured from Arc 1.171's pixels (233/240/254 → 178/172/151) was a rounding away.
    public static let pageAlpha: CGFloat = 0.3
    /// The page card under a Peek also draws back, this far in on every side whatever the window's size, unless pages
    /// fill the window edge to edge (no card to draw back) (PR #221). Arc 1.177 scales its page card
    /// (`viewWithScrimInset`) about its centre by 1 − 18 / its width across and 1 − 18 / its height down (#1826); Cra's
    /// 0.985 both ways put it 10 pt in at the sides and 5.5 pt at the top and bottom of a 1381 × 736 pt page.
    public static let pageInset: CGFloat = 9
    /// It draws back on the spring Arc's Peek card closes on and comes back on the one the card opens on, the card's
    /// springs used the other way round, the fade on the same springs (Arc 1.177's binary, #1826). They reach 95 % in
    /// 143 ms and 147 ms; Cra's ease-out cubic ran 0.18 s and 0.2 s.
    public static let backdropSpring = PeekControlLook.Spring(response: 0.225, dampingFraction: 0.895)
    public static let backdropReturnSpring = PeekControlLook.Spring(response: 0.245, dampingFraction: 0.865)

    /// Arc's Peek is a card inside the browser window, so the window's own resize band beats the click
    /// that closes it. Arc 1.172.1 (offline Arc, HID clicks on a 1100 × 760 pt window, 6 Nov 2026, PR
    /// #222): a click 1–3 pt inside the right or bottom edge (1–2 at the top) keeps the Peek and a drag
    /// from there resizes the window, the card following; 4 pt in (3 at the top), a click closes it.
    public static let dismissInset: CGFloat = 3

    /// The part of a browser window (`window`, its frame) where a click closes the Peek over it: all
    /// of it right of the sidebar (`contentMinX` in from the window's left edge, 0 with the sidebar
    /// hidden), or left of one on the right (`contentMaxX`, #464), but the band along its edges that
    /// macOS keeps for resizing.
    ///
    /// The sidebar stays the sidebar under a Peek. Arc 1.172.1 (offline Arc, HID clicks, 8 Nov 2026,
    /// GitHub #242): a click on another tab's row opens that tab and the Peek waits on its own tab,
    /// the page behind it alive and where it was scrolled; clicks 1–6 pt into the sidebar kept the
    /// Peek (6 Nov). Only the page area closes it.
    public static func dismissArea(covering window: CGRect, contentMinX: CGFloat = 0, contentMaxX: CGFloat? = nil) -> CGRect {
        let inside = window.insetBy(dx: dismissInset, dy: dismissInset)
        let left = max(inside.minX, window.minX + contentMinX)
        let right = min(inside.maxX, window.minX + (contentMaxX ?? window.width))
        return CGRect(x: left, y: inside.minY, width: max(0, right - left), height: inside.height)
    }

    public struct Backdrop: Sendable, Equatable {
        public let alpha: CGFloat
        /// How far in the card draws on every side, in points; 0 keeps it whole.
        public let inset: CGFloat
        public init(alpha: CGFloat, inset: CGFloat) { (self.alpha, self.inset) = (alpha, inset) }

        /// Its scale across and down for a card of `size`: `inset` in on every side, as Arc's 1 − 18 / width and
        /// 1 − 18 / height. Whole for a card too small to draw back.
        public func scale(of size: CGSize) -> CGSize {
            guard inset > 0, size.width > 4 * inset, size.height > 4 * inset else { return CGSize(width: 1, height: 1) }
            return CGSize(width: 1 - 2 * inset / size.width, height: 1 - 2 * inset / size.height)
        }
    }

    /// How the page behind looks with a Peek over it (`veiled`) or without.
    public static func backdrop(veiled: Bool, edgeToEdge: Bool) -> Backdrop {
        .init(alpha: veiled ? pageAlpha : 1, inset: veiled && !edgeToEdge ? pageInset : 0)
    }

    /// Reduce Motion on: the card fades in and out where it is, neither out of its link nor back into it, the page behind
    /// changes its size at once as it fades, and Expand doesn't bounce. Arc's motion otherwise.
    public static func stillMoment(card: CGRect, column: CGRect? = nil, shown: Double) -> Moment {
        Moment(frame: card, sourceOpacity: 1 - shown, buttonsOpacity: shown, column: column)
    }

    /// The spring the page behind moves on: drawing back (`veiled`), or coming back whole.
    public static func backdropSpring(veiled: Bool) -> PeekControlLook.Spring { veiled ? backdropSpring : backdropReturnSpring }

    /// A sublayer transform (applied about the layer's anchor) that scales by `scale` across and down around
    /// `center`, both in the layer's own coordinates.
    public static func backdropTransform(scale: CGSize, around center: CGPoint, anchor: CGPoint) -> CGAffineTransform {
        CGAffineTransform(a: scale.width, b: 0, c: 0, d: scale.height,
                          tx: (center.x - anchor.x) * (1 - scale.width), ty: (center.y - anchor.y) * (1 - scale.height))
    }

    /// The same scale both ways.
    public static func backdropTransform(scale: CGFloat, around center: CGPoint, anchor: CGPoint) -> CGAffineTransform {
        backdropTransform(scale: CGSize(width: scale, height: scale), around: center, anchor: anchor)
    }
    /// Arc's open: the picture of the link fades out on an ease-out over 0.075 s (0.40, 0.21, 0.065 a frame apart, at
    /// 60 fps). The card goes from the link to its place on Arc's own spring (its binary, #1757), so every Peek ends with
    /// the same small bounce: 0.44 % of the way past its place at 0.24 s, then back (#2363, and giladgd's recording: 658
    /// for a 656 pt card). The frame's centre and width lead, its height is `openHeightLag` behind (Arc: 47.9 % when
    /// the width is at 60.3 %). At `openMotionDuration` less than half a point a side is left of the bounce, and it
    /// is in its place. The page fades to `pageAlpha` on `backdropSpring`. The buttons fade in once the picture is gone.
    public static let openFadeDuration: Double = 0.075
    public static let openSpring = backdropReturnSpring
    public static let openHeightLag: Double = 0.014
    public static let openMotionDuration: Double = 0.37
    public static let openButtonsDelay: Double = 0.075
    public static let openButtonsDuration: Double = 0.06
    /// Arc's close: the frame goes back to the link in 0.16 s (near linear, width and height
    /// together; 0.12 s when the link was the whole area, a much shorter way), the link picture
    /// fading back in from 0.07 s for 0.09 s, the buttons gone in 0.05 s, while the page comes
    /// back on `backdropReturnSpring`.
    public static let closeScaleDuration: Double = 0.16
    public static let closeToAreaDuration: Double = 0.12
    public static let closeFadeDelay: Double = 0.07
    public static let closeFadeDuration: Double = 0.09
    public static let closeButtonsDuration: Double = 0.05
    /// Expand (#1827): the page lands in its card at once, and the card swells to 101.4 % and settles back,
    /// Arc's slight bounce: 0.24 s, the peak at 0.11 s (giladgd's Arc 1.177 recording at 44 fps, 16 Dec 2026: both
    /// expands grow 9 to 11 px past each side of a 1,403 px card, at 0.09 and 0.14 s, settled by 0.23 and 0.25 s).
    public static let expandPopScale: Double = 1.014
    public static let expandPopDuration: Double = 0.24
    public static let expandPopPeak: Double = 0.11
    /// The card's scale `t` seconds into Expand's bounce: out to the peak easing out, back easing in and out.
    public static func expandPop(at t: Double) -> Double {
        let swell = expandPopScale - 1
        guard t > 0, t < expandPopDuration else { return 1 }
        if t <= expandPopPeak {
            let x = t / expandPopPeak
            return 1 + swell * (1 - (1 - x) * (1 - x))
        }
        let x = (t - expandPopPeak) / (expandPopDuration - expandPopPeak)
        return 1 + swell * (1 - x * x * (3 - 2 * x))
    }
    /// How long the whole open runs.
    public static var openDuration: Double {
        max(openMotionDuration, openButtonsDelay + openButtonsDuration)
    }
    public static func openDuration(reduceMotion: Bool) -> Double { reduceMotion ? Design.Motion.fade : openDuration }

    /// A CSS-style cubic Bézier timing curve from (0, 0) to (1, 1).
    public struct Curve: Sendable, Equatable {
        public let x1, y1, x2, y2: Double
        public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) { (self.x1, self.y1, self.x2, self.y2) = (x1, y1, x2, y2) }

        public static let easeOut = Curve(0, 0, 0.58, 1)
        public static let easeOutCubic = Curve(0.215, 0.61, 0.355, 1)
        /// Arc's near-linear way back.
        public static let close = Curve(0.25, 0.25, 0.5, 1)

        /// Progress at `u` (time, 0…1, clamped).
        public func callAsFunction(_ u: Double) -> Double {
            let u = min(max(u, 0), 1)
            if u == 0 || u == 1 { return u }
            func bez(_ t: Double, _ a: Double, _ b: Double) -> Double { 3 * a * t * (1 - t) * (1 - t) + 3 * b * t * t * (1 - t) + t * t * t }
            // Bisection: x(t) rises monotonically for control x's in 0…1.
            var lo = 0.0, hi = 1.0, t = u
            for _ in 0..<40 {
                t = (lo + hi) / 2
                if bez(t, x1, x2) < u { lo = t } else { hi = t }
            }
            return bez(t, y1, y2)
        }
    }

    /// `curve` run over `duration` from `delay`, at time `t`.
    static func progress(_ t: Double, delay: Double, duration: Double, _ curve: Curve) -> Double {
        duration > 0 ? curve((t - delay) / duration) : (t >= delay ? 1 : 0)
    }

    /// Between `source` and `card`: the centre and width `p` of the way, the height `q`.
    public static func frame(from source: CGRect, to card: CGRect, p: Double, q: Double) -> CGRect {
        let p = CGFloat(p), q = CGFloat(q)
        let cx = source.midX + (card.midX - source.midX) * p, cy = source.midY + (card.midY - source.midY) * p
        let w = source.width + (card.width - source.width) * p, h = source.height + (card.height - source.height) * q
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    /// One moment of a Peek's motion: the card's frame, its crossfade with the source, the buttons' opacity, and
    /// where the buttons are when they don't ride the card's corner (a swipe moves them on their own, #944).
    public struct Moment: Equatable, Sendable {
        public var frame: CGRect
        public var sourceOpacity: Double
        public var cardOpacity: Double { 1 - sourceOpacity }
        public var buttonsOpacity: Double
        public var column: CGRect?
        public init(frame: CGRect, sourceOpacity: Double, buttonsOpacity: Double, column: CGRect? = nil) {
            (self.frame, self.sourceOpacity, self.buttonsOpacity, self.column) = (frame, sourceOpacity, buttonsOpacity, column)
        }
    }

    /// The open, `t` seconds in, growing from `source` (the link) to `card`.
    public static func opening(from source: CGRect, to card: CGRect, at t: Double, reduceMotion: Bool = false) -> Moment {
        if reduceMotion { return stillMoment(card: card, shown: progress(t, delay: 0, duration: Design.Motion.fade, .easeOut)) }
        let landed = t >= openMotionDuration
        let p = landed ? 1 : openSpring.progress(at: t)
        let q = landed ? 1 : openSpring.progress(at: t - openHeightLag)
        return Moment(frame: frame(from: source, to: card, p: p, q: q),
                      sourceOpacity: 1 - progress(t, delay: 0, duration: openFadeDuration, .easeOut),
                      buttonsOpacity: progress(t, delay: openButtonsDelay, duration: openButtonsDuration, .easeOut))
    }

    /// The close, `t` seconds in, from `card` back into `source`.
    public static func closing(from card: CGRect, to source: CGRect, at t: Double, duration: Double = closeScaleDuration) -> Moment {
        let p = progress(t, delay: 0, duration: duration, .close)
        return Moment(frame: frame(from: card, to: source, p: p, q: p),
                      sourceOpacity: progress(t, delay: closeFadeDelay, duration: closeFadeDuration, .easeOut),
                      buttonsOpacity: 1 - progress(t, delay: 0, duration: closeButtonsDuration, .easeOut))
    }

    public static let originTravelDuration: Double = 0.22
    public static let originCloseDuration: Double = 0.27

    /// Ease away from the held card and into the opening rect. Keep the card visible until
    /// it reaches that rect; only then hand its pixels back to the real link underneath.
    public static func closingToOrigin(from held: Moment, to source: CGRect, at t: Double) -> Moment {
        let u = min(max(t / originTravelDuration, 0), 1)
        let travel = u * u * (3 - 2 * u)
        return Moment(frame: u == 1 ? source : frame(from: held.frame, to: source, p: travel, q: travel),
                      sourceOpacity: progress(t, delay: originTravelDuration, duration: originCloseDuration - originTravelDuration, .easeOut),
                      buttonsOpacity: held.buttonsOpacity * (1 - progress(t, delay: 0, duration: closeButtonsDuration, .easeOut)),
                      column: held.column)
    }

    /// How long the whole close runs.
    public static func closeDuration(scale: Double = closeScaleDuration) -> Double { max(scale, closeFadeDelay + closeFadeDuration) }

    /// The page's picture inside `frame` (in the frame's own coordinates, y up): Arc scales it by the
    /// frame's width against the card's and pins it to the frame's top-left; the frame clips the rest.
    public static func content(in frame: CGRect, card: CGRect) -> CGRect {
        let s = card.width > 0 ? frame.width / card.width : 1
        return CGRect(x: 0, y: frame.height - card.height * s, width: card.width * s, height: card.height * s)
    }

    /// The button column beside `frame`: scaled like the page, its top `buttonTop` under the frame's
    /// top and its left edge `buttonGap` (scaled) right of the frame, as in Arc.
    public static func column(_ column: CGRect, card: CGRect, frame: CGRect) -> CGRect {
        let s = card.width > 0 ? frame.width / card.width : 1
        let w = column.width * s, h = column.height * s
        let top = frame.maxY - (card.maxY - column.maxY)
        return CGRect(x: frame.maxX + (column.minX - card.maxX) * s, y: top - h, width: w, height: h)
    }

    /// Where a link is (`fraction` of the page's view, y down, as a page script measures it) in
    /// the view `page` (y up), kept on the page; nil when it isn't there.
    public static func source(fraction: CGRect, in page: CGRect) -> CGRect? {
        guard fraction.width > 0, fraction.height > 0, fraction.minX.isFinite, fraction.minY.isFinite,
              fraction.width.isFinite, fraction.height.isFinite else { return nil }
        let r = CGRect(x: page.minX + fraction.minX * page.width, y: page.maxY - fraction.maxY * page.height,
                       width: fraction.width * page.width, height: fraction.height * page.height).intersection(page)
        return r.isNull || r.width < 1 || r.height < 1 ? nil : r
    }

    /// The fraction of the page's view `rect` covers (y down, as a page script measures it): the inverse of
    /// `source(fraction:in:)`, for asking the page about a place in it again (#682).
    public static func fraction(of rect: CGRect, in page: CGRect) -> CGRect? {
        guard page.width > 0, page.height > 0 else { return nil }
        return CGRect(x: (rect.minX - page.minX) / page.width, y: (page.maxY - rect.maxY) / page.height,
                      width: rect.width / page.width, height: rect.height / page.height)
    }

    /// Where a Peek grows from and closes back into: the link the page found, or the place it was
    /// clicked when the page couldn't say which link that was (GitHub #359).
    public enum Origin: Equatable, Sendable {
        case link(CGRect)
        case click(CGRect)
        public var rect: CGRect {
            switch self { case .link(let r), .click(let r): r }
        }
    }

    /// The square a Peek grows from at the click when its link can't be found: about a line of link text.
    public static let clickSourceSize = CGSize(width: 20, height: 20)
    /// How recent a mouse-down must be for the pointer to be where the Peek's link was clicked.
    public static let clickRecency: Double = 1

    /// Where a Peek grows from (all in window coordinates; `page` is the page's view): the `link` the
    /// page found; else, when a mouse button went down less than `clickRecency` ago
    /// (`sinceMouseDown`, seconds) with the `pointer` on the page, a `clickSourceSize` square there,
    /// kept on the page; else nil, the whole area. The page can miss a link the user clicked: one in
    /// a closed shadow root or another site's frame, or a page too busy to answer in time
    /// (`PeekSource.wait`). Without a click (Return on an unfocused link, a script's window.open)
    /// the pointer is only where it rests.
    public static func origin(link: CGRect?, pointer: CGPoint?, sinceMouseDown: Double, page: CGRect) -> Origin? {
        if let link { return .link(link) }
        guard let pointer, sinceMouseDown < clickRecency, page.contains(pointer),
              page.width >= clickSourceSize.width, page.height >= clickSourceSize.height else { return nil }
        let w = clickSourceSize.width, h = clickSourceSize.height
        let x = min(max(pointer.x - w / 2, page.minX), page.maxX - w)
        let y = min(max(pointer.y - h / 2, page.minY), page.maxY - h)
        return .click(CGRect(x: x, y: y, width: w, height: h))
    }

    /// Where a Peek that ⇧⌘T brings back grows from: a `clickSourceSize` square at the `pointer`, wherever it
    /// rests in the window (`bounds`, the window's own coordinates, as `pointer`), kept inside it; nil, the whole
    /// area, with the pointer outside the window. Never a link: the key brought it back, not a click, and a link
    /// that happens to be under the pointer isn't where it came from. It closes back into the same square,
    /// shrinking (GitHub #944, giladgd on Arc: "the transition in which the Peek opens should start from the
    /// current position of the mouse pointer, and closing the peek should have the transition of it shrinking
    /// down").
    public static func reopenOrigin(pointer: CGPoint?, in bounds: CGRect) -> Origin? {
        guard let pointer, bounds.contains(pointer),
              bounds.width >= clickSourceSize.width, bounds.height >= clickSourceSize.height else { return nil }
        let w = clickSourceSize.width, h = clickSourceSize.height
        let x = min(max(pointer.x - w / 2, bounds.minX), bounds.maxX - w)
        let y = min(max(pointer.y - h / 2, bounds.minY), bounds.maxY - h)
        return .click(CGRect(x: x, y: y, width: w, height: h))
    }

    /// The page picture used when a Peek follows a swipe or closes. Chromium encodes it on Cra's main
    /// thread. A 5K PNG took ~110 ms; a JPEG took ~75 ms (#989). A `clip` would emulate the viewport
    /// and re-layout the live page, so capture the entire Peek page.
    public static let screenshotParams = #"{"format":"jpeg","quality":85,"optimizeForSpeed":true}"#

    /// The page script that finds the link a Peek opens from: the link under `pointer` (fractions
    /// of the view, y down; nil without one), else the focused one (Return on a link). Both are
    /// looked for inside open shadow roots, where sites built from web components keep their links
    /// (Reddit's posts, GitHub #359), and inside same-origin frames, where the top page sees only
    /// the frame (#1771); a frame of another origin can't be read, a frame that a CSS transform scales or turns
    /// can't be placed (`start`), and a click in either grows from the click (`origin`). Its answer is the
    /// link's rect in fractions of the visual
    /// viewport, or null. It keeps the link for `sourceAgainScript`. Runs in Cra's isolated world,
    /// where the page can't replace the DOM's functions.
    public static func sourceScript(pointer: CGPoint?) -> String {
        let x = pointer.map { "\(Double($0.x))" } ?? "NaN", y = pointer.map { "\(Double($0.y))" } ?? "NaN"
        return """
        (() => {
          const vv = visualViewport;
          \(frameStartJS)
          \(deepJS)
          const px = \(x) * vv.width + vv.offsetLeft, py = \(y) * vv.height + vv.offsetTop;
          let a = isFinite(px) ? link(deep((r, x, y) => r.elementFromPoint(px - x, py - y))) : null;
          if (!a) a = link(deep(r => r.activeElement));
          window.__craPeekSource = a || null;
          window.__craPeekHref = a ? a.href : null;
          return a ? \(sourceRectJS) : null;
        })()
        """
    }

    /// The same link's rect again as the Peek closes (it may have moved), or null when it's gone. A page that
    /// re-renders while the Peek is open (X's timeline, #682) swaps the link's element for a new one; then a link
    /// to the same address at the place the Peek grew from (`near`, fractions of the view, y down) stands in for
    /// it, else the nearest link to that address on the page. Both are looked for in the frames `sourceScript`
    /// looks in, too (#1771).
    public static func sourceAgainScript(near: CGRect?) -> String {
        let x = near.map { "\(Double($0.midX))" } ?? "NaN", y = near.map { "\(Double($0.midY))" } ?? "NaN"
        return """
        (() => {
          const vv = visualViewport;
          \(frameStartJS)
          let a = window.__craPeekSource;
          if (!(a && a.isConnected)) {
            a = null;
            const href = window.__craPeekHref;
            if (href) {
              \(deepJS)
              const px = \(x) * vv.width + vv.offsetLeft, py = \(y) * vv.height + vv.offsetTop;
              const here = isFinite(px) ? link(deep((r, x, y) => r.elementFromPoint(px - x, py - y))) : null;
              if (here && here.href === href) a = here;
              else {
                let best = Infinity;
                const pages = (doc, x, y) => [[doc, x, y], ...[...doc.querySelectorAll('iframe, frame')].flatMap(f => {
                  const s = f.contentDocument && start(f); return s ? pages(f.contentDocument, x + s[0], y + s[1]) : []; })];
                for (const [doc, x, y] of pages(document, 0, 0)) for (const c of doc.querySelectorAll('a[href], area[href]')) {
                  if (c.href !== href) continue;
                  const r = c.getBoundingClientRect();
                  if (!r.width || !r.height) continue;
                  const d = isFinite(px) ? Math.hypot(x + r.left + r.width / 2 - px, y + r.top + r.height / 2 - py) : 0;
                  if (d < best) { best = d; a = c; }
                }
              }
              window.__craPeekSource = a;
            }
          }
          return a ? \(sourceRectJS) : null;
        })()
        """
    }

    /// What the page answered when a Peek closing asked where its link is now.
    public enum SourceAnswer: Equatable, Sendable {
        /// The link, here now (in the window's coordinates).
        case found(CGRect)
        /// No such link on the page any more: the script answered null.
        case gone
        /// No answer in time, or the script failed: nothing is known about the link.
        case noAnswer
    }

    /// Where a closing Peek goes back to.
    public enum CloseTarget: Equatable, Sendable {
        /// Into the link (or the place it grew from), with the link's picture.
        case link(CGRect)
        /// Out to the whole area, fading, without one.
        case area(CGRect)
    }

    /// How long a close runs. Arc's own close (above) takes 0.16 s into the link or out to the area; a close that carries
    /// on from a swipe eases from where the fingers left the card (`closingToOrigin`, #944). Every close into a link took
    /// that slower path for a while, 0.27 s with a slow start, and a Peek closed visibly later than Arc's (#1757).
    public static func closeDuration(to target: CloseTarget, swiped: Bool, reduceMotion: Bool = false) -> Double {
        if reduceMotion { return Design.Motion.fade }
        switch target {
        case .link where swiped: return originCloseDuration
        case .link: return closeDuration(scale: closeScaleDuration)
        case .area: return closeDuration(scale: closeToAreaDuration)
        }
    }

    /// The close, `t` seconds in, from `start` (the card, or where a swipe left it) to `target`.
    public static func closing(from start: Moment, to target: CloseTarget, swiped: Bool, at t: Double, reduceMotion: Bool = false) -> Moment {
        if reduceMotion {
            var moment = stillMoment(card: start.frame, column: start.column, shown: 1 - progress(t, delay: 0, duration: Design.Motion.fade, .easeOut))
            moment.buttonsOpacity *= start.buttonsOpacity
            return moment
        }
        var moment: Moment
        switch target {
        case .link(let rect) where swiped: return closingToOrigin(from: start, to: rect, at: t)
        case .link(let rect): moment = closing(from: start.frame, to: rect, at: t, duration: closeScaleDuration)
        case .area(let rect): moment = closing(from: start.frame, to: rect, at: t, duration: closeToAreaDuration)
        }
        moment.column = start.column
        return moment
    }

    /// Arc closes a Peek into the link it came from, where the page has it now, and out to the whole area only
    /// when the link is gone. A page that doesn't answer (late, or the script failed) leaves the link where it
    /// was at open (#682: a failed answer counted as gone).
    public static func closeTarget(_ answer: SourceAnswer, stored: CGRect, area: CGRect) -> CloseTarget {
        switch answer {
        case .found(let r): .link(r)
        case .gone: .area(area)
        case .noAnswer: .link(stored)
        }
    }

    /// `link(e)`: the link at `e` or around it, across open shadow roots; `deep(find)`: what `find(root, x, y)` gives
    /// in the top page, then inside each open shadow root and each frame `start` can place that it meets, with x, y where
    /// that root's page starts in the top page's view (#359, #1771).
    static let deepJS = """
        const up = e => e.parentElement || (e.parentNode && e.parentNode.host) || null;
        const link = e => { for (; e; e = up(e)) if (e.matches && e.matches('a[href], area[href]')) return e; return null; };
        const deep = find => { let x = 0, y = 0, e = find(document, x, y); for (;;) { let i = null;
          if (e && e.shadowRoot) i = find(e.shadowRoot, x, y);
          else if (e && e.contentDocument) { const s = start(e); if (!s) break; x += s[0]; y += s[1]; i = find(e.contentDocument, x, y); }
          if (!i || i === e) break; e = i; } return e; };
        """

    /// `start(frame)`: where a frame element's page starts in the view of the page that holds it, past its border and
    /// padding (#1771). Null when a CSS transform on the frame or a parent scales or turns it (its box is no longer its
    /// layout size): a point and a rect can't be moved into or out of that frame by adding, so the frame is looked at as
    /// one element, never a link, and a click there grows from the click (#359).
    static let frameStartJS = """
        const start = f => { const b = f.getBoundingClientRect(), s = getComputedStyle(f); \
        if (Math.abs(b.width - f.offsetWidth) > 1 || Math.abs(b.height - f.offsetHeight) > 1) return null; \
        return [b.left + f.clientLeft + parseFloat(s.paddingLeft), b.top + f.clientTop + parseFloat(s.paddingTop)]; };
        """

    /// The link `a`'s rect in fractions of the top page's visual viewport, or null in a frame that `start` can't place; a
    /// link in a frame is moved by where each frame around it starts (#1771).
    static let sourceRectJS = """
        (() => { const r = a.getBoundingClientRect(); let x = r.left, y = r.top; \
        for (let w = a.ownerDocument.defaultView; w && w.frameElement; w = w.parent) { const s = start(w.frameElement); if (!s) return null; x += s[0]; y += s[1]; } \
        return {x: (x - vv.offsetLeft) / vv.width, y: (y - vv.offsetTop) / vv.height, \
        width: r.width / vv.width, height: r.height / vv.height}; })()
        """

    /// The rect a source script answered with (fractions, y down), or nil.
    public static func fraction(fromScript result: [String: Any]) -> CGRect? {
        func number(_ v: Any?) -> CGFloat? { (v as? NSNumber).map { CGFloat($0.doubleValue) } }
        guard let x = number(result["x"]), let y = number(result["y"]),
              let w = number(result["width"]), let h = number(result["height"]) else { return nil }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// The area a Peek covers: right of the sidebar (`contentMinX`, window coordinates) to the
    /// window's right edge, its full height. A sidebar on the right ends it at `contentMaxX` (#464).
    public static func area(window: CGSize, contentMinX: CGFloat, contentMaxX: CGFloat? = nil) -> CGRect {
        let maxX = contentMaxX ?? window.width
        return CGRect(x: contentMinX, y: 0, width: max(0, maxX - contentMinX), height: window.height)
    }

    public static func card(in area: CGRect) -> CGRect {
        let w = (area.width * widthFraction).rounded()
        return CGRect(x: (area.midX - w / 2).rounded(), y: area.minY + verticalInset,
                      width: w, height: max(0, area.height - 2 * verticalInset))
    }

    /// The column's buttons, top first, beside `card`.
    public static func buttons(beside card: CGRect) -> [CGRect] {
        (0..<buttonCount).map { i in
            let top = card.maxY - buttonTop - CGFloat(i) * buttonPitch
            return CGRect(x: card.maxX + buttonGap, y: ((top - buttonSize.height) * 2).rounded() / 2,
                          width: buttonSize.width, height: buttonSize.height)
        }
    }

    /// The column itself: all the buttons in one frame.
    public static func column(beside card: CGRect) -> CGRect {
        buttons(beside: card).reduce(CGRect.null) { $0.union($1) }
    }
}
