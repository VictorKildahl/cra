import CoreGraphics
import CraCore
import Testing

/// The find bar drawn in the browser window (#1927) is the grey it is in a window of its own.
struct CardShadowTests {
    private let card = CGRect(x: 0, y: 0, width: 300, height: 32)

    @Test func noShadowLiesUnderTheCard() {
        let mask = CardShadow.mask(card: card, cornerRadius: 10)
        for point in [CGPoint(x: 150, y: 16), CGPoint(x: 1, y: 16), CGPoint(x: 299, y: 16), CGPoint(x: 150, y: 31)] {
            #expect(!mask.contains(point, using: .evenOdd))
        }
    }

    @Test func theShadowShowsAroundItAndInItsRoundedCorners() {
        let mask = CardShadow.mask(card: card, cornerRadius: 10)
        for point in [CGPoint(x: 150, y: -4), CGPoint(x: 150, y: 36), CGPoint(x: -6, y: 16), CGPoint(x: 1, y: 1), CGPoint(x: 299, y: 31)] {
            #expect(mask.contains(point, using: .evenOdd))
        }
    }
}
