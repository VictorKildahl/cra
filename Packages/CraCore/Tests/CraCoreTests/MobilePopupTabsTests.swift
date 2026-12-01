import Foundation
import Testing
@testable import CraCore

struct MobilePopupTabsTests {
    /// A private popup and the tab that opened it stay open when an unrelated tab is picked, as every incognito tab now
    /// does until closed (asked for on 1 Dec 2026; before, leaving the popup's chain closed both).
    @Test func privatePopupsAndTheirOpenersStayOpenWhenLeft() {
        let first = MobileTab(url: "https://private.example/", lastActive: .distantPast, isIncognito: true)
        let second = MobileTab(url: "https://private.example/popup", lastActive: .distantPast, isIncognito: true)
        let unrelated = MobileTab(url: "https://public.example/", lastActive: .distantPast)
        var document = MobileTabsDocument(tabs: [first, second, unrelated], selected: second.id)
        document.select(unrelated.id, now: .distantFuture)
        #expect(document.tabs.map(\.id) == [first.id, second.id, unrelated.id])
        #expect(document.archived.isEmpty)
    }
}
