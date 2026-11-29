import CoreGraphics
import CraCore
import Foundation
import Testing

/// The tab button's cards flying to the tab row and back (asked for on Nov 29).
struct MobileTabStackFlightTests {
    private let button = MobileTabStackFlight.Pose(frame: CGRect(x: 60, y: 850, width: 26.5, height: 30),
                                                   angle: MobileMotion.frontCardTilt, cornerRadius: 5)
    private let card = MobileTabStackFlight.Pose(frame: CGRect(x: 40, y: 200, width: 220, height: 470), angle: 0,
                                                 cornerRadius: 18)

    /// Out of the button, a card starts as the button's card and ends as its card in the row, rising at once and
    /// moving sideways later, bowed to the left on the way, as the tab's card swoops up when one closes.
    @Test func aCardOutOfTheButtonSwoopsUpToItsPlaceInTheRow() {
        #expect(MobileTabStackFlight.outOfButton(progress: 0, from: button, to: card) == button)
        let landed = MobileTabStackFlight.outOfButton(progress: 1, from: button, to: card)
        #expect(abs(landed.frame.midX - card.frame.midX) < 0.001 && abs(landed.frame.midY - card.frame.midY) < 0.001)
        #expect(landed.frame.size == card.frame.size && landed.angle == 0 && landed.cornerRadius == 18)
        let half = MobileTabStackFlight.outOfButton(progress: 0.5, from: button, to: card)
        // Half way up, a quarter of the way across, and further left by the arc.
        #expect(abs(half.frame.midY - (button.frame.midY + card.frame.midY) / 2) < 0.001)
        let quarterAcross = button.frame.midX + (card.frame.midX - button.frame.midX) / 4
        #expect(abs(half.frame.midX - (quarterAcross - MobilePageSwipe.tabCardArc)) < 0.001)
        #expect(abs(half.angle - MobileMotion.frontCardTilt / 2) < 0.001)
        // Overshooting, it goes on past its place and is back on it once the spring rests.
        #expect(MobileTabStackFlight.outOfButton(progress: 1.02, from: button, to: card).frame.midY < card.frame.midY)
    }

    /// Back into the button, the swoop runs backwards: sideways first, then down, and a little past the button's card.
    @Test func aCardIntoTheButtonGoesSidewaysFirstThenDown() {
        #expect(MobileTabStackFlight.intoButton(progress: 0, from: card, to: button) == card)
        let landed = MobileTabStackFlight.intoButton(progress: 1, from: card, to: button)
        #expect(abs(landed.frame.midX - button.frame.midX) < 0.001 && abs(landed.frame.midY - button.frame.midY) < 0.001)
        #expect(landed.angle == MobileMotion.frontCardTilt && landed.cornerRadius == 5)
        let half = MobileTabStackFlight.intoButton(progress: 0.5, from: card, to: button)
        let threeQuartersAcross = card.frame.midX + (button.frame.midX - card.frame.midX) * 0.75
        #expect(abs(half.frame.midX - (threeQuartersAcross - MobilePageSwipe.tabCardArc)) < 0.001)
        #expect(abs(half.frame.midY - (card.frame.midY + button.frame.midY) / 2) < 0.001)
        #expect(MobileTabStackFlight.intoButton(progress: 1.01, from: card, to: button).frame.midY > button.frame.midY)
    }

    /// Out on the swoop's own spring, overshoot and all; back in quicker, with a much smaller one; both come to rest.
    @Test func theCardsOvershootOutAndOnlyALittleBackIn() {
        #expect(MobileTabStackFlight.outSpring == MobilePageSwipe.tabCardOut)
        let out = MobileTabStackFlight.outSpring.overshoot, back = MobileTabStackFlight.inSpring.overshoot
        #expect(back > 0 && back < out * 0.6)
        #expect(MobileTabStackFlight.inSpring.response < MobileTabStackFlight.outSpring.response, "quicker back in")
        for spring in [MobileTabStackFlight.outSpring, MobileTabStackFlight.inSpring] {
            #expect(MobileTabStackFlight.progress(on: spring, after: 0) == (0, false))
            let peak = stride(from: 0.0, to: 2, by: 1 / 120).map { MobileTabStackFlight.progress(on: spring, after: $0).progress }.max() ?? 0
            #expect(peak > 1)
            let rest = MobileTabStackFlight.progress(on: spring, after: 3)
            #expect(rest.done && abs(rest.progress - 1) < 0.001)
        }
    }

    /// A card's picture is filled from the middle in the button and from the top-left in the row: in flight it slides
    /// from one to the other at the same size, so it lands where the card it lands in has it, with no jump.
    @Test func aCardsPictureSlidesFromTheButtonsMiddleToTheRowsTopLeft() {
        let bounds = CGRect(x: 0, y: 0, width: 30, height: 30), image = CGSize(width: 390, height: 780)
        let inButton = MobileTabStackFlight.pictureFrame(image: image, in: bounds, rowShare: 0)
        #expect(inButton.size == CGSize(width: 30, height: 60) && inButton.midY == bounds.midY && inButton.midX == bounds.midX)
        #expect(MobileTabStackFlight.pictureFrame(image: image, in: bounds, rowShare: 1)
            == MobileTabCarousel.pictureFrame(image: image, in: bounds))
        #expect(MobileTabStackFlight.pictureFrame(image: image, in: bounds, rowShare: 0.5).minY == -7.5)
    }

    /// The row card's favicon rides over the card's top-left in flight, scaled with it.
    @Test func theFaviconRidesOverTheCardScaledWithIt() {
        let icon = CGRect(x: 48, y: 170, width: 22, height: 22)
        #expect(MobileTabStackFlight.headerFrame(icon, rowCard: card.frame, size: card.frame.size)
            == CGRect(x: 8, y: -30, width: 22, height: 22))
        #expect(MobileTabStackFlight.headerFrame(icon, rowCard: card.frame, size: CGSize(width: 110, height: 235))
            == CGRect(x: 4, y: -15, width: 11, height: 11))
    }

    /// The row settles in as a wave from the right: the last card at once, the next two evenly after it, then each
    /// further left sooner after the one to its right, the ones off the screen with the furthest on it.
    @Test func theRowSettlesInAsAWaveFromTheRight() {
        #expect(MobileMotion.tabRowWaveDelay(fromRight: 0) == 0)
        #expect(abs(MobileMotion.tabRowWaveDelay(fromRight: 1) - MobileMotion.tabRowWaveStep) < 1e-9)
        let delays = (0...MobileMotion.tabRowWaveReach).map { MobileMotion.tabRowWaveDelay(fromRight: $0) }
        let gaps = zip(delays.dropFirst(), delays).map { $0 - $1 }
        #expect(gaps.allSatisfy { $0 > 0 })
        #expect(abs(gaps[1] - MobileMotion.tabRowWaveStep) < 1e-9, "the first two gaps the same")
        #expect(zip(gaps.dropFirst(2), gaps.dropFirst()).allSatisfy { $0 < $1 }, "each gap after shorter than the one before")
        #expect(gaps[3] < 0.005, "the fifth card from the right comes all but with the fourth")
        #expect(MobileMotion.tabRowWaveDelay(fromRight: 40) == MobileMotion.tabRowWaveDelay(fromRight: MobileMotion.tabRowWaveReach))
        // Opened from the tab button, the other cards rise from just under the screen's bottom edge.
        #expect(MobileMotion.tabRowRise(cardTop: 200, screenHeight: 932) == 756)
    }

    /// The button's preview changing with the page: a tab that goes from the front card to the back one, or back to
    /// front, moves between them; the tab before the back one's, out of sight until now, comes into the back card
    /// from the left; anything else is just there.
    @Test func aTabInTheButtonMovesBetweenItsCardsOrComesInFromTheLeft() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        // The page moved one tab left: b goes from behind to in front, c comes in from the left.
        #expect(MobileTabStackFlight.arrival(of: b, at: 0, before: [a, b]) == .moves(from: 1))
        #expect(MobileTabStackFlight.arrival(of: c, at: 1, before: [a, b]) == .fromLeft)
        // One tab right: a goes from in front to behind, d (the page left behind) is in front at once.
        #expect(MobileTabStackFlight.arrival(of: a, at: 1, before: [a, b]) == .moves(from: 0))
        #expect(MobileTabStackFlight.arrival(of: d, at: 0, before: [a, b]) == .appears)
        #expect(MobileTabStackFlight.arrival(of: a, at: 0, before: [a, b]) == .stays)
        #expect(MobileTabStackFlight.arrival(of: c, at: 1, before: []) == .fromLeft)
        #expect(MobileTabStackFlight.Arrival.moves(from: 1).isAnimated && MobileTabStackFlight.Arrival.fromLeft.isAnimated)
        #expect(!MobileTabStackFlight.Arrival.stays.isAnimated && !MobileTabStackFlight.Arrival.appears.isAnimated)
    }

    /// A swipe to the newer tab, or a closed tab coming back to the row's end after the page, leaves the page as the
    /// tab to the new one's left: the tab button's front card, which it flies into. Anywhere else it is not.
    @Test func thePageLeftForATabOnItsRightGoesIntoTheTabButton() {
        #expect(MobilePageSwipe.leavesIntoTabButton(.newerTab, pageIsRowsLast: false))
        #expect(MobilePageSwipe.leavesIntoTabButton(.reopeningTab, pageIsRowsLast: true))
        #expect(!MobilePageSwipe.leavesIntoTabButton(.reopeningTab, pageIsRowsLast: false))
        for reveal in [MobilePageSwipe.Reveal.olderTab, .closingTab, .back, .forward] {
            #expect(!MobilePageSwipe.leavesIntoTabButton(reveal, pageIsRowsLast: true))
        }
    }

    /// A card right of the page's comes in from just past the screen's right edge, wherever it lies.
    @Test func aCardRightOfThePagesSlidesInFromTheRight() {
        #expect(MobileMotion.tabRowSlideIn(cardLeft: 300, screenWidth: 400) == 124)
        #expect(MobileMotion.tabRowSlideIn(cardLeft: 500, screenWidth: 400) == 24, "off the screen already, just past it")
        #expect(300 + MobileMotion.tabRowSlideIn(cardLeft: 300, screenWidth: 400) > 400)
    }

    /// The wave starts at the page's card: it and the cards to its right set off at once, those to its left each a
    /// little after the one to their right (asked for on Nov 29).
    @Test func theWaveStartsAtThePagesCard() {
        #expect(MobileMotion.tabRowWaveDelay(at: 3, page: 3) == 0)
        #expect(MobileMotion.tabRowWaveDelay(at: 4, page: 3) == 0)
        #expect(MobileMotion.tabRowWaveDelay(at: 6, page: 3) == 0)
        #expect(MobileMotion.tabRowWaveDelay(at: 2, page: 3) == MobileMotion.tabRowWaveDelay(fromRight: 1))
        #expect(MobileMotion.tabRowWaveDelay(at: 0, page: 3) == MobileMotion.tabRowWaveDelay(fromRight: 3))
        #expect(MobileMotion.tabRowWaveDelay(at: 0, page: 3) > MobileMotion.tabRowWaveDelay(at: 1, page: 3))
    }

    /// A card rising into the row fades in only over its last 30 pt, still unseen before (asked for on Nov 29).
    @Test func aRisingCardFadesInOverItsLastThirtyPoints() {
        let spring = MobileMotion.tabRowSettle
        let fade = MobileMotion.tabRowFade(rise: 600)
        let near = 600 * abs(spring.step(offset: -1, velocity: 0, after: fade.delay).offset)
        #expect(near <= 30 && near > 28, "it starts fading about 30 pt short: \(near)")
        let end = 600 * abs(spring.step(offset: -1, velocity: 0, after: fade.delay + fade.duration).offset)
        #expect(end <= 0.5, "and is all there as it lands")
        #expect(fade.delay > 0.1, "well after it sets off")
        // Further to rise, later to fade.
        #expect(MobileMotion.tabRowFade(rise: 900).delay > fade.delay)
        // A card rising no further than that fades in over the whole way.
        #expect(MobileMotion.tabRowFade(rise: 20).delay == 0)
        // Right of the page's card, at once and quickly, however far it rises.
        let right = MobileMotion.tabRowFade(rise: 600, rightOfPage: true)
        #expect(right.delay == 0 && right.duration == MobileMotion.tabRowQuickFade)
        #expect(right.duration < fade.duration + fade.delay)
    }

    /// A pose mixes in a straight line to another, and moves sideways whole.
    @Test func aPoseMixesAndMoves() {
        let half = button.mixed(with: card, by: 0.5)
        #expect(half.frame == CGRect(x: 50, y: 525, width: 123.25, height: 250))
        #expect(half.angle == MobileMotion.frontCardTilt / 2 && half.cornerRadius == 11.5)
        #expect(button.mixed(with: card, by: 0) == button && button.mixed(with: card, by: 1) == card)
        #expect(button.offset(dx: -18).frame.minX == 42 && button.offset(dx: -18).angle == button.angle)
    }

    /// The row closed on a tab that stays in its place, the button's cards fly in; on one that goes to the row's end,
    /// the button rises from just under the screen's edge.
    @Test func closingOnATabThatMovesRaisesTheButtonInstead() {
        #expect(MobileTabStackFlight.close(grownTabMoves: false) == .cardsFlyIn)
        #expect(MobileTabStackFlight.close(grownTabMoves: true) == .buttonRises)
        #expect(MobileTabStackFlight.buttonRise(buttonCenterY: 880, buttonHeight: 48, screenHeight: 932) == 76)
    }
}
