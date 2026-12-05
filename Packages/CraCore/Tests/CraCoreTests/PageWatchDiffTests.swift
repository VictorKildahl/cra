import CraCore
import Foundation
import Testing

/// Notify Me's plain-code comparison: a page's text as lines, and what changed between two snapshots.
struct PageWatchDiffTests {
    @Test func textBecomesTrimmedLinesWithoutRepeats() {
        let text = "  Kettle  \n\n\t Price:   $120 \r\nPrice: $120\nprice:\u{00A0}$120\n In stock\nKettle"
        #expect(PageWatchDiff.lines(from: text) == ["Kettle", "Price: $120", "In stock", "Kettle"],
                "a line repeated right below itself is kept once; the same line further down stays")
        #expect(PageWatchDiff.lines(from: " \n\t\n").isEmpty)
    }

    @Test func identicalPagesAreUnchanged() {
        let lines = ["Kettle", "Price: $120", "In stock"]
        #expect(PageWatchDiff(old: lines, new: lines).isEmpty)
        #expect(PageWatchDiff(old: [], new: []).isEmpty)
    }

    /// The same page reflowed: other indentation, line breaks doubled, a heading's case changed.
    @Test func whitespaceAndCaseAloneAreNoChange() {
        let old = PageWatchDiff.lines(from: "Kettle\nPrice: $120\nIn stock\nReviews")
        let new = PageWatchDiff.lines(from: "\n    KETTLE\n\n  Price:      $120\n\n\tIn  stock   \n\nreviews\n")
        let diff = PageWatchDiff(old: old, new: new)
        #expect(diff.isEmpty && !diff.isTruncated)
    }

    @Test func addedAndRemovedLinesComeInPageOrder() {
        let diff = PageWatchDiff(old: ["Kettle", "Price: $120", "Out of stock", "Reviews"],
                                 new: ["Kettle", "Price: $95", "In stock", "Reviews"])
        #expect(diff.added == ["Price: $95", "In stock"] && diff.removed == ["Price: $120", "Out of stock"])
        #expect(diff.addedCount == 2 && diff.removedCount == 2 && !diff.isEmpty)
    }

    /// Order isn't content: a block of teasers moved, or a list re-sorted, says nothing new.
    @Test func aLineThatOnlyMovedIsNoChange() {
        #expect(PageWatchDiff(old: ["A", "B", "C"], new: ["C", "A", "B"]).isEmpty)
    }

    @Test func repeatedLinesAreCounted() {
        let diff = PageWatchDiff(old: ["Sold out", "Small", "Sold out"], new: ["Sold out", "Small"])
        #expect(diff.removed == ["Sold out"] && diff.added.isEmpty)
    }

    /// The choice is to leave noise to the model: a counter that ticked is a change in plain code.
    @Test func noiseIsNotGuessedAt() {
        let diff = PageWatchDiff(old: ["Updated 5 minutes ago"], new: ["Updated 6 minutes ago"])
        #expect(diff.added == ["Updated 6 minutes ago"] && diff.removed == ["Updated 5 minutes ago"])
    }

    @Test func aBigChangeIsBounded() {
        let new = (0..<100).map { "Story \($0)" }
        let diff = PageWatchDiff(old: ["Front page"], new: new)
        #expect(diff.added == Array(new.prefix(PageWatchDiff.maximumLines)) && diff.addedCount == 100)
        #expect(diff.removed == ["Front page"] && diff.isTruncated)
    }

    @Test func aSnapshotIsBounded() {
        let long = String(repeating: "x", count: 1000)
        #expect(PageWatchDiff.lines(from: long) == [String(repeating: "x", count: PageWatchDiff.maximumLineLength)])
        let lines = PageWatchDiff.lines(from: (0..<2000).map { "Line \($0) " + String(repeating: "y", count: 90) }.joined(separator: "\n"))
        let bytes = lines.reduce(0) { $0 + $1.utf8.count }
        #expect(bytes <= PageWatchDiff.maximumSnapshotBytes && bytes > PageWatchDiff.maximumSnapshotBytes - 200)
        #expect(lines.last?.hasSuffix(String(repeating: "y", count: 90)) == true, "whole lines only")
        #expect(PageWatchDiff.snapshot(lines) == lines, "a snapshot is already normalised")
    }
}
