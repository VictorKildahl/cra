import CraCore
import Testing

/// A collapsed pinned section keeps the pinned row you were last on in sight (Arc's
/// peekedPinnedSidebarItemID; X DM 6 Nov 2026).
struct PinnedPeekTests {
    let reddit = "reddit", mail = "mail", split = "split", pane = "pane"

    @Test func aFavoriteOrTodayTabKeepsTheLastPinnedRow() {
        #expect(PinnedPeek.showing(pinnedRow: nil, peek: reddit) == reddit)
        #expect(PinnedPeek.showing(pinnedRow: mail, peek: reddit) == mail)
        #expect(PinnedPeek.showing(pinnedRow: String?.none, peek: nil) == nil)
    }

    @Test func collapsingKeepsOnlyTheOpenTabsRow() {
        #expect(PinnedPeek.collapsing(openPinnedRow: reddit) == reddit)
        #expect(PinnedPeek.collapsing(openPinnedRow: String?.none) == nil)
    }

    @Test func closingTheTabOrAPaneOfItsSplitDropsIt() {
        #expect(PinnedPeek.closing(reddit, rowOfClosed: nil, peek: reddit) == nil)
        #expect(PinnedPeek.closing(pane, rowOfClosed: split, peek: split) == nil)
        #expect(PinnedPeek.closing(mail, rowOfClosed: nil, peek: reddit) == reddit)
        #expect(PinnedPeek.closing(mail, rowOfClosed: nil, peek: nil) == nil)
    }

    @Test func listsOnlyDistinctVisibleRows() {
        func listed(_ open: [String]?, _ peek: [String]?) -> [String] {
            PinnedPeek.listed(open: open, peek: peek, root: "root") { _ in
                Issue.record("A single visible row needs no sibling lookup")
                return []
            }
        }
        #expect(listed(nil, nil) == [])
        #expect(listed([mail], nil) == [mail])
        #expect(listed(nil, [reddit]) == [reddit])
        #expect(listed([mail], [mail]) == [mail])
    }

    @Test func ordersRowsAtTheirFirstDifferentSiblings() {
        func listed(_ open: [String], _ peek: [String], under parent: String, siblings: [String]) -> [String] {
            PinnedPeek.listed(open: open, peek: peek, root: "root") {
                #expect($0 == parent)
                return siblings
            }
        }
        #expect(listed([reddit], [mail], under: "root", siblings: [mail, split, reddit]) == [mail, reddit])
        #expect(listed([mail], [reddit], under: "root", siblings: [mail, split, reddit]) == [mail, reddit])
        #expect(listed(["work", mail], ["work", reddit], under: "work", siblings: [reddit, mail]) == [reddit, mail])
        #expect(listed(["work", "left", reddit], ["work", "right", mail], under: "work", siblings: ["left", "right"]) == [reddit, mail])
    }
}
