import Foundation
import Testing
@testable import CraCore

struct DeveloperAddressEditTests {
    private static let tab = UUID()
    private static let other = UUID()
    private static let url = "https://github.com/VictorKildahl/cra"

    /// Arc (giladgd's captures on #942): the click that focuses the developer bar's address lists nothing; the first
    /// change to the text opens the suggestions.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1736"))
    func suggestionsOpenWithTheFirstEdit() {
        #expect(!DeveloperAddressEdit.opensSuggestions(text: Self.url, startedWith: Self.url))
        #expect(DeveloperAddressEdit.opensSuggestions(text: Self.url + "a", startedWith: Self.url))
        #expect(DeveloperAddressEdit.opensSuggestions(text: "https://github.com/VictorKildahl/cr", startedWith: Self.url))
    }

    /// Arc keeps an edit on the bar when the keys go to the page without Return; Escape and Return leave nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1736"))
    func aBlurKeepsTheEditReturnAndEscapeDoNot() {
        let typed = Self.url + "aaaa"
        let kept = DeveloperAddressEdit.draft(after: .blur, text: typed, tabID: Self.tab, url: Self.url, shownURL: Self.url)
        #expect(kept == DeveloperAddressEdit.Draft(tabID: Self.tab, url: Self.url, text: typed))
        #expect(DeveloperAddressEdit.draft(after: .cancel, text: typed, tabID: Self.tab, url: Self.url, shownURL: Self.url) == nil)
        #expect(DeveloperAddressEdit.draft(after: .commit, text: typed, tabID: Self.tab, url: Self.url, shownURL: Self.url) == nil)
        // Nothing changed, or everything erased: the address again.
        #expect(DeveloperAddressEdit.draft(after: .blur, text: Self.url, tabID: Self.tab, url: Self.url, shownURL: Self.url) == nil)
        #expect(DeveloperAddressEdit.draft(after: .blur, text: " ", tabID: Self.tab, url: Self.url, shownURL: Self.url) == nil)
        // The address as shown (a Unicode host, #1148) is not an edit either.
        #expect(DeveloperAddressEdit.draft(after: .blur, text: "https://мысдобройодежды.рф/", tabID: Self.tab,
                                           url: "https://xn--d1acpjx3f.xn--p1ai/", shownURL: "https://мысдобройодежды.рф/") == nil)
        #expect(DeveloperAddressEdit.draft(after: .blur, text: typed, tabID: nil, url: Self.url, shownURL: Self.url) == nil)
    }

    /// Arc: switching to another tab and back shows the address again; so does the tab loading somewhere else.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1736"))
    func aTabSwitchOrALoadDropsTheEdit() {
        let draft = DeveloperAddressEdit.Draft(tabID: Self.tab, url: Self.url, text: Self.url + "aaaa")
        #expect(DeveloperAddressEdit.kept(draft, tabID: Self.tab, url: Self.url) == draft)
        #expect(DeveloperAddressEdit.kept(draft, tabID: Self.other, url: Self.url) == nil)
        #expect(DeveloperAddressEdit.kept(draft, tabID: Self.tab, url: Self.url + "/issues") == nil)
        #expect(DeveloperAddressEdit.kept(nil, tabID: Self.tab, url: Self.url) == nil)
    }
}
