import CoreGraphics
import CraCore
import Foundation
import Testing

/// Settings ▸ Shortcuts' face, as Arc 1.178's moves in giladgd's recordings (times after the tab opened).
struct ShortcutsSmileyTests {
    private typealias S = ShortcutsSmiley

    @Test(.bug("https://github.com/crabrowser/cra/issues/2156"))
    func theFaceBlinksTiltsAndWinksAsArcsDoes() {
        #expect(S.pose(at: 0.5) == .rest)
        // The first blink, both eyes shut, then the head to one side.
        #expect(S.pose(at: 1).left == 0 && S.pose(at: 1).right == 0)
        #expect(S.pose(at: 1.6).left == 1 && S.pose(at: 1.6).tilt > 4)
        // The second, then the head to the other side.
        #expect(S.pose(at: 1.93).left == 0 && S.pose(at: 1.93).right == 0)
        #expect(S.pose(at: 2.6).right == 1 && S.pose(at: 2.6).tilt < -5)
        // The wink: one eye.
        #expect(S.pose(at: 2.97).left == 1 && S.pose(at: 2.97).right == 0)
        #expect(S.pose(at: 3.05).tilt > 10)
        #expect(S.pose(at: 4) == .rest && S.pose(at: 60) == .rest)
    }

    /// No jump between two frames at 60 Hz.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2156"))
    func theHeadMovesWithoutJumps() {
        var last = S.pose(at: 0)
        for i in 1...260 {
            let now = S.pose(at: Double(i) / 60)
            #expect(abs(now.tilt - last.tilt) < 2.5 && abs(now.x - last.x) < 0.5 && abs(now.y - last.y) < 0.6, "at \(Double(i) / 60)")
            last = now
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2156"))
    func theFaceIsArcsSize() {
        // Two eyes and a smile: 24 pt wide and about 20 pt tall with the strokes' ends.
        let rest = S.lines(.rest, center: .zero).copy(strokingWithWidth: S.stroke, lineCap: .round, lineJoin: .round, miterLimit: 10)
        let box = rest.boundingBoxOfPath
        #expect(abs(box.width - 24) < 0.5 && abs(box.minY + 10.5) < 0.5 && abs(box.maxY - 14.2) < 0.5, "\(box)")
        // A shut eye is still a dot.
        let shut = S.lines(S.Pose(left: 0, right: 0), center: .zero).copy(strokingWithWidth: S.stroke, lineCap: .round, lineJoin: .round, miterLimit: 10)
        #expect(shut.contains(CGPoint(x: S.eyeX, y: 0)) && !shut.contains(CGPoint(x: S.eyeX, y: -6)))
    }

    /// Twice while Settings is open, and with Reduce Motion never.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2156"))
    func theFacePlaysTheFirstTwoTimes() {
        var visits = S.Visits()
        #expect([visits.plays(), visits.plays(), visits.plays(), visits.plays()] == [true, true, false, false])
        var still = S.Visits()
        #expect(!still.plays(reduceMotion: true) && still.plays())
    }
}
