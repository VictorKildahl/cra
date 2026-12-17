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

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1818"))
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
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1818"))
    func theTitleRowComesOutFromBehindTheControls() {
        #expect(PlayerCardMotion.titleDrop(openHeight: 66, restingHeight: 33, progress: 0) == 33)
        #expect(PlayerCardMotion.titleDrop(openHeight: 66, restingHeight: 33, progress: 0.5) == 16.5)
        #expect(PlayerCardMotion.titleDrop(openHeight: 66, restingHeight: 33, progress: 1) == 0)
        #expect(PlayerCardMotion.titleDrop(openHeight: 30, restingHeight: 33, progress: 0) == 0)
    }
}
