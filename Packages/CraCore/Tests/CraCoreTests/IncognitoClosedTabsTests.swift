import CraCore
import Foundation
import Testing

struct IncognitoClosedTabsTests {
    private func closed(_ url: String, in space: UUID, at seconds: Double = 0) -> ArchivedItem {
        ArchivedItem(archivedAt: Date(timeIntervalSince1970: seconds), reason: .manual, sourceSpaceID: space, wasPinned: false,
                     item: SidebarItem.tab(url, title: "", parent: nil))
    }

    /// GitHub #1369: ⇧⌘T in an Incognito window brings back the tab closed there last, as in Arc and Chrome. Each window
    /// has its own list, newest first, and closing the window forgets it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1369"))
    func eachIncognitoWindowReopensItsOwnClosedTabsNewestFirst() {
        let one = UUID(), two = UUID()
        var tabs = IncognitoClosedTabs()
        tabs.closed(closed("https://a.example", in: one))
        tabs.closed(closed("https://b.example", in: one))
        tabs.closed(closed("https://other.example", in: two))
        #expect(tabs.reopen(in: one)?.item.tab?.url == "https://b.example")
        #expect(tabs.reopen(in: one)?.item.tab?.url == "https://a.example")
        #expect(tabs.reopen(in: one) == nil, "nothing more was closed in that window")
        #expect(tabs.count(in: two) == 1, "the other window's list is its own")
        tabs.forget(two)
        #expect(tabs.reopen(in: two) == nil && tabs.count(in: two) == 0, "a closed window's tabs go with it")
    }

    /// A tab with no space to go back to is not kept, and the list keeps only the newest, as Chrome's 25.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1369"))
    func theListKeepsTheNewestAndOnlyTabsOfAWindow() {
        let space = UUID()
        var tabs = IncognitoClosedTabs()
        tabs.closed(ArchivedItem(archivedAt: Date(), reason: .manual, sourceSpaceID: nil, wasPinned: false,
                                 item: SidebarItem.tab("https://nowhere.example", title: "", parent: nil)))
        #expect(tabs.isEmpty)
        for n in 0..<(IncognitoClosedTabs.kept + 5) { tabs.closed(closed("https://\(n).example", in: space, at: Double(n))) }
        #expect(tabs.count(in: space) == IncognitoClosedTabs.kept)
        #expect(tabs.reopen(in: space)?.item.tab?.url == "https://\(IncognitoClosedTabs.kept + 4).example")
    }

    /// PR #1612: ⌘Z after Clear in an Incognito window brings back the rest of that Clear's tabs, newest first, and
    /// leaves tabs closed on their own, or by another Clear, for ⇧⌘T.
    @Test func undoTakesTheRestOfOneClearOnly() {
        let space = UUID(), batch = UUID(), other = UUID()
        func entry(_ url: String, _ id: UUID?) -> ArchivedItem {
            ArchivedItem(archivedAt: Date(), reason: .clear, sourceSpaceID: space, wasPinned: false,
                         item: SidebarItem.tab(url, title: "", parent: nil), clearBatchID: id)
        }
        var tabs = IncognitoClosedTabs()
        tabs.closed(entry("https://alone.example", nil))
        tabs.closed(entry("https://older-clear.example", other))
        tabs.closed(entry("https://a.example", batch))
        tabs.closed(entry("https://b.example", batch))
        tabs.closed(entry("https://c.example", batch))
        #expect(tabs.reopen(in: space)?.item.tab?.url == "https://c.example")
        #expect(tabs.remainingClearBatch(batch, in: space).compactMap(\.item.tab?.url) == ["https://b.example", "https://a.example"])
        #expect(tabs.count(in: space) == 2)
        #expect(tabs.remainingClearBatch(batch, in: space).isEmpty, "taken once")
        #expect(tabs.reopen(in: space)?.item.tab?.url == "https://older-clear.example")
        #expect(tabs.remainingClearBatch(other, in: space).isEmpty)
        #expect(tabs.reopen(in: space)?.item.tab?.url == "https://alone.example")
        #expect(tabs.remainingClearBatch(batch, in: UUID()).isEmpty, "an unknown window")
    }
}
