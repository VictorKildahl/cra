import Testing
@testable import CraCore

/// The link preview comes and goes as Chrome's status bubble does (#1811).
struct LinkPreviewFadeTests {
    /// Steps a fade through: what `show` or `hide` answered, then each wait and fade ended at once.
    private func settle(_ f: inout LinkPreviewFade, _ step: LinkPreviewFade.Step, at now: Double) -> Double {
        var t = now, s = step
        while true {
            switch s {
            case .wait(let d): t += d; s = f.waitEnded(at: t)
            case .fade(_, let d): t += d; s = f.fadeEnded()
            default: return t
            }
        }
    }

    /// A fade to `to` over about `over` seconds (times from opacities carry rounding).
    private func isFade(_ step: LinkPreviewFade.Step, to: Double, over: Double) -> Bool {
        guard case .fade(let t, let d) = step else { return false }
        return t == to && abs(d - over) < 1e-9
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1811"))
    func aLinkShowsAfter80msAndFadesInOver120() {
        var f = LinkPreviewFade()
        #expect(f.show(at: 0) == .wait(0.08))
        #expect(!f.isOnScreen)
        #expect(f.waitEnded(at: 0.08) == .fade(to: 1, over: 0.12))
        #expect(f.isOnScreen)
        #expect(abs(f.opacity(at: 0.14) - 0.5) < 1e-9)
        #expect(f.fadeEnded() == .nothing)
        #expect(f.state == .shown)
        #expect(f.opacity(at: 1) == 1)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1811"))
    func aSweepAcrossLinksShowsNothingUntilThePointerStops() {
        var f = LinkPreviewFade()
        // Each link before the 80 ms are up starts the wait again; the gaps between them drop it.
        for i in 0..<6 {
            let t = Double(i) * 0.04
            #expect(f.show(at: t) == .wait(0.08))
            #expect(f.hide(at: t + 0.02) == .hide)
            #expect(!f.isOnScreen)
        }
        #expect(f.show(at: 0.24) == .wait(0.08))
        #expect(f.show(at: 0.26) == .wait(0.08), "another link: the wait starts again")
        #expect(f.waitEnded(at: 0.34) == .fade(to: 1, over: 0.12))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1811"))
    func offTheLinksItWaits250msThenFadesOutOver200() {
        var f = LinkPreviewFade()
        _ = settle(&f, f.show(at: 0), at: 0)
        #expect(f.hide(at: 1) == .wait(0.25))
        #expect(f.isOnScreen, "still up while it waits")
        #expect(f.waitEnded(at: 1.25) == .fade(to: 0, over: 0.2))
        #expect(abs(f.opacity(at: 1.35) - 0.5) < 1e-9)
        #expect(f.fadeEnded() == .hide)
        #expect(f.state == .hidden)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1811"))
    func aLinkWithin250msKeepsItUp() {
        var f = LinkPreviewFade()
        _ = settle(&f, f.show(at: 0), at: 0)
        #expect(f.hide(at: 1) == .wait(0.25))
        #expect(f.show(at: 1.1) == .cancelWait)
        #expect(f.state == .shown)
        #expect(f.opacity(at: 1.1) == 1)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1811"))
    func aLinkDuringTheFadeOutTurnsItBackFromWhereItIs() {
        var f = LinkPreviewFade()
        _ = settle(&f, f.show(at: 0), at: 0)
        _ = f.hide(at: 1)
        _ = f.waitEnded(at: 1.25)
        // Half faded: back up over half a fade in.
        #expect(isFade(f.show(at: 1.35), to: 1, over: 0.06))
        #expect(abs(f.opacity(at: 1.35) - 0.5) < 1e-9)
        #expect(f.fadeEnded() == .nothing)
        #expect(f.state == .shown)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1811"))
    func offTheLinksDuringTheFadeInTurnsItBack() {
        var f = LinkPreviewFade()
        _ = f.show(at: 0)
        _ = f.waitEnded(at: 0.08)
        // Half faded in: out over half a fade out, without the 250 ms wait.
        #expect(isFade(f.hide(at: 0.14), to: 0, over: 0.1))
        #expect(f.fadeEnded() == .hide)
        #expect(!f.isOnScreen)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1811"))
    func endsThatComeLateChangeNothing() {
        var f = LinkPreviewFade()
        #expect(f.waitEnded(at: 0) == .nothing)
        #expect(f.fadeEnded() == .nothing)
        #expect(f.hide(at: 0) == .nothing)
        _ = settle(&f, f.show(at: 0), at: 0)
        #expect(f.waitEnded(at: 5) == .nothing)
        #expect(f.show(at: 5) == .nothing)
    }
}
