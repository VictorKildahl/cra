import CraCore
import Testing

/// The import window's preview shows all of a space (@MadLadLol on X, 21 Dec 2026).
struct ImportPreviewRowsTests {
    private struct Item {
        var name: String
        var children: [Item]?
    }

    private func rows(_ items: [Item], list: Int = 0, open: Set<[Int]> = []) -> [ImportPreviewRow<Item>] {
        ImportPreviewRows.rows(items, list: list, open: open) { $0.children }
    }

    private let space = [
        Item(name: "Work", children: [Item(name: "Mail"), Item(name: "Docs", children: [Item(name: "Plan")])]),
        Item(name: "News"),
    ]

    /// It stopped at nine pinned items.
    @Test func everyItemHasARow() {
        let many = (1...60).map { Item(name: "Tab \($0)") }
        #expect(rows(many).map(\.item.name) == many.map(\.name))
        #expect(rows([]).isEmpty)
    }

    @Test func aFolderStartsClosed() {
        #expect(rows(space).map(\.item.name) == ["Work", "News"])
        #expect(rows(space).allSatisfy { !$0.isOpen && $0.depth == 0 })
    }

    @Test func anOpenFolderShowsWhatIsInItUnderIt() {
        let opened = rows(space, open: [[0, 0]])
        #expect(opened.map(\.item.name) == ["Work", "Mail", "Docs", "News"])
        #expect(opened.map(\.depth) == [0, 1, 1, 0])
        #expect(opened.map(\.isOpen) == [true, false, false, false])
        #expect(rows(space, open: [[0, 0], [0, 0, 1]]).map(\.item.name) == ["Work", "Mail", "Docs", "Plan", "News"])
        // A folder inside a closed one stays hidden, and is open again once that one opens.
        #expect(rows(space, open: [[0, 0, 1]]).map(\.item.name) == ["Work", "News"])
    }

    /// Pinned and Today are two lists: opening a folder in one leaves the same place in the other closed.
    @Test func listsDontShareTheirFolders() {
        #expect(rows(space, list: 1, open: [[0, 0]]).map(\.item.name) == ["Work", "News"])
        #expect(Set(rows(space, list: 0).map(\.id)).isDisjoint(with: rows(space, list: 1).map(\.id)))
    }

    /// A tab doesn't open, even with its place among the open ones.
    @Test func aTabNeverOpens() {
        #expect(rows(space, open: [[0, 1]]).map(\.isOpen) == [false, false])
    }
}
