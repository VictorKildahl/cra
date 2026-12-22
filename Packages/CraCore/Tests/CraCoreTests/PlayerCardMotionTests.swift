import Testing
@testable import CraCore

/// The player card's open and fold, against Arc 1.177 in giladgd's recording (#1818).
struct PlayerCardMotionTests {
    /// Each frame of Arc's first open, the second and the fold: seconds since it began, and how far the card had grown.
    static let arcFrames: [(Double, Double)] = [
        (0.010, 0.12), (0.026, 0.36), (0.038, 0.45), (0.061, 0.64), (0.078, 0.76), (0.101, 0.85), (0.135, 0.94), (0.153, 0.97),
        (0.007, 0.12), (0.028, 0.36), (0.052, 0.55), (0.075, 0.73), (0.097, 0.82), (0.120, 0.91), (0.155, 0.97),
        (0.016, 0.21), (0.034, 0.42), (0.056, 0.61), (0.068, 0.67), (0.091, 0.82), (0.114, 0.91), (0.159, 0.97),
    ]

    @Test(.bug("https://github.com/crabrowser/cra/issues/1818"))
    func theCardGrowsAsArcsDoes() {
        for (t, arc) in Self.arcFrames {
            #expect(abs(PlayerCardMotion.progress(at: t) - arc) < 0.04, "at \(t) s: \(PlayerCardMotion.progress(at: t)) against Arc's \(arc)")
        }
        #expect(PlayerCardMotion.progress(at: 0) == 0)
        #expect(PlayerCardMotion.progress(at: PlayerCardMotion.duration) == 1)
        let steps = stride(from: 0.0, through: PlayerCardMotion.duration, by: 0.005).map(PlayerCardMotion.progress(at:))
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 <= $1 })
    }

    /// The title row rides the card's top edge: level with the resting card's top when closed, in its place when open.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1818"))
    func theTitleRowComesOutFromBehindTheControls() {
        #expect(PlayerCardMotion.titleDrop(openHeight: 66, restingHeight: 33, progress: 0) == 33)
        #expect(PlayerCardMotion.titleDrop(openHeight: 66, restingHeight: 33, progress: 0.5) == 16.5)
        #expect(PlayerCardMotion.titleDrop(openHeight: 66, restingHeight: 33, progress: 1) == 0)
        #expect(PlayerCardMotion.titleDrop(openHeight: 30, restingHeight: 33, progress: 0) == 0)
    }

    /// Arc's title lags the card as it opens: each frame of giladgd's Arc recording, seconds in and how lit the title was.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1818"))
    func theTitleFadesInBehindTheCard() {
        for (t, arc) in [(0.025, 0.12), (0.060, 0.38), (0.100, 0.72), (0.134, 0.88), (0.170, 0.96)] {
            let lit = PlayerCardMotion.titleOpacity(at: t, opening: true)
            #expect(abs(lit - arc) < 0.04, "at \(t) s: \(lit) against Arc's \(arc)")
            #expect(lit < PlayerCardMotion.progress(at: t), "the title is ahead of the card at \(t) s")
        }
        #expect(PlayerCardMotion.titleOpacity(at: 0, opening: true) == 0)
        #expect(PlayerCardMotion.titleOpacity(at: PlayerCardMotion.duration, opening: true) == 1)
        // The card's own motion is Arc's and stays so.
        #expect(PlayerCardMotion.titleFadeIn.duration == PlayerCardMotion.duration)
    }

    /// Arc's title fades out in about 70 ms as the card folds, well before the card is down. Cra's was gone in the first
    /// frame, while Picture in Picture and ✕ beside it rode down with the card.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1818"))
    func theTitleFadesOutQuicklyAsTheCardFolds() {
        for (t, arc) in [(0.015, 0.60), (0.033, 0.33), (0.055, 0.13), (0.070, 0.0)] {
            let lit = PlayerCardMotion.titleOpacity(at: t, opening: false)
            #expect(abs(lit - arc) < 0.04, "at \(t) s: \(lit) against Arc's \(arc)")
        }
        #expect(PlayerCardMotion.titleOpacity(at: 0, opening: false) == 1)
        #expect(PlayerCardMotion.titleOpacity(at: 0.005, opening: false) > 0.8, "still lit as the fold begins")
        #expect(PlayerCardMotion.titleFadeOut.duration < PlayerCardMotion.duration / 2)
        let steps = stride(from: 0.0, through: 0.1, by: 0.005).map { PlayerCardMotion.titleOpacity(at: $0, opening: false) }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 >= $1 })
    }
}
