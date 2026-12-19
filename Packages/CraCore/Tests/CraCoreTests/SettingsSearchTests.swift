import Testing
@testable import CraCore

/// Settings search (Discussion #1089): what a query finds, in what order, and where picking it goes.
@Suite struct SettingsSearchTests {
    private func entry(_ tab: SettingsTab, _ title: String, section: String = "", detail: String = "", marked: Bool = true,
                       keywords: String = "") -> SettingsEntry {
        SettingsEntry(tab: tab, section: section, title: title, detail: detail, marked: marked, keywords: keywords)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func everyWordStartsAWord() {
        let rows = [entry(.design, "Switch to Dark Mode"), entry(.system, "Bookmarks bar")]
        #expect(SettingsSearch.results(for: "dark", in: rows).map(\.title) == ["Switch to Dark Mode"])
        #expect(SettingsSearch.results(for: "DARK mo", in: rows).map(\.title) == ["Switch to Dark Mode"])
        // "ark" is inside "Dark" and "Bookmarks" but starts no word.
        #expect(SettingsSearch.results(for: "ark", in: rows).isEmpty)
        // Every word has to be found: "dark bookmarks" is in neither row alone.
        #expect(SettingsSearch.results(for: "dark bookmarks", in: rows).isEmpty)
    }

    /// #1678: someone who writes "favourites" looked for Share Favorites across Spaces and found nothing, because
    /// every word has to start a word of the entry. British spellings find Settings' American ones.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1678"))
    func britishSpellingsFindTheirSettings() {
        #expect(SettingsSearch.results(for: "favourites").map(\.title).contains("Share Favorites across Spaces"))
        #expect(SettingsSearch.results(for: "share favourite").first?.title == "Share Favorites across Spaces")
        let rows = [entry(.design, "Accent color"), entry(.tabs, "Link behavior"), entry(.design, "Gray icons"),
                    entry(.system, "Customize toolbar"), entry(.design, "Centered title")]
        #expect(SettingsSearch.results(for: "colour", in: rows).map(\.title) == ["Accent color"])
        #expect(SettingsSearch.results(for: "Behaviour", in: rows).map(\.title) == ["Link behavior"])
        #expect(SettingsSearch.results(for: "grey", in: rows).map(\.title) == ["Gray icons"])
        #expect(SettingsSearch.results(for: "customise", in: rows).map(\.title) == ["Customize toolbar"])
        #expect(SettingsSearch.results(for: "centred", in: rows).map(\.title) == ["Centered title"])
        // Only whole spellings change: "our" and "hour" stay what they are.
        #expect(SettingsSearch.results(for: "our", in: [entry(.tabs, "Your tabs"), entry(.tabs, "Our tabs")]).map(\.title) == ["Our tabs"])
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
            entry(.tabs, "Open links in the background", detail: "A peek at the page first"),
            entry(.tabs, "Archive after", section: "Peek"),
            entry(.tabs, "Peek at links to other sites"),
            entry(.tabs, "Peek at links to other sites in every tab"),
        ]
        #expect(SettingsSearch.results(for: "peek", in: rows).map(\.title) == [
            "Peek at links to other sites", "Peek at links to other sites in every tab",
            "Archive after", "Open links in the background",
        ])
    }

    /// A keyword, which Settings doesn't show, finds its row the way a word of the row's detail does.
    @Test func aKeywordFindsItsRowAsADetailDoes() {
        let rows = [entry(.tabs, "Group links you ⌘-click", keywords: "Dia"), entry(.system, "Export Diagnostics…"),
                    entry(.system, "Sound effects", detail: "Plays a sound")]
        #expect(SettingsSearch.results(for: "DIA", in: rows).map(\.title) == ["Export Diagnostics…", "Group links you ⌘-click"])
        #expect(SettingsSearch.results(for: "dia group", in: rows).map(\.title) == ["Group links you ⌘-click"])
        #expect(SettingsSearch.results(for: "sound", in: rows).map(\.title) == ["Sound effects"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func theTabsNameFindsItsRows() {
        let rows = [entry(.privacy, "Block trackers"), entry(.system, "Sound effects")]
        #expect(SettingsSearch.results(for: "privacy", in: rows).map(\.title) == ["Block trackers"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func shortcutGlyphsAreWords() {
        let rows = [entry(.tabs, "⌘-click Expand opens in the tab"), entry(.tabs, "Expand on click")]
        #expect(SettingsSearch.results(for: "⌘", in: rows).map(\.title) == ["⌘-click Expand opens in the tab"])
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func aRowWithTheSameTitleOnATabShowsOnce() {
        let rows = [entry(.system, "Sound effects"), entry(.system, "Sound effects", section: "Sounds")]
        #expect(SettingsSearch.results(for: "sound", in: rows).count == 1)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func pickingGoesToTheRowOrItsSection() {
        #expect(entry(.system, "Sound effects").target == "Sound effects")
        #expect(entry(.extensions, "Add Plugin…", section: "Plugins", marked: false).target == "Plugins")
        #expect(entry(.tabs, "Archive Little Windows after", marked: false).target == nil)
        // A title with a value spliced in ("…") can't be found on screen by its text; one ending in "…" can.
        #expect(entry(.tabs, "Open Little Window when I press … in any app").target == nil)
        #expect(entry(.tabs, "Air Traffic Control…").target == "Air Traffic Control…")
    }

    /// The generated index covers every tab and finds rows people look for by name.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1089"))
    func theIndexKnowsEveryTabAndCommonRows() {
        let tabs = Set(SettingsIndex.entries.map(\.tab))
        #expect(tabs == Set(SettingsTab.allCases))
        #expect(SettingsSearch.results(for: "peek").contains { $0.page == .views })
        #expect(SettingsSearch.results(for: "little window").first?.tab == .tabs)
        #expect(SettingsSearch.results(for: "plugin").contains { $0.tab == .extensions })
    }

    /// Top-of-pane card entries and the bottom guide link sit outside any SettingsHeader section,
    /// card subview buttons carry their section header, and the JavaScript switch indexes its gated capabilities.
    @Test func agentsEntriesKeepAccurateSectionsAndKeywords() {
        for title in ["Profiles agents can access", "Allow local agents to control Cra", "How agents use Cra"] {
            let entry = SettingsIndex.entries.first { $0.page == .agents && $0.title == title }
            #expect(entry?.section == "", "\(title) should not inherit a section header")
        }
        for title in ["Copy MCP Configuration", "Remove Cra from …", "Show Settings File in Finder"] {
            let entry = SettingsIndex.entries.first { $0.page == .agents && $0.title == title }
            #expect(entry?.section == "Connect an agent", "\(title) belongs under Connect an agent")
            #expect(entry?.target == "Connect an agent", "\(title) should resolve to a scroll target")
        }
        for query in ["network", "bodies", "network bodies", "headers", "mocks"] {
            let hits = SettingsSearch.results(for: query)
            #expect(hits.contains { $0.page == .agents && $0.section == "What agents may do" && $0.title == "Let agents run JavaScript in pages" },
                    "query '\(query)' should find Let agents run JavaScript in pages")
        }
        let accessRows = SettingsIndex.entries.filter { $0.page == .agents && $0.section == "What agents may do" && $0.marked }
        for row in accessRows {
            #expect(SettingsGate.gate(titled: row.title) != nil, "\(row.title) should have a matching SettingsGate")
        }
    }
}
