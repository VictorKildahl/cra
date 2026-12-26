import Foundation
import Testing
@testable import CraCore

/// The ring round a chip that records (#2156), against giladgd's recordings of Arc.
@Suite struct ShortcutChipRippleTests {
    typealias R = ShortcutChipRipple

    @Test(.bug("https://github.com/crabrowser/cra/issues/2156"))
    func theFirstRingComesHalfASecondInThenOneEvery1Point2Seconds() {
        #expect(R.ring(at: 0) == nil && R.ring(at: 0.49) == nil && R.ring(at: -1) == nil)
        #expect(R.ring(at: 0.5) != nil)
        #expect(R.ring(at: 1.25) == nil, "none between two")
        #expect(R.ring(at: 1.75) != nil)
        #expect([0, 0.4, 0.6, 1.6, 1.8, 3].map(R.count(at:)) == [0, 0, 1, 1, 2, 3])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2156"))
    func aRingLeavesTheChipAndFadesAsArcsDoes() throws {
        let early = try #require(R.ring(at: 0.6)), later = try #require(R.ring(at: 0.8)), last = try #require(R.ring(at: 1.1))
        #expect(R.ring(at: 0.5)?.distance == 0, "from the chip's edge")
        // Arc's: about 1 pt out at half strength after 0.1 s, 2 to 3 pt after 0.3 s, all but gone after 0.6 s.
        #expect(abs(early.distance - 1) < 0.2 && abs(early.opacity - 0.5) < 0.05)
        #expect((2...3).contains(later.distance) && later.opacity < early.opacity)
        #expect(last.distance < R.reach && last.opacity < 0.05)
    }
}
