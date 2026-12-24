import Testing
@testable import CraCore

/// Settings search (Discussion #1089): what a query finds, in what order, and where picking it goes.
@Suite struct SettingsSearchTests {
    private func entry(_ tab: SettingsTab, _ title: String, section: String = "", detail: String = "", marked: Bool = true,
                       keywords: String = "") -> SettingsEntry {
        SettingsEntry(tab: tab, section: section, title: title, detail: detail, marked: marked, keywords: keywords)
    }

    /// The character counts, not the key: "/" is ⇧7 on a Turkish or German keyboard.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2568"))
    func slashOpensTheSearch() {
        #expect(SettingsSearch.opens(typing: "/", modifiers: []))
        #expect(SettingsSearch.opens(typing: "/", modifiers: .shift))
        for held: KeyChord.Modifiers in [.command, .control, .option, [.command, .shift]] {
            #expect(!SettingsSearch.opens(typing: "/", modifiers: held))
        }
        for other in ["?", "7", "f", "", nil] {
            #expect(!SettingsSearch.opens(typing: other, modifiers: []))
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1089"))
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
    @Test(.bug("https://github.com/crabrowser/cra/issues/1678"))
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

    @Test(.bug("https://github.com/crabrowser/cra/issues/1089"))
    func caseAccentsAndPunctuationDontCount() {
        let rows = [entry(.privacy, "Block trackers", detail: "Uses uBlock Origin’s lists, no café tracking")]
        #expect(SettingsSearch.results(for: "cafe", in: rows).count == 1)
        #expect(SettingsSearch.results(for: "origins", in: rows).isEmpty)
        #expect(SettingsSearch.results(for: "  origin  ", in: rows).count == 1)
        #expect(SettingsSearch.results(for: "", in: rows).isEmpty)
        #expect(SettingsSearch.results(for: "  ", in: rows).isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1089"))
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

    @Test(.bug("https://github.com/crabrowser/cra/issues/1089"))
    func theTabsNameFindsItsRows() {
        let rows = [entry(.privacy, "Block trackers"), entry(.system, "Sound effects")]
        #expect(SettingsSearch.results(for: "privacy", in: rows).map(\.title) == ["Block trackers"])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1089"))
    func shortcutGlyphsAreWords() {
        let rows = [entry(.tabs, "⌘-click Expand opens in the tab"), entry(.tabs, "Expand on click")]
        #expect(SettingsSearch.results(for: "⌘", in: rows).map(\.title) == ["⌘-click Expand opens in the tab"])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1089"))
    func aRowWithTheSameTitleOnATabShowsOnce() {
        let rows = [entry(.system, "Sound effects"), entry(.system, "Sound effects", section: "Sounds")]
        #expect(SettingsSearch.results(for: "sound", in: rows).count == 1)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1089"))
    func pickingGoesToTheRowOrItsSection() {
        #expect(entry(.system, "Sound effects").target == "Sound effects")
        #expect(entry(.extensions, "Add Plugin…", section: "Plugins", marked: false).target == "Plugins")
        #expect(entry(.tabs, "Archive Little Windows after", marked: false).target == nil)
        // A title with a value spliced in ("…") can't be found on screen by its text; one ending in "…" can.
        #expect(entry(.tabs, "Open Little Window when I press … in any app").target == nil)
        #expect(entry(.tabs, "Air Traffic Control…").target == "Air Traffic Control…")
    }

    /// The generated index covers every tab and finds rows people look for by name.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1089"))
    func theIndexKnowsEveryTabAndCommonRows() {
        let tabs = Set(SettingsIndex.entries.map(\.tab))
        #expect(tabs == Set(SettingsTab.allCases))
        #expect(SettingsSearch.results(for: "peek").contains { $0.page == .views })
        #expect(SettingsSearch.results(for: "little window").first?.tab == .tabs)
        #expect(SettingsSearch.results(for: "plugin").contains { $0.tab == .extensions })
    }

    /// The rows that bring Dia's look or behavior, or work only for one that does, on whatever tab they sit.
    private static let diaRows: Set<String> = [
        "New tab opens", "Tab card on hover", "Colorful favorite outline", "Open folders on cards", "Site icons on folders",
        "More folder icons", "Group links you ⌘-click", "⌥⇧-click opens tab in group", "Tidy Group Names",
        "Add emoji to new tab groups", "Add color to new tab groups", "Glow on the page an agent controls",
        "Mark in the sidebar", "Show the side panel’s name above its page",
    ]

    /// The index as it was before keywords: what each search found then.
    private static let withoutKeywords = SettingsIndex.entries.map {
        SettingsEntry(tab: $0.tab, page: $0.page, section: $0.section, title: $0.title, detail: $0.detail, marked: $0.marked)
    }

    /// A search for "Dia" lists every Dia row, through a keyword Settings doesn't show. Before, it found only the two
    /// rows whose detail says "as in Dia", and Export Diagnostics…, which it still finds.
    @Test func aSearchForDiaListsEveryDiaRow() {
        #expect(Set(SettingsIndex.entries.filter { !$0.keywords.isEmpty }.map(\.title)) == Self.diaRows)
        #expect(SettingsIndex.entries.allSatisfy { $0.keywords.isEmpty || $0.keywords == "Dia" })
        let before = SettingsSearch.results(for: "Dia", in: Self.withoutKeywords).map(\.title)
        #expect(Set(SettingsSearch.results(for: "dia").map(\.title)) == Self.diaRows.union(before))
    }

    /// Keywords change no other search: every word Settings shows, its first one to three letters, and every title find
    /// what they found before. Only "d", "di" and "dia", which start "Dia", find more. A keyword can only add its row to
    /// a search, never move a row it found before, so the Dia rows are checked with every search, and the whole index
    /// with the one-letter searches, which fill the 60 results.
    @Test func everyOtherSearchFindsWhatItFoundBefore() {
        var queries = Set<String>()
        for e in SettingsIndex.entries {
            let shown = SettingsSearch.words([e.title, e.detail, e.section, e.page?.title ?? "", e.tab.title].joined(separator: " "))
            for word in shown {
                queries.insert(word)
                for n in 1...3 where word.count > n { queries.insert(String(word.prefix(n))) }
            }
            queries.insert(e.title)
        }
        let others = queries.filter { !SettingsSearch.words($0).contains { "dia".hasPrefix($0) } }
        #expect(others.count > 1000)
        let dia = SettingsIndex.entries.filter { Self.diaRows.contains($0.title) }
        let diaBefore = Self.withoutKeywords.filter { Self.diaRows.contains($0.title) }
        for query in others.sorted() {
            #expect(SettingsSearch.results(for: query, in: dia).map(\.title) == SettingsSearch.results(for: query, in: diaBefore).map(\.title),
                    "\(query)")
        }
        let place = { (e: SettingsEntry) in e.place.name + "/" + e.title }
        for letter in others.sorted() where letter.count == 1 {
            #expect(SettingsSearch.results(for: letter).map(place) == SettingsSearch.results(for: letter, in: Self.withoutKeywords).map(place),
                    "\(letter)")
        }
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

    /// Chinese puts no spaces between words, so a word in the middle of a title starts nothing.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func aChineseWordIsFoundAnywhereInTheText() {
        let entries = [
            SettingsEntry(tab: .general, section: "", title: "Open links in a new window", detail: "", marked: true),
            SettingsEntry(tab: .general, section: "", title: "Open in Cra", detail: "", marked: true),
            SettingsEntry(tab: .general, section: "", title: "Dark Mode", detail: "", marked: true),
        ]
        let hans = L10nCatalog(language: "zh-Hans", strings: [
            "Open links in a new window": "在新窗口中打开链接", "Open in Cra": "在Cra中打开", "Dark Mode": "深色模式"])
        let find = { (query: String) in L10n.using(hans) { SettingsSearch.results(for: query, in: entries).map(\.title) } }
        #expect(find("窗口") == ["Open links in a new window"])
        #expect(find("打开") == ["Open links in a new window", "Open in Cra"])
        #expect(find("模式") == ["Dark Mode"])
        // Words of both scripts next to each other are words of their own, and all of them have to be there.
        #expect(find("cra") == ["Open in Cra"])
        #expect(find("cra中") == ["Open in Cra"])
        #expect(find("窗口模式").isEmpty)
        // English still matches only from a word's start.
        #expect(find("ark").isEmpty)
        #expect(find("dark") == ["Dark Mode"])
    }

    /// Thai and Japanese put no spaces between words either.
    @Test(.bug("https://github.com/crabrowser/cra/discussions/240"))
    func soIsAWordInJapaneseAndThai() {
        let entries = [SettingsEntry(tab: .general, section: "", title: "Open in a new window", detail: "", marked: true)]
        for (language, title, word) in [("ja", "新しいウインドウで開く", "ウインドウ"), ("th", "เปิดในหน้าต่างใหม่", "หน้าต่าง")] {
            L10n.using(L10nCatalog(language: language, strings: ["Open in a new window": title])) {
                #expect(SettingsSearch.results(for: word, in: entries).count == 1, "\(language)")
            }
        }
    }
}
