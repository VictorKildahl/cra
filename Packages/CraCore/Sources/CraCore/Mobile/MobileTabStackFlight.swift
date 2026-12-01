import CoreGraphics
import Foundation

/// The tab button's two cards and the tab row, Cra's own (asked for on Nov 29; Arc Search's button just fades): the
/// row opened from the button, the two tabs the button previews fly out of its cards to their places in the row,
/// swooping up as the tab before comes out of the button when one closes by a swipe back. The row closed on a tab
/// that stays where it is in the row, those two fly back into the button, overshooting only a little. Closed on
/// another tab, which goes to the row's end (#647), the button has its new preview at once and rises into its place
/// from the screen's bottom edge as it fades in.
public enum MobileTabStackFlight {
    /// A card in flight: its frame unturned, its lean and its corners.
    public struct Pose: Equatable, Sendable {
        public var frame: CGRect
        public var angle: CGFloat
        public var cornerRadius: CGFloat

        public init(frame: CGRect, angle: CGFloat, cornerRadius: CGFloat) {
            self.frame = frame
            self.angle = angle
            self.cornerRadius = cornerRadius
        }

        /// `t` of the way from this pose to `other`, every part in a straight line.
        public func mixed(with other: Pose, by t: CGFloat) -> Pose {
            Pose(frame: CGRect(x: mix(frame.minX, other.frame.minX, t), y: mix(frame.minY, other.frame.minY, t),
                               width: mix(frame.width, other.frame.width, t), height: mix(frame.height, other.frame.height, t)),
                 angle: mix(angle, other.angle, t), cornerRadius: mix(cornerRadius, other.cornerRadius, t))
        }

        /// The same pose `dx` to the right.
        public func offset(dx: CGFloat) -> Pose {
            Pose(frame: frame.offsetBy(dx: dx, dy: 0), angle: angle, cornerRadius: cornerRadius)
        }
    }

    /// Out of the button on the tab's own swoop, overshoot and all (`MobilePageSwipe.tabCardOut`).
    public static let outSpring = MobilePageSwipe.tabCardOut
    /// Back into the button quicker than out, with a very small overshoot, about half the swoop's.
    public static let inSpring = MobileMotion.Spring(response: 0.26, dampingRatio: 0.88)

    /// How far a card is on `spring`, 0 to 1 (a little past 1 as it overshoots), `time` seconds after it set off, and
    /// whether it has come to rest.
    public static func progress(on spring: MobileMotion.Spring, after time: TimeInterval) -> (progress: CGFloat, done: Bool) {
        let state = spring.step(offset: -1, velocity: 0, after: max(0, time))
        return (CGFloat(1 + state.offset), abs(state.offset) < 0.001 && abs(state.velocity) < 0.01)
    }

    /// A card `progress` of the way out of the button's card `button` to its place in the row `card`: as the tab's
    /// card comes out when one closes (`MobilePageSwipe.arrivingCard`), it rises at once and moves sideways later (on
    /// the square of the progress), bowing `MobilePageSwipe.tabCardArc` to the left on the way, its lean letting go
    /// and its corners growing to the row's as it comes.
    public static func outOfButton(progress: CGFloat, from button: Pose, to card: Pose) -> Pose {
        let p = max(0, progress), q = min(1, p)
        let x = mix(button.frame.midX, card.frame.midX, p * p) - MobilePageSwipe.tabCardArc * sin(.pi * q)
        return pose(center: CGPoint(x: x, y: mix(button.frame.midY, card.frame.midY, p)), p: p, q: q, from: button, to: card)
    }

    /// A card `progress` of the way from its place in the row `card` back into the button's card `button`: the swoop
    /// out played backwards, sideways first and then down, bowing to the left, a little past the button's card as it
    /// overshoots and back.
    public static func intoButton(progress: CGFloat, from card: Pose, to button: Pose) -> Pose {
        let p = max(0, progress), q = min(1, p)
        // Sideways on the reverse of the swoop's square, and on past the card as the spring overshoots.
        let side = 1 - (1 - q) * (1 - q) + (p - q)
        let x = mix(card.frame.midX, button.frame.midX, side) - MobilePageSwipe.tabCardArc * sin(.pi * q)
        return pose(center: CGPoint(x: x, y: mix(card.frame.midY, button.frame.midY, p)), p: p, q: q, from: card, to: button)
    }

    /// Where a card's picture `image` big goes in its card `bounds`, `rowShare` of the way from the button's card to the
    /// row's: the button fills its little card from the middle, the row from the top-left
    /// (`MobileTabCarousel.pictureFrame`), at the same size, so the picture slides from one to the other on the way
    /// and lands as the card it lands in shows it, with no jump.
    public static func pictureFrame(image: CGSize, in bounds: CGRect, rowShare: CGFloat) -> CGRect {
        let row = MobileTabCarousel.pictureFrame(image: image, in: bounds)
        let middle = CGPoint(x: bounds.midX - row.width / 2, y: bounds.midY - row.height / 2)
        let share = min(1, max(0, rowShare))
        return CGRect(origin: CGPoint(x: mix(middle.x, row.minX, share), y: mix(middle.y, row.minY, share)), size: row.size)
    }

    /// Where a part of the row card's header, its favicon or its title, goes over a card `size` big in flight, the
    /// row card `card` with the part at `part` (both on screen): the same place over the card's top-left, scaled with
    /// the card, in the card's own coordinates, so it leans with it.
    public static func headerFrame(_ part: CGRect, rowCard card: CGRect, size: CGSize) -> CGRect {
        let scale = size.width / max(1, card.width)
        return CGRect(x: (part.minX - card.minX) * scale, y: (part.minY - card.minY) * scale,
                      width: part.width * scale, height: part.height * scale)
    }

    /// What the tab button does as the row closes, growing a tab into the page.
    public enum Close: Equatable, Sendable {
        /// The tabs it previews fly into it from their cards in the row (`intoButton`).
        case cardsFlyIn
        /// It shows its new preview at once and rises from the screen's bottom edge as it fades in (`buttonRise`).
        case buttonRises
    }

    /// The grown tab stays where it is in the row, the newest picked again or the page the row opened on: the cards
    /// the button will preview are the row's, there to fly in. Picked from further back, it goes to the row's end and
    /// the button previews tabs whose cards are not where they were.
    public static func close(grownTabMoves: Bool) -> Close { grownTabMoves ? .buttonRises : .cardsFlyIn }

    /// How far below its place the button starts as it rises, its centre `buttonCenterY` and `buttonHeight` tall on a
    /// screen `screenHeight` tall: just out of sight under the screen's bottom edge.
    public static func buttonRise(buttonCenterY: CGFloat, buttonHeight: CGFloat, screenHeight: CGFloat) -> CGFloat {
        max(0, screenHeight - buttonCenterY + buttonHeight / 2)
    }

    /// How a tab comes to a card of the tab button when the tabs it previews change (asked for on Nov 29): the tab
    /// to the page's left in front (0), the one before it behind (1).
    public enum Arrival: Equatable, Sendable {
        /// It was in this card already.
        case stays
        /// It was in the button's other card, `from`: it moves from there to this one.
        case moves(from: Int)
        /// It was the tab before the back card's, out of sight: it comes into the back card from the left.
        case fromLeft
        /// Anything else: it is there at once.
        case appears

        /// Whether the card moves to get there, rather than being there already or at once.
        public var isAnimated: Bool {
            switch self {
            case .moves, .fromLeft: true
            case .stays, .appears: false
            }
        }
    }

    /// How `tab` comes to the button's card `index`, the button having previewed `before`, front first.
    public static func arrival(of tab: UUID, at index: Int, before: [UUID]) -> Arrival {
        if before.indices.contains(index), before[index] == tab { return .stays }
        if let from = before.prefix(2).firstIndex(of: tab) { return .moves(from: from) }
        return index == 1 ? .fromLeft : .appears
    }

    /// The button's cards change places on this: a quick spring with a little give.
    public static let shuffleSpring = MobileMotion.Spring(response: 0.32, dampingRatio: 0.82)
    /// How far left of the back card a tab coming into it from the left starts.
    public static let fromLeftOffset: CGFloat = 18

    private static func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    private static func pose(center: CGPoint, p: CGFloat, q: CGFloat, from a: Pose, to b: Pose) -> Pose {
        let size = CGSize(width: mix(a.frame.width, b.frame.width, p), height: mix(a.frame.height, b.frame.height, p))
        return Pose(frame: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
                    angle: mix(a.angle, b.angle, q), cornerRadius: mix(a.cornerRadius, b.cornerRadius, q))
    }
}
