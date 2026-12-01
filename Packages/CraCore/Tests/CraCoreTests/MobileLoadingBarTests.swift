import CoreGraphics
import CraCore
import Testing

/// The glowing line along the bar's top edge while the page loads (asked for on 1 Dec 2026).
struct MobileLoadingBarTests {
    /// A load starts the line at nothing, and it grows from there with the progress: no least width (asked for on
    /// 1 Dec 2026; before, 20 pt).
    @Test func aLoadStartsAtNothingAndGrowsWithTheProgress() {
        var line = MobileLoadingBar()
        #expect(line.phase == .hidden && line.width(in: 400) == 0)
        let started = line.update(isLoading: true, progress: 0.1)
        #expect(started)
        #expect(line.phase == .loading && line.width(in: 400) == 40)
        line = MobileLoadingBar()
        line.update(isLoading: true, progress: 0)
        #expect(line.width(in: 400) == 0, "nothing before any progress")
        line.update(isLoading: true, progress: 0.5)
        #expect(line.width(in: 400) == 200)
        let back = line.update(isLoading: true, progress: 0.3)
        #expect(!back, "never back within a load")
        #expect(line.width(in: 400) == 200)
    }

    @Test func aFinishedLoadRunsToTheFullWidthThenFades() {
        var line = MobileLoadingBar()
        line.update(isLoading: true, progress: 0.4)
        let finished = line.update(isLoading: false, progress: 1)
        #expect(finished)
        #expect(line.phase == .finishing && line.width(in: 400) == 400)
        line.faded()
        #expect(line.phase == .hidden && line.width(in: 400) == 0)
        let again = line.update(isLoading: false, progress: 1)
        #expect(!again, "nothing to finish when nothing loads")
    }

    /// The run to the full width eases in, then is fast and settles calmly: no jolt as it sets off (asked for on
    /// 1 Dec 2026; before, a straight 50 ms dash at full speed).
    /// Two glows stacked round the line: the wide one, and a tight one the line's size (asked for on 1 Dec 2026).
    @Test func theLineHasAWideGlowAndATightOne() {
        #expect(MobileLoadingBar.glowRadius == 28)
        #expect(MobileLoadingBar.tightGlowRadius == 4)
        #expect(MobileLoadingBar.glowOpacity == 0.4, "the wide glow fainter")
        #expect(MobileLoadingBar.tightGlowOpacity == 0.99)
        #expect(MobileLoadingBar.tightGlowRadius < MobileLoadingBar.glowRadius)
    }

    @Test func theRunToTheFullWidthEasesInThenSettles() {
        let step = 0.001
        let first = MobileLoadingBar.finishShare(after: step) / step
        let peak = (0..<450).map { MobileLoadingBar.finishShare(after: Double($0 + 1) * step) - MobileLoadingBar.finishShare(after: Double($0) * step) }.max()! / step
        #expect(first < peak * 0.2, "it sets off slowly: \(first) against its top speed \(peak)")
        let peakAt = (0..<450).first { MobileLoadingBar.finishShare(after: Double($0 + 1) * step) - MobileLoadingBar.finishShare(after: Double($0) * step) >= peak * step * 0.999 }!
        #expect(peakAt < 60, "its top speed within 60 ms")
        let tenth = MobileLoadingBar.finishShare(after: 0.12)
        #expect(tenth > 0.6 && tenth < 0.85, "most of the way by 0.12 s: \(tenth)")
        #expect(MobileLoadingBar.finishShare(after: 0.3) > 0.95)
        #expect(MobileLoadingBar.finishShare(after: 0) == 0 && MobileLoadingBar.finishShare(after: 0.45) == 1)
        #expect(MobileLoadingBar.fadeDelay == 0.1, "it holds the full width a tenth of a second, then fades")
    }

    @Test func aNewLoadWhileTheLineFadesStartsOver() {
        var line = MobileLoadingBar()
        line.update(isLoading: true, progress: 0.4)
        line.update(isLoading: false, progress: 1)
        // WebKit can still report the last load's full progress as the next one starts.
        line.update(isLoading: true, progress: 1)
        #expect(line.phase == .loading && line.width(in: 400) == 0, "from nothing again, not the last load's full width")
        line.faded()
        #expect(line.phase == .loading, "the old line's fade ending leaves the new load's alone")
    }

    @Test func theLineSpansOnlyTheFlatTopOfARoundedDrawer() {
        #expect(MobileLoadingBar.span(width: 400, cornerRadius: 0) == (0, 400), "the bar's square edge: all of it")
        let open = MobileLoadingBar.span(width: 400, cornerRadius: 38)
        #expect(abs(open.x - 58.064) < 0.001 && abs(open.width - 283.872) < 0.001)
        #expect(MobileLoadingBar.span(width: 40, cornerRadius: 38) == (20, 0), "never less than nothing")
    }

    @Test func anotherTabIsPickedUpWithoutATransition() {
        #expect(MobileLoadingBar(isLoading: false, progress: 1).phase == .hidden)
        let loading = MobileLoadingBar(isLoading: true, progress: 0.6)
        #expect(loading.phase == .loading && loading.width(in: 400) == 240)
    }
}
