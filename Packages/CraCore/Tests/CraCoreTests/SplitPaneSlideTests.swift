import CoreGraphics
import CraCore
import Foundation
import Testing

/// A split's panes sliding to their new places when they are rearranged.
struct SplitPaneSlideTests {
    let a = UUID(), b = UUID(), c = UUID()
    let left = CGRect(x: 0, y: 0, width: 220, height: 800), right = CGRect(x: 230, y: 0, width: 970, height: 800)

    @Test func onlyTheSamePanesInAnotherOrderSlide() {
        #expect(SplitPaneSlide.applies(from: [a, b], to: [b, a]))
        #expect(SplitPaneSlide.applies(from: [a, b, c], to: [c, b, a]))
        #expect(!SplitPaneSlide.applies(from: [a, b], to: [a, b]))
        // Added, closed or replaced by another tab: Arc lays those out in one frame.
        #expect(!SplitPaneSlide.applies(from: [a, b], to: [a, b, c]))
        #expect(!SplitPaneSlide.applies(from: [a, b, c], to: [a, c]))
        #expect(!SplitPaneSlide.applies(from: [a, b], to: [a, c]))
        #expect(!SplitPaneSlide.applies(from: [a], to: [b]))
    }

    @Test func panesGoFromTheirOldPlaceToTheNewOneEasingOut() {
        var slide = SplitPaneSlide(from: [a: left, b: right], started: 10)
        #expect(slide.frame(of: a, to: right) == left)
        var last = 0.0, steps = 0, halfway = 0.0, frame = 10.0
        while slide.advance(toFrame: frame, interval: 1.0 / 60) {
            #expect(slide.progress > last && slide.progress < 1)
            if frame <= 10.1 { halfway = slide.progress }
            last = slide.progress
            steps += 1
            frame += 1.0 / 60
            guard steps < 100 else { break }
        }
        // 0.2 s at 60 Hz, and past the middle by half the time.
        #expect((10...12).contains(steps))
        #expect(halfway > 0.55 && halfway < 0.8)
        #expect(slide.frame(of: a, to: right) == right)
        #expect(slide.frame(of: b, to: left) == left)
    }

    @Test func aSlideTurnedBackHalfwayStartsWhereThePaneIs() {
        var slide = SplitPaneSlide(from: [a: left], started: 0)
        for i in 0..<5 { _ = slide.advance(toFrame: Double(i) / 60, interval: 1.0 / 60) }
        let here = slide.frame(of: a, to: right)
        #expect(here.minX > left.minX && here.minX < right.minX)
        let back = SplitPaneSlide(from: [a: here], started: 1)
        #expect(back.frame(of: a, to: left) == here)
    }

    @Test func aLayoutThatChangesUnderASlideIsWhereItEnds() {
        var slide = SplitPaneSlide(from: [a: left], started: 0)
        let started = slide.advance(toFrame: 5, interval: 1.0 / 60)
        let goesOn = slide.advance(toFrame: 9, interval: 1.0 / 60)
        #expect(started && !goesOn)
        let resized = right.insetBy(dx: 40, dy: 40)
        #expect(slide.frame(of: a, to: resized) == resized)
        // A pane the slide doesn't know is simply in its place.
        #expect(slide.frame(of: c, to: right) == right)
    }

    @Test func aPageKeepsItsTopUnderTheBarAsItsPaneGrowsOrShrinks() {
        let size = CGSize(width: 970, height: 600)
        for height: CGFloat in [200, 600, 900] {
            let page = SplitPaneSlide.pageBounds(final: size, areaHeight: height)
            #expect(page.size == size)
            #expect(page.maxY == height)
        }
    }
}
