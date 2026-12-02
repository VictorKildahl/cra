import Testing
@testable import CraCore

/// Settings search (Discussion #1089): what a query finds, in what order, and where picking it goes.
@Suite struct SettingsSearchTests {
    private func entry(_ tab: SettingsTab, _ title: String, section: String = "", detail: String = "", marked: Bool = true) -> SettingsEntry {
        SettingsEntry(tab: tab, section: section, title: title, detail: detail, marked: marked)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func everyWordStartsAWord() {
        let rows = [entry(.general, "Switch to Dark Mode"), entry(.advanced, "Bookmarks bar")]
        #expect(SettingsSearch.results(for: "dark", in: rows).map(\.title) == ["Switch to Dark Mode"])
        #expect(SettingsSearch.results(for: "DARK mo", in: rows).map(\.title) == ["Switch to Dark Mode"])
        // "ark" is inside "Dark" and "Bookmarks" but starts no word.
        #expect(SettingsSearch.results(for: "ark", in: rows).isEmpty)
        // Every word has to be found: "dark bookmarks" is in neither row alone.
        #expect(SettingsSearch.results(for: "dark bookmarks", in: rows).isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func caseAccentsAndPunctuationDontCount() {
        let rows = [entry(.privacy, "Block trackers", detail: "Uses uBlock Origin’s lists, no café tracking")]
        #expect(SettingsSearch.results(for: "cafe", in: rows).count == 1)
        #expect(SettingsSearch.results(for: "origins", in: rows).isEmpty)
        #expect(SettingsSearch.results(for: "  origin  ", in: rows).count == 1)
        #expect(SettingsSearch.results(for: "", in: rows).isEmpty)
        #expect(SettingsSearch.results(for: "  ", in: rows).isEmpty)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func titlesRankAboveSectionsAboveDetails() {
        let rows = [
            entry(.links, "Open links in the background", detail: "A peek at the page first"),
            entry(.links, "Archive after", section: "Peek"),
            entry(.links, "Peek at links to other sites"),
            entry(.links, "Peek at links to other sites in every tab"),
        ]
        #expect(SettingsSearch.results(for: "peek", in: rows).map(\.title) == [
            "Peek at links to other sites", "Peek at links to other sites in every tab",
            "Archive after", "Open links in the background",
        ])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func theTabsNameFindsItsRows() {
        let rows = [entry(.privacy, "Block trackers"), entry(.general, "Sound effects")]
        #expect(SettingsSearch.results(for: "privacy", in: rows).map(\.title) == ["Block trackers"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func shortcutGlyphsAreWords() {
        let rows = [entry(.links, "⌘-click Expand opens in the tab"), entry(.links, "Expand on click")]
        #expect(SettingsSearch.results(for: "⌘", in: rows).map(\.title) == ["⌘-click Expand opens in the tab"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func aRowWithTheSameTitleOnATabShowsOnce() {
        let rows = [entry(.general, "Sound effects"), entry(.general, "Sound effects", section: "Sounds")]
        #expect(SettingsSearch.results(for: "sound", in: rows).count == 1)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func pickingGoesToTheRowOrItsSection() {
        #expect(entry(.general, "Sound effects").target == "Sound effects")
        #expect(entry(.extensions, "Add Plugin…", section: "Plugins", marked: false).target == "Plugins")
        #expect(entry(.links, "Archive Little Windows after", marked: false).target == nil)
        // A title with a value spliced in ("…") can't be found on screen by its text; one ending in "…" can.
        #expect(entry(.links, "Open Little Window when I press … in any app").target == nil)
        #expect(entry(.general, "Air Traffic Control…").target == "Air Traffic Control…")
    }

    /// The generated index covers every tab and finds rows people look for by name.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func theIndexKnowsEveryTabAndCommonRows() {
        let tabs = Set(SettingsIndex.entries.map(\.tab))
        #expect(tabs == Set(SettingsTab.allCases))
        #expect(SettingsSearch.results(for: "peek").contains { $0.tab == .links })
        #expect(SettingsSearch.results(for: "little window").first?.tab == .links)
        #expect(SettingsSearch.results(for: "plugin").contains { $0.tab == .extensions })
    }
}
