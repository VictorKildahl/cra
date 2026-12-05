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

    // MARK: The whole change as one string

    @Test func theSameChangeHasTheSameSignature() {
        let old = ["Kettle", "Price: $120", "Free delivery over $50"], new = ["Kettle", "Price: $120", "Free delivery over $40", "New: green"]
        let change = PageWatchDiff(old: old, new: new)
        #expect(change.signature == PageWatchDiff(old: old.reversed(), new: ["NEW: GREEN", "kettle", "free delivery over $40", "price: $120"]).signature,
                "whatever the order and case")
        #expect(change.signature != PageWatchDiff(old: new, new: old).signature, "the way back is another change")
        #expect(change.signature != PageWatchDiff(old: old, new: old + ["New: green"]).signature)
        #expect(PageWatchDiff(old: ["a", "b"], new: []).signature != PageWatchDiff(old: ["a"], new: ["b"]).signature)
        // Written to page-watches.json: it must not change between launches or releases.
        #expect(PageWatchDiff(old: ["Price: $120"], new: ["Price: $95"]).signature == "6cff37092fca41e0")
    }

    /// More changed than a diff carries: the signature is of all of it.
    @Test func aLongChangesSignatureCoversLinesTheDiffDoesNotCarry() {
        let old = (0..<60).map { "Item \($0)" }
        var new = (0..<60).map { "Item \($0) new" }
        let first = PageWatchDiff(old: old, new: new)
        new[59] = "Item 59 sold"
        #expect(first.added == PageWatchDiff(old: old, new: new).added && first.signature != PageWatchDiff(old: old, new: new).signature)
    }

    // MARK: The lines that have to do with what was asked

    /// A front page that changed in sixty places, the line asked about far down.
    @Test func aLongChangeShowsTheLinesAskedAbout() {
        let old = (0..<60).map { "Headline number \($0) from yesterday" }
        var new = (0..<60).map { "Another story, number \($0), from today" }
        new[55] = "Tickets for the Berlin concert are on sale now"
        let diff = PageWatchDiff(old: old, new: new)
        #expect(diff.isTruncated && !diff.added.contains(new[55]), "in page order the line is cut off")
        let focused = diff.focused(on: "Are tickets for the Berlin concert on sale?")
        #expect(focused.added.first == new[55], "the line with the question's words leads: \(focused.added.prefix(2))")
        #expect(focused.added.count == PageWatchDiff.maximumLines && focused.addedCount == 60 && focused.removedCount == 60)
        #expect(focused.signature == diff.signature, "the same change")
        #expect(Array(focused.added.dropFirst()) == Array(new.prefix(40).dropLast()), "the rest in page order")
    }

    /// "ticket" finds "Tickets", a word every line has counts for little, and short words for nothing.
    @Test func wordsMatchInTheirFormsAndRareOnesCountMore() {
        var new = (0..<50).map { "Concert in town \($0)" }
        new[45] = "Tickets from Friday"
        new[48] = "Concert tickets in Berlin on sale"
        let focused = PageWatchDiff(old: [], new: new).focused(on: "is a ticket for the concert in Berlin on sale")
        #expect(Array(focused.added.prefix(2)) == [new[48], new[45]], "\(focused.added.prefix(3))")
    }

    @Test func aNumberAskedAboutPutsLinesWithNumbersFirst() {
        // Told apart by a word, not a number: a line with any number counts as having an amount.
        var new = (0..<50).map { "A review: the price is right, says buyer \(String(repeating: "x", count: $0 + 1))" }
        new[47] = "€279,99"
        let diff = PageWatchDiff(old: [], new: new)
        #expect(diff.focused(on: "price").added.first == new[0], "by words alone the lines that say price lead")
        #expect(diff.focused(on: "price", amountsFirst: true).added.first == "€279,99")
    }

    /// A change that fits is shown as it is, in page order, as the model was measured on it.
    @Test func aChangeThatFitsIsLeftAsItIs() {
        let diff = PageWatchDiff(old: ["Kettle", "Sold out"], new: ["Kettle", "Add to basket", "In stock"])
        #expect(diff.focused(on: "Is it in stock?", amountsFirst: true) == diff)
    }
}
