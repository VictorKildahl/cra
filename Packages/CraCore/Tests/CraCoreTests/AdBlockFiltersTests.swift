import CraCore
import Foundation
import Testing

/// Edit Ad Block Filters… (Duro on Discord, 23 Dec 2026: adding a filter meant Settings ▸ Privacy ▸ Block lists ▸
/// Advanced…, a scroll to the bottom and Edit…): where the command goes, and what its editor opens with and keeps.
struct AdBlockFiltersTests {
    /// The filters of the blocker in use: Cra's My filters, uBlock Origin's own page of the copy that runs, or, with
    /// uBlock Origin chosen and not installed, the row that installs it.
    @Test func theCommandOpensTheFiltersOfTheBlockerInUse() {
        for copies in [UBlockOrigin.Copies.none, .current, .old, .both] {
            #expect(AdBlockFilters.destination(for: .cra, copies: copies) == .myFilters, "\(copies)")
        }
        let current = AdBlockFilters.Destination.page("chrome-extension://\(UBlockOrigin.extensionID)/dashboard.html#1p-filters.html")
        #expect(AdBlockFilters.destination(for: .uBlockOrigin, copies: .current) == current)
        #expect(AdBlockFilters.destination(for: .uBlockOrigin, copies: .both) == current, "the old copy is off next to the new one")
        #expect(AdBlockFilters.destination(for: .uBlockOrigin, copies: .old)
            == .page("chrome-extension://\(UBlockOrigin.webStoreID)/dashboard.html#1p-filters.html"))
        #expect(AdBlockFilters.destination(for: .uBlockOrigin, copies: .none) == .adBlockerSetting)
    }

    /// The editor opens with the cursor after the last filter: on a line of its own, so what is typed never joins it.
    @Test func theEditorOpensOnANewLine() {
        #expect(AdBlockFilters.draft(of: nil) == "")
        #expect(AdBlockFilters.draft(of: "") == "")
        #expect(AdBlockFilters.draft(of: "||ads.example^") == "||ads.example^\n")
        #expect(AdBlockFilters.draft(of: "||ads.example^\n") == "||ads.example^\n")
        #expect(AdBlockFilters.draft(of: "a.example\nb.example") == "a.example\nb.example\n")
    }

    /// What is kept: the filters without the empty line the editor added, and nothing at all for an empty editor.
    @Test func savingKeepsTheFiltersOnly() {
        #expect(AdBlockFilters.saved(from: "||ads.example^\n") == "||ads.example^")
        #expect(AdBlockFilters.saved(from: "! mine\n\n||ads.example^\n\n") == "! mine\n\n||ads.example^")
        #expect(AdBlockFilters.saved(from: "") == nil)
        #expect(AdBlockFilters.saved(from: " \n\n ") == nil)
    }

    /// Opened and closed with nothing typed is no change, whatever the saved text ends with.
    @Test func onlyWhatWasTypedIsAChange() {
        for saved in [nil, "", "||ads.example^", "||ads.example^\n"] {
            #expect(!AdBlockFilters.isChanged(AdBlockFilters.draft(of: saved), from: saved), "\(saved ?? "nil")")
        }
        #expect(AdBlockFilters.isChanged("||ads.example^\nb.example", from: "||ads.example^"))
        #expect(AdBlockFilters.isChanged("", from: "||ads.example^"))
        #expect(AdBlockFilters.isChanged("b.example", from: nil))
    }
}
