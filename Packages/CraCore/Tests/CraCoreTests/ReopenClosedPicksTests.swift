import CraCore
import Foundation
import Testing

struct ReopenClosedPicksTests {
    /// Today A, 1, 2, 3, 1a, 1b, X. X closes alone, then a click on 1, ⌘-clicks on 2, 3, 1a and 1b, and one ⌘W: their pages
    /// answer in their own order, and the Archive lists them newest first, X last.
    @Test func onePressBringsBackEveryPickInTheArchivesOrder() {
        let (one, two, three, oneA, oneB, x) = (UUID(), UUID(), UUID(), UUID(), UUID(), UUID())
        var records = ReopenClosedPicks.Records()
        records.keep([one, two, three, oneA, oneB], front: one)
        let archived = [three, oneB, one, oneA, two, x]
        #expect(records.reopening(three, inPlace: true, archived: archived)?.tabs == [three, oneB, one, oneA, two])
        // The record ends: the next press takes X alone, and none of the five holds a record now.
        #expect(records.reopening(x, inPlace: true, archived: [x]) == nil)
        #expect(records.reopening(two, inPlace: true, archived: [two, x]) == nil)
        #expect(records.all.isEmpty)
    }

    /// The same ⌘W: the tab in front, 1, opens again, whichever page answered last. Before, the pick that reached the
    /// Archive last opened (3 here, 1a or 1b in other runs).
    @Test func theTabInFrontAtTheCommandWOpensAgain() {
        let (one, two, three, oneA, oneB) = (UUID(), UUID(), UUID(), UUID(), UUID())
        for archived in [[three, oneB, one, oneA, two], [oneA, two, three, oneB, one], [oneB, oneA, three, two, one]] {
            var records = ReopenClosedPicks.Records()
            records.keep([one, two, three, oneA, oneB], front: one)
            #expect(records.reopening(archived[0], inPlace: true, archived: archived)?.opens == one)
        }
    }

    /// All of them come back picked, the one in front too, so a second ⌘W closes them together again; and that ⌘W keeps a
    /// record of its own, so the next ⇧⌘T brings them back together again.
    @Test func theyComeBackPickedSoASecondCommandWClosesThemTogether() {
        let (one, two, three) = (UUID(), UUID(), UUID())
        var records = ReopenClosedPicks.Records()
        records.keep([one, two, three], front: one)
        let back = records.reopening(two, inPlace: true, archived: [two, three, one])
        #expect(back?.picked == [one, two, three])
        records.keep(Array(back?.picked ?? []), front: back?.opens)
        let again = records.reopening(three, inPlace: true, archived: [three, one, two])
        #expect(again?.tabs == [three, one, two])
        #expect(again?.opens == one)
        #expect(again?.picked == [one, two, three])
    }

    /// The tab in front was not picked (⌘-clicked off the picks) and stayed open, or its page kept it open with "Leave
    /// site?" Cancel, or it never reached the Archive: the tab asked for opens, the newest pick, as one press did before.
    @Test func withNoTabInFrontAmongThemTheNewestOpens() {
        let (a, b, c, front) = (UUID(), UUID(), UUID(), UUID())
        var records = ReopenClosedPicks.Records()
        records.keep([a, b], front: front)
        #expect(records.all == [ReopenClosedPicks.Closed(tabs: [a, b], front: nil)])
        #expect(records.reopening(b, inPlace: true, archived: [b, a])?.opens == b)
        records.keep([a, b, c], front: a)
        records.canceled(a)
        #expect(records.reopening(c, inPlace: true, archived: [c, b])?.opens == c)
        records.keep([a, b, c], front: a)
        #expect(records.reopening(c, inPlace: true, archived: [c, b]) == ReopenClosedPicks.Reopened(tabs: [c, b], opens: c))
    }

    @Test func oneTabKeepsNoRecord() {
        let a = UUID()
        var records = ReopenClosedPicks.Records()
        records.keep([a], front: a)
        records.keep([a, a], front: a)
        #expect(records.all.isEmpty)
        #expect(records.reopening(a, inPlace: true, archived: [a]) == nil)
    }

    /// A pick that never reached the Archive (an empty tab) or left it is not brought back; with one left, it goes alone.
    @Test func onlyThePicksStillInTheArchiveComeBack() {
        let (a, b, c) = (UUID(), UUID(), UUID())
        var records = ReopenClosedPicks.Records()
        records.keep([a, b, c], front: nil)
        #expect(records.reopening(c, inPlace: true, archived: [c, a])?.tabs == [c, a])
        records.keep([a, b, c], front: nil)
        #expect(records.reopening(c, inPlace: true, archived: [c]) == nil)
        #expect(records.all.isEmpty)
    }

    /// The Library or an archived tab chosen in the command bar brings back that tab alone and ends its record, so a later
    /// ⇧⌘T on another pick brings back that pick alone.
    @Test func anotherRestoreEndsTheRecord() {
        let (a, b, c) = (UUID(), UUID(), UUID())
        var records = ReopenClosedPicks.Records()
        records.keep([a, b, c], front: a)
        #expect(records.reopening(b, inPlace: false, archived: [c, b, a]) == nil)
        #expect(records.reopening(c, inPlace: true, archived: [c, a]) == nil)
    }

    /// "Leave site?" Cancel kept b open: the others still come back together, and b, closed alone later, comes back alone.
    @Test func aPickKeptOpenByItsPageLeavesTheRecord() {
        let (a, b, c) = (UUID(), UUID(), UUID())
        var records = ReopenClosedPicks.Records()
        records.keep([a, b, c], front: nil)
        records.canceled(b)
        #expect(records.reopening(b, inPlace: true, archived: [b, c, a]) == nil)
        #expect(records.reopening(c, inPlace: true, archived: [b, c, a])?.tabs == [c, a])
        records.keep([a, b], front: nil)
        records.canceled(b)
        #expect(records.all.isEmpty)
    }

    /// Two ⌘Ws on picks: each press brings back the picks of one ⌘W, the newest first.
    @Test func eachPressBringsBackOneCommandW() {
        let (a, b, c, d) = (UUID(), UUID(), UUID(), UUID())
        var records = ReopenClosedPicks.Records()
        records.keep([a, b], front: a)
        records.keep([c, d], front: c)
        let archived = [d, c, b, a]
        #expect(records.reopening(d, inPlace: true, archived: archived) == ReopenClosedPicks.Reopened(tabs: [d, c], opens: c))
        #expect(records.reopening(b, inPlace: true, archived: [b, a]) == ReopenClosedPicks.Reopened(tabs: [b, a], opens: a))
        #expect(records.all.isEmpty)
    }

    @Test func keepsTheNewestFifty() {
        var records = ReopenClosedPicks.Records()
        let first = [UUID(), UUID()]
        records.keep(first, front: nil)
        for _ in 0..<50 { records.keep([UUID(), UUID()], front: nil) }
        #expect(records.all.count == 50)
        #expect(records.reopening(first[0], inPlace: true, archived: first) == nil)
    }
}
