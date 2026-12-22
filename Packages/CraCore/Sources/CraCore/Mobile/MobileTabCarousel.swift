import CoreGraphics
import Foundation

/// The iPhone app's tab switcher: a row of page cards, the newest on the right and on top. The
/// card in focus sits left of centre, the next one overlaps its right edge, and older ones tuck
/// behind its left edge, a little smaller and dimmed. Measured from Arc Search on an iPhone 15 Pro
/// (393 × 852 pt): cards 273 × 555 pt centred 438.5 pt down, left edges at 10, 83 and 304 pt.
/// The first and the last card have no neighbour on one side and rest in the middle of the
/// screen instead (`endCentring`; Arc Search 1.50 on a 390 pt iPhone, 25 and 26 Nov 2026: 58 pt
/// in, where a card between them rests 83 pt in).
public enum MobileTabCarousel {
    /// A card is the page at this scale.
    public static let cardScale: CGFloat = 0.694
    public static let cornerRadius: CGFloat = 17
    /// The favicon and title sit this far above a card.
    public static let headerGap: CGFloat = 8.5
    /// Under a private tab's title in the row, smaller and muted, fading with it.
    public static let incognitoSubtitle = L10n.tr("Incognito tab")
    /// How far a titled private tab's title goes up so it and its subtitle sit, together, on the favicon's middle.
    public static let subtitleLift: CGFloat = 7.5
    public static let headerIconSide: CGFloat = 18
    /// The header starts this far in from the card's left edge.
    public static let headerInset: CGFloat = 18
    /// How dark a card behind the one in focus gets.
    public static let maximumDim: CGFloat = 0.16

    public struct Placement: Equatable {
        /// The card's frame before `scale`, which is applied about its centre.
        public var frame: CGRect
        public var scale: CGFloat
        public var dim: CGFloat
    }

    public static func cardSize(in screen: CGSize) -> CGSize {
        CGSize(width: (screen.width * cardScale).rounded(), height: (screen.height * 0.6517).rounded())
    }

    /// Top-left like Arc Search and Safari, so a picture of another shape keeps the page's heading.
    public static func pictureFrame(image: CGSize, in area: CGRect) -> CGRect {
        guard image.width > 0, image.height > 0 else { return area }
        let scale = max(area.width / image.width, area.height / image.height)
        return CGRect(origin: area.origin, size: CGSize(width: image.width * scale, height: image.height * scale))
    }

    /// `rect` on screen, in the coordinates of the container placed by `livePage`: where its mask
    /// goes for the container to show only the card.
    public static func containerRect(_ rect: CGRect, placed: (center: CGPoint, scale: CGFloat), screen: CGSize) -> CGRect {
        let scale = max(placed.scale, 0.001)
        return CGRect(x: screen.width / 2 + (rect.minX - placed.center.x) / scale,
                      y: screen.height / 2 + (rect.minY - placed.center.y) / scale,
                      width: rect.width / scale, height: rect.height / scale)
    }

    /// What a card picked from the row grows into the screen with.
    public enum Growth: Equatable, Sendable {
        /// Its picture alone: Browse for Me's loading covers the page, or would once it starts,
        /// and it is not in the card.
        case picture
        /// The live page, under its picture only for WebKit's first frames back in the window
        /// (`pictureFade`): a page in memory, already showing.
        case live
        /// The live page under its picture, which fades out as the card grows: a page made only
        /// now, or with nothing loaded yet, may be blank for a moment under it.
        case liveUnderPicture
    }

    public static func growth(pageInMemory: Bool, hasAddress: Bool, covered: Bool) -> Growth {
        if covered { return .picture }
        return pageInMemory && hasAddress ? .live : .liveUnderPicture
    }

    /// How long the card's picture takes to fade off the live page growing under it, on its own
    /// clock and eased in, not with the card's spring, which covers a third of its way in the
    /// first 50 ms and would show the page bare at once. A page already showing only needs
    /// WebKit's first frames back in the window covered: it is the same picture. A page that may
    /// still be blank keeps it for `loadingFade`, slowly enough that the page loading under it
    /// doesn't flicker through, but quickly: it may be gone before the card lands.
    public static func pictureFade(_ growth: Growth, handOver: TimeInterval) -> TimeInterval {
        switch growth {
        case .picture: 0
        case .live: min(liveCover, handOver)
        case .liveUnderPicture: loadingFade
        }
    }

    /// How long the bar's slab takes to come in as a picked card grows: 0.1 s, so the bar is
    /// there almost at once, well before the card lands, and never after it (`handOver`).
    public static func slabFade(handOver: TimeInterval) -> TimeInterval { min(0.1, handOver) }

    /// The picture over a page loading under it leaves over this long.
    public static let loadingFade: TimeInterval = 0.3

    /// WebKit draws a page put back in the window a frame or two later; the picture covers that.
    public static let liveCover: TimeInterval = 0.12

    /// When a picked card is on its page to under half a point, so the page is handed back and
    /// takes touches then, not once UIKit's spring has settled to its own far finer tolerance.
    /// `travel` is the most any edge of the card moves, in points.
    public static func handOverTime(spring: MobileMotion.Spring, travel: CGFloat) -> TimeInterval {
        spring.time(toWithin: 0.5 / Double(max(travel, 0.5)))
    }

    /// Where the live page's container goes in a card so its page view sits exactly where the
    /// page's picture would (`pictureFrame`): the container, `screen`-sized, scaled by `scale`
    /// about its centre, which goes to `center`. `page` is the page view's frame in the container,
    /// the shape the picture is taken in.
    public static func livePage(page: CGRect, screen: CGSize, area: CGRect) -> (center: CGPoint, scale: CGFloat) {
        let shown = pictureFrame(image: page.size, in: area)
        let scale = shown.width / max(1, page.width)
        return (CGPoint(x: shown.minX + (screen.width / 2 - page.minX) * scale,
                        y: shown.minY + (screen.height / 2 - page.minY) * scale), scale)
    }

    /// Where a card sits when it is `relative` cards right of the one in focus (negative: left of
    /// it; fractions while the row is being dragged). `alone`: the only tab, which Arc Search puts in the
    /// middle of the screen (#816); a card with neighbours sits left of centre. `centring` is the
    /// row's `endCentring`. `page`: the page's size on a wide screen (the open Duo), whose cards take its shape (#1926);
    /// nil keeps Arc Search's phone card.
    public static func placement(relative: CGFloat, in screen: CGSize, sideInsets: (left: CGFloat, right: CGFloat) = (0, 0),
                                 alone: Bool = false, centring: CGFloat = 0, page: CGSize? = nil) -> Placement {
        let width = screen.width - sideInsets.left - sideInsets.right
        var size = cardSize(in: CGSize(width: width, height: screen.height))
        // The open Duo's row is the widest iPhone's (#866), but its page is a landscape or a broad upright one: a phone's
        // tall card didn't look like the page it stands for. It keeps the row's width and takes the page's shape.
        if let page, page.width > 0, page.height > 0 {
            size.height = (size.width * page.height / page.width).rounded()
        }
        let middle = (width - size.width) / 2, leftOfCentre = width * 0.2112
        let focusLeft = sideInsets.left + (alone ? middle : leftOfCentre)
        let step = relative >= 0 ? pitch(in: screen, sideInsets: sideInsets) : width * 0.1858
        // At an end of the row the card in focus moves to the middle and the cards right of it
        // come along; the one behind it keeps its place at the left edge.
        let toMiddle = alone ? 0 : (middle - leftOfCentre) * centring * min(1, max(0, 1 + relative))
        let left = focusLeft + relative * step + toMiddle
        let top = screen.height * 0.5147 - size.height / 2
        let scale = relative >= 0 ? min(1.02, 1 + 0.0096 * relative) : max(0.9, 1 + 0.023 * relative)
        let dim = relative >= 0 ? 0 : min(maximumDim, -relative * maximumDim)
        return Placement(frame: CGRect(x: left, y: top, width: size.width, height: size.height), scale: scale, dim: dim)
    }

    /// How far the row at `position` is towards an end, where the card in focus rests in the
    /// middle of the screen: 1 on the first and the last card (and past them), 0 on every card
    /// between, and part of the way while the row moves from one to the other. With two cards
    /// both are ends, so it is 1 throughout. A lone card is `alone` instead.
    public static func endCentring(position: CGFloat, count: Int) -> CGFloat {
        guard count > 2 else { return count == 2 ? 1 : 0 }
        return min(1, max(0, 1 - position, position - CGFloat(count - 2)))
    }

    /// How far a drag moves the row by one card: the distance to the next card's place.
    public static func pitch(in screen: CGSize, sideInsets: (left: CGFloat, right: CGFloat) = (0, 0)) -> CGFloat {
        (screen.width - sideInsets.left - sideInsets.right) * 0.5626
    }

    /// The row's position while a finger drags it `translation` points from `start`: past either
    /// end it follows at a third of the speed.
    public static func position(start: CGFloat, translation: CGFloat, count: Int, in screen: CGSize, sideInsets: (left: CGFloat, right: CGFloat) = (0, 0)) -> CGFloat {
        let raw = start - translation / pitch(in: screen, sideInsets: sideInsets)
        let last = CGFloat(max(0, count - 1))
        if raw < 0 { return raw / 3 }
        if raw > last { return last + (raw - last) / 3 }
        return raw
    }

    /// Where a drag that catches the row at `position` starts from. Past either end the row is at
    /// a third of the way the finger went (`position(start:translation:)`), so a catch there
    /// starts from the whole way, or the row would jump towards the end under the finger.
    public static func dragStart(caughtAt position: CGFloat, count: Int) -> CGFloat {
        let last = CGFloat(max(0, count - 1))
        if position < 0 { return position * 3 }
        if position > last { return last + (position - last) * 3 }
        return position
    }

    /// How fast the row moves, in cards a second (positive: towards newer tabs), at `position`
    /// under a finger moving `velocity` points a second: a third as fast past either end.
    public static func velocity(_ velocity: CGFloat, at position: CGFloat, count: Int, in screen: CGSize, sideInsets: (left: CGFloat, right: CGFloat) = (0, 0)) -> CGFloat {
        let speed = -velocity / pitch(in: screen, sideInsets: sideInsets)
        return position < 0 || position > CGFloat(max(0, count - 1)) ? speed / 3 : speed
    }

    /// How far ahead a let-go is projected: where the row would coast to, slowing at
    /// UIScrollView's fast rate (10 a second).
    public static let flickProjection: CGFloat = 0.1

    /// The speed, in points a second, above which a flick coasts like a scroll view: just over
    /// the hardest flick in Pri's Arc Search recording (1,970 pt a second), which moved one card.
    public static let coastSpeed: CGFloat = 2000

    /// How far each point a second above `coastSpeed` carries the row: half a second, as a
    /// UIScrollView at its normal rate (0.998 a millisecond). In Arc Search a fast flick from a
    /// third of the way in carries 5–6 cards (#1218); with this one at 4,000 pt a second carries
    /// 1,200 pt, five and a half cards on a 393 pt iPhone.
    public static let coastProjection: CGFloat = 0.5

    /// How far, in points, the row coasts after a let-go at `speed` points a second.
    public static func flickReach(speed: CGFloat) -> CGFloat {
        let speed = abs(speed)
        return min(speed, coastSpeed) * flickProjection + max(0, speed - coastSpeed) * coastProjection
    }

    /// The card the row settles on when let go at `position` moving `velocity` points a second
    /// (negative: towards newer tabs), from a drag that began at `start`: the card nearest where
    /// it would coast to (`flickReach`), and after a flick at least the next card from where the
    /// drag began. In Pri's Arc Search recording (25 Nov 2026) every flick moved one card, the
    /// hardest let go 61 % of the way there at 1,970 pt a second; rounding a 0.18 s projection up
    /// sent it three. Faster flicks than that carry on like a scroll view (#1218).
    public static func restingIndex(position: CGFloat, velocity: CGFloat, start: CGFloat? = nil, count: Int, in screen: CGSize, sideInsets: (left: CGFloat, right: CGFloat) = (0, 0)) -> Int {
        guard count > 0 else { return 0 }
        let reach = flickReach(speed: velocity) * (velocity < 0 ? -1 : 1)
        var target = (position - reach / pitch(in: screen, sideInsets: sideInsets)).rounded()
        if abs(velocity) > 300 {
            let from = (start ?? position).rounded()
            target = velocity < 0 ? max(target, from + 1) : min(target, from - 1)
        }
        return Int(min(CGFloat(count - 1), max(0, target)))
    }

    /// How much of a card's title shows when it is `relative` cards right of the one in focus.
    /// Only the card in focus has its title, as in Arc Search (MacStories' v1.0 picture of the
    /// row): the cards behind it and in front of it show their favicon alone, so titles never run
    /// into each other (#816). A drag fades it out within half a card.
    public static func titleAlpha(relative: CGFloat) -> CGFloat {
        max(0, 1 - abs(relative) * 2)
    }

    /// The width of a card's title starting at `titleLeft`: it ends 16 pt before its own card's
    /// right edge, or before the left edge of the card in front of it (`nextCardLeft`), which
    /// would otherwise cover its end and put its favicon over the words (#816).
    public static func titleWidth(titleLeft: CGFloat, cardRight: CGFloat, nextCardLeft: CGFloat?) -> CGFloat {
        max(0, min(cardRight, nextCardLeft ?? cardRight) - titleEndGap - titleLeft)
    }

    /// The room left after a title.
    public static let titleEndGap: CGFloat = 16

    /// The row coming to rest on a card once let go, as Arc Search's does (Pri's recording, 25 Nov
    /// 2026, 60 fps): it carries on at the finger's speed and slows into the card's place without
    /// passing it, the way a scroll view decelerates onto a snap point. The distance left shrinks
    /// by the same share every frame, at a rate of the speed it was let go at over the distance
    /// it had left: 0.70 a frame after a hard flick, and never slower than 0.85 a frame
    /// (10 a second), Arc's rate for a gentle let-go. A coast of more than one card (#1218) keeps
    /// the finger's speed too, so its rate is only held to starting at 10 cards a second.
    /// Positions are in cards, as `placement`'s.
    public struct Settle: Equatable, Sendable {
        public static let slowestRate: CGFloat = 10

        public var from: CGFloat
        public var target: CGFloat
        /// How fast the distance left shrinks, per second.
        public var rate: CGFloat

        /// Let go at `from` moving `velocity` cards a second (positive: towards newer tabs).
        public init(from: CGFloat, velocity: CGFloat, target: CGFloat) {
            self.from = from
            self.target = target
            let distance = target - from
            rate = max(Self.slowestRate / max(1, abs(distance)), distance == 0 ? 0 : velocity / distance)
        }

        public func position(after time: Double) -> CGFloat {
            target - (target - from) * CGFloat(exp(-Double(rate) * time))
        }

        /// Cards a second, towards the target.
        public func velocity(after time: Double) -> CGFloat {
            rate * (target - position(after: time))
        }

        /// Within a two-thousandth of a card: under a fifth of a point.
        public func isDone(after time: Double) -> Bool {
            abs(position(after: time) - target) < 0.0005
        }
    }

    /// Whether a card dragged up by `translation` (negative: up) at `velocity` is thrown away: far enough, or flicked,
    /// and a flick of `flickAlone` or faster even before it has moved (UIKit can begin and end a quick pan in one batch
    /// of touches, translation 0).
    public static func closes(translation: CGFloat, velocity: CGFloat) -> Bool {
        translation < -120 || (translation < -30 && velocity < -700) || (translation <= 0 && velocity < -flickAlone)
    }

    /// The speed up, in points a second, that throws a card away by itself (a thumb's flick runs 2,000–4,000).
    public static let flickAlone: CGFloat = 2000

    /// How fast a thrown card leaves, in points a second, whatever the swipe's own speed: Arc Search
    /// launches a card let go slowly past `closes`' distance as fast as a flicked one. Measured in
    /// the reporter's Arc Search recording on #1218 (three throws, all let go nearly still: the card
    /// covers 156–203 px a frame at 1.76 px a point and 60 frames a second as it goes, then slows).
    public static let throwSpeed: CGFloat = 5400
    /// A thrown card stays opaque all the way off the top, as Arc Search's (#1218).
    public static let thrownCardFades = false

    /// How long a card thrown up takes to travel `travel` points off the top. It starts at
    /// `throwSpeed` and slows evenly to a stop at the end (`throwCurve`), so it covers the way in
    /// twice the time `throwSpeed` alone would take, as Arc Search's does: a card let go high up
    /// stops sooner. Until #1218's correction it left at the swipe's own speed, steady, never
    /// slower than 1,200 pt a second, so a card let go slowly crept off where Arc's shoots off.
    public static func throwDuration(travel: CGFloat) -> TimeInterval {
        TimeInterval(2 * max(travel, 0) / throwSpeed)
    }

    /// The timing curve of a thrown card's flight, as a cubic Bézier's two control points: with
    /// these the share of the way done after a share `t` of the time is `2t - t²`, so it leaves
    /// at twice the average speed (`throwSpeed`) and slows evenly to a stop.
    public static let throwCurve = (CGPoint(x: 1.0 / 3, y: 2.0 / 3), CGPoint(x: 2.0 / 3, y: 1))

    /// How far a card pulled down `translation` goes (for the feel of it: a pull down does
    /// nothing). It follows the finger at first, then less and less, on a rubber
    /// band that never lets it past `pullReach`.
    public static func pulled(translation: CGFloat) -> CGFloat {
        guard translation > 0 else { return 0 }
        return pullReach * (1 - 1 / (translation * pullGive / pullReach + 1))
    }

    /// How far a pulled card could go, however far the finger goes, and how much of the finger's
    /// way it follows as the pull starts.
    public static let pullReach: CGFloat = 220
    public static let pullGive: CGFloat = 0.7

    /// How far sideways a card `distance` places from one pulled down `pulled` moves away from it:
    /// its neighbours a quarter as far as it went down, the next ones a
    /// tenth, the rest not at all.
    public static func pullApart(pulled: CGFloat, distance: Int) -> CGFloat {
        switch abs(distance) {
        case 1: pulled * 0.25
        case 2: pulled * 0.1
        default: 0
        }
    }
}

/// The tab row's cards, oldest first, as cards are thrown out of it. A thrown card flies off
/// for a moment before the row closes its gap, and the next flick can come before it has gone.
/// So a flying card keeps its place in the row but no finger can take it again, and it leaves
/// by its id: a card thrown before it may land first and move it.
public struct MobileTabRow: Equatable, Sendable {
    /// Where the row goes once a card has left it.
    public struct Gap: Equatable, Sendable {
        /// The row's position straight away: a card gone from before it moves every later card
        /// one place, so it moves with them.
        public var position: CGFloat
        /// The card the row then settles on.
        public var settle: Int

        public init(position: CGFloat, settle: Int) {
            self.position = position
            self.settle = settle
        }
    }

    public private(set) var cards: [UUID]
    private var thrown: Set<UUID> = []

    public init(cards: [UUID]) { self.cards = cards }

    public func isThrown(_ id: UUID) -> Bool { thrown.contains(id) }

    /// Whether a finger can take the card: one in the row that isn't flying off.
    public func canTake(_ id: UUID) -> Bool { cards.contains(id) && !thrown.contains(id) }

    /// Throws the card out. False when a finger can't take it, so no card is thrown twice.
    @discardableResult
    public mutating func startThrow(_ id: UUID) -> Bool {
        guard canTake(id) else { return false }
        thrown.insert(id)
        return true
    }

    /// The thrown card has flown off and leaves the row, which is at `position`. A card gone
    /// from behind the focus leaves the focus on its card; the focused card hands it to the one
    /// after it, or to the one before when it was the newest. A row on its way to card
    /// `heading` after a flick still goes there, at its new place. Nil for a card not thrown.
    public mutating func finishThrow(_ id: UUID, position: CGFloat, heading: UUID? = nil) -> Gap? {
        guard thrown.remove(id) != nil, let index = cards.firstIndex(of: id) else { return nil }
        cards.remove(at: index)
        var position = position
        var target = position.rounded()
        if CGFloat(index) < target {
            target -= 1
            position -= 1
        }
        if let heading, let place = cards.firstIndex(of: heading) { target = CGFloat(place) }
        return Gap(position: position, settle: Int(min(max(0, target), CGFloat(max(0, cards.count - 1)))))
    }

    /// Where a row that was settling on card `id` goes once a card taken up from it is let go,
    /// the row at `position`: that card's place now, since a card thrown before it may have left
    /// meanwhile and moved it; the card nearest `position` if it has gone itself.
    public func resumeIndex(heading id: UUID, position: CGFloat) -> Int {
        if let index = cards.firstIndex(of: id) { return index }
        return Int(min(CGFloat(max(0, cards.count - 1)), max(0, position.rounded())))
    }
}
