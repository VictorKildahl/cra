import CraCore
import Foundation
import Testing

/// The Arc import brings Arc's ⌘T memory (GitHub #1726): what was picked for each text typed in Arc's bar.
/// Fixtures/arc-command-bar-ranking.json is a made-up StorableCommandBarAdditionalRanking.json in Arc's shape:
/// `dataByProfile` as the `[profile, data, …]` array Arc writes, Default's picks as an object and Profile 2's as
/// flat pairs, with each kind of pick and the rows a damaged file can hold. arc-command-bar-ranking-dict.json has
/// `dataByProfile` as an object.
struct ImportedCommandBarPicksTests {
    typealias Pick = ImportedCommandBarPicks.Pick

    /// 1 November 2026 00:00 UTC, in Arc's seconds since 2001.
    static let t: TimeInterval = 815_184_000

    static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")))
    }

    static func picks(_ name: String) throws -> [Pick] { ImportedCommandBarPicks.picks(fromArcRanking: try fixture(name)) }

    func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: Self.t + seconds) }

    func page(_ query: String, _ url: String, at seconds: TimeInterval?) -> Pick {
        Pick(query: query, url: url, selectedAt: seconds.map(at), kind: .page)
    }

    func sorted(_ picks: [Pick]) -> [Pick] { picks.sorted { ($0.query, $0.url) < ($1.query, $1.url) } }

    /// Both profiles' picks that have a web address: pages and tabs, and searches marked as such. A search typed with
    /// no address, a file: or chrome: page, an address with a space, a command, an empty text and what a damaged file
    /// holds (an archetype that is no object, a text that is no string, a text without its pick) stay behind.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func picksReadFromArcFile() throws {
        let picks = try Self.picks("arc-command-bar-ranking")
        let byQuery = Dictionary(grouping: picks, by: \.query)
        #expect(Set(byQuery.keys) == ["gh", "  GitHub ", "td", "inbox", "weather", "recipes", "flights", "nodate", "shared", "wk", "or"])
        #expect(picks.count == 12, "shared is in both profiles")
        #expect(byQuery["gh"] == [page("gh", "https://example.test/repos", at: 0)], "selectedAt is in seconds since 2001")
        #expect(byQuery["  GitHub "]?.map(\.kind) == [.page] && byQuery["td"]?.map(\.kind) == [.page], "a typed address and a top domain are pages")
        #expect(byQuery["inbox"] == [Pick(query: "inbox", url: "https://mail.example.test/inbox", selectedAt: at(180), kind: .tab)],
                "a tab comes as its page's address; Arc's tab id stays behind")
        for search in ["weather", "recipes", "flights"] {
            #expect(byQuery[search]?.map(\.kind) == [.search], "\(search)")
        }
        #expect(byQuery["nodate"]?.count == 1 && byQuery["nodate"]?.first?.selectedAt == nil, "a pick without its date still comes")
        #expect(byQuery["wk"]?.first?.url == "https://work.example.test/" && byQuery["or"]?.first?.url == "https://example.test/original",
                "the address also comes from the row's own associatedValues, or its originalURL when its url is empty")
        #expect(Set(byQuery["shared"]?.map(\.url) ?? []) == ["https://example.test/shared-old", "https://example.test/shared-new"])
    }

    /// Two reads of one file give the same list, whatever order its objects come out of JSONSerialization in: an import's
    /// plan is compared whole (StoreTests.arcItemListedTwice). Newest first, undated last, then by text and address.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func picksComeInOneOrder() throws {
        func pick(_ url: String, at seconds: Int?) -> String {
            let at = seconds.map { "\"selectedAt\": \(Int(Self.t) + $0), " } ?? ""
            return "{\(at)\"archetype\": {\"type\": \"chromiumArchetype\", \"associatedValues\": {\"associatedValue0\": "
                + "{\"type\": \"chromiumHistory\", \"url\": \"\(url)\"}}}}"
        }
        let x = pick("https://example.test/x", at: 60), xb = pick("https://example.test/x-b", at: 60)
        let y = pick("https://example.test/y", at: 60), z = pick("https://example.test/z", at: nil), w = pick("https://example.test/w", at: 120)
        let files = [
            #"{"dataByProfile": [{"default": true}, {"queriesToSelectedArchetype": {"x": \#(x), "y": \#(y), "z": \#(z)}}, {"custom": {}}, {"queriesToSelectedArchetype": ["w", \#(w), "x", \#(xb)]}]}"#,
            #"{"dataByProfile": [{"custom": {}}, {"queriesToSelectedArchetype": ["x", \#(xb), "w", \#(w)]}, {"default": true}, {"queriesToSelectedArchetype": {"z": \#(z), "y": \#(y), "x": \#(x)}}]}"#,
            #"{"dataByProfile": {"Profile 2": {"queriesToSelectedArchetype": {"x": \#(xb), "w": \#(w)}}, "Default": {"queriesToSelectedArchetype": {"y": \#(y), "z": \#(z), "x": \#(x)}}}}"#,
        ]
        let reads = files.map { ImportedCommandBarPicks.picks(fromArcRanking: Data($0.utf8)) }
        #expect(reads[0].map(\.url) == ["https://example.test/w", "https://example.test/x", "https://example.test/x-b",
                                        "https://example.test/y", "https://example.test/z"])
        for read in reads { #expect(read == reads[0], "\(read.map(\.url))") }
        #expect(try Self.picks("arc-command-bar-ranking").map(\.query)
                == ["or", "wk", "shared", "shared", "flights", "recipes", "weather", "inbox", "td", "  GitHub ", "gh", "nodate"])
        #expect(try Self.picks("arc-command-bar-ranking") == Self.picks("arc-command-bar-ranking"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func dictFormProfilesParse() throws {
        let fromPairs = try Self.picks("arc-command-bar-ranking")
            .filter { ["gh", "inbox", "weather"].contains($0.query) || $0.url == "https://example.test/shared-new" }
        #expect(fromPairs.count == 4)
        #expect(sorted(try Self.picks("arc-command-bar-ranking-dict")) == sorted(fromPairs), "dataByProfile as an object reads the same")
    }

    /// An imported pick is stored under the key Cra stores its own under (SidebarStore.recordQuerySelection), so ⌘T
    /// finds it where it finds Cra's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func keyMatchesRecordQuerySelection() throws {
        for typed in ["  GitHub ", "GitHub", "gItHuB", "\tnews\t", "\u{200B}docs\u{200B}", " a b ", "ÉCOLE", "   ", ""] {
            // recordQuerySelection's own expression.
            #expect(ImportedCommandBarPicks.key(typed) == typed.lowercased().trimmingCharacters(in: .whitespaces), "\(typed.debugDescription)")
        }
        #expect(ImportedCommandBarPicks.key("  GitHub ") == "github")
        #expect(try Self.picks("arc-command-bar-ranking").allSatisfy { !ImportedCommandBarPicks.key($0.query).isEmpty })
        let blank = [page("   ", "https://example.test/blank", at: 0), page("", "https://example.test/empty", at: 0)]
        #expect(ImportedCommandBarPicks.merging(blank, into: RankingData()) == RankingData(), "an empty text is never a key")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func craPicksWin() {
        let mine = RankingData(queriesToSelected: ["gh": "https://example.test/mine", "news": "https://example.test/news"])
        let arc = [page("GH", "https://example.test/repos", at: 600), page("news ", "https://example.test/news", at: 600),
                   page("cal", "https://example.test/calendar", at: 0)]
        let merged = ImportedCommandBarPicks.merging(arc, into: mine)
        #expect(merged.queriesToSelected == ["gh": "https://example.test/mine", "news": "https://example.test/news", "cal": "https://example.test/calendar"],
                "Cra's own pick for a text stays, whichever page Arc picked for it; only a text Cra has none for comes")
    }

    /// Cra keeps 500 picks: Arc's fill the room left, the newest first. Searches never come, and a ranking already past
    /// the cap (an old file) gains nothing and loses nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func capFillsNewestFirst() {
        let cap = ImportedCommandBarPicks.cap
        #expect(cap == 500)
        func own(_ n: Int) -> RankingData {
            RankingData(queriesToSelected: Dictionary(uniqueKeysWithValues: (0..<n).map { ("cra\($0)", "https://example.test/cra/\($0)") }))
        }
        let arc = [page("oldest", "https://example.test/1", at: 0), page("undated", "https://example.test/2", at: nil),
                   page("middle", "https://example.test/3", at: 200),
                   Pick(query: "newer", url: "https://example.test/4", selectedAt: at(300), kind: .tab),
                   page("newest", "https://example.test/5", at: 400),
                   Pick(query: "search", url: "https://search.example.test/?q=search", selectedAt: at(500), kind: .search)]
        func added(room: Int) -> Set<String> {
            let ranking = own(cap - room)
            let merged = ImportedCommandBarPicks.merging(arc, into: ranking)
            #expect(merged.queriesToSelected.count <= cap)
            #expect(ranking.queriesToSelected.allSatisfy { merged.queriesToSelected[$0.key] == $0.value })
            return Set(merged.queriesToSelected.keys).subtracting(ranking.queriesToSelected.keys)
        }
        #expect(added(room: 3) == ["newest", "newer", "middle"], "the newest fill the room, a tab pick with the pages")
        #expect(added(room: 4) == ["newest", "newer", "middle", "oldest"], "an undated pick comes after every dated one")
        #expect(added(room: 6) == ["newest", "newer", "middle", "oldest", "undated"], "a search never comes, though it is the newest")
        #expect(added(room: 0).isEmpty)
        let over = own(cap + 20)
        #expect(ImportedCommandBarPicks.merging(arc, into: over) == over)
    }

    /// One text picked in two profiles, or typed as "GitHub" and "github": the newest pick counts, and at the same
    /// moment a page before a tab, whatever order the profiles are read in.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func collisionsNewestWins() throws {
        let picks = [page("shared", "https://example.test/old", at: 0), page("Shared", "https://example.test/new", at: 60),
                     page(" SHARED", "https://example.test/undated", at: nil)]
        for order in [picks, picks.reversed()] {
            #expect(ImportedCommandBarPicks.merging(order, into: RankingData()).queriesToSelected == ["shared": "https://example.test/new"])
        }
        let tie = [Pick(query: "mail", url: "https://example.test/tab", selectedAt: at(0), kind: .tab), page("Mail", "https://example.test/page", at: 0)]
        for order in [tie, tie.reversed()] {
            #expect(ImportedCommandBarPicks.merging(order, into: RankingData()).queriesToSelected == ["mail": "https://example.test/page"])
        }
        let twins = [page("docs", "https://example.test/docs/b", at: 0), page("Docs", "https://example.test/docs/a", at: 0)]
        for order in [twins, twins.reversed()] {
            #expect(ImportedCommandBarPicks.merging(order, into: RankingData()).queriesToSelected == ["docs": "https://example.test/docs/a"],
                    "two pages picked at the same moment: the first address, not the one read first")
        }
        let fromFile = ImportedCommandBarPicks.merging(try Self.picks("arc-command-bar-ranking"), into: RankingData())
        #expect(fromFile.queriesToSelected == [
            "gh": "https://example.test/repos", "github": "https://example.test/github", "td": "https://top.example.test/",
            "inbox": "https://mail.example.test/inbox", "nodate": "https://example.test/undated", "shared": "https://example.test/shared-new",
            "wk": "https://work.example.test/", "or": "https://example.test/original",
        ], "Profile 2's newer pick for shared wins over Default's")
    }

    /// Arc's tab ids (recentlySwitchedToTabs) and command keys (typeTravelUsage) mean nothing in Cra: what Cra keeps of
    /// its own comes back as it was, and importing again adds nothing.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func everythingElseUntouched() throws {
        let tab = try #require(UUID(uuidString: "D0000000-0000-0000-0000-000000000001"))
        let ranking = RankingData(recentlySwitchedToTabs: [tab: [at(0), at(10)]], queriesToSelected: ["gh": "https://example.test/mine"],
                                  commandUsage: ["newTab": 4])
        let picks = try Self.picks("arc-command-bar-ranking")
        let merged = ImportedCommandBarPicks.merging(picks, into: ranking)
        #expect(merged.queriesToSelected.count == 8 && merged.queriesToSelected["gh"] == "https://example.test/mine")
        #expect(merged.recentlySwitchedToTabs == ranking.recentlySwitchedToTabs && merged.commandUsage == ranking.commandUsage)
        #expect(ImportedCommandBarPicks.merging(picks, into: merged) == merged, "importing Arc again adds nothing")
        #expect(ImportedCommandBarPicks.merging([], into: ranking) == ranking)
    }

    /// The file comes from another app and the fuzzer mangles the Arc fixture's: whatever it holds, the import reads
    /// what it can and goes on.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func garbageNeverThrows() throws {
        let file = try Self.fixture("arc-command-bar-ranking")
        let garbage = [
            Data(), Data("not json".utf8), Data("[1, 2]".utf8), Data(#"{"dataByProfile": 7}"#.utf8),
            Data(#"{"dataByProfile": [7, "x", null, [1], {"default": true}]}"#.utf8),
            Data(#"{"dataByProfile": {"Default": {"queriesToSelectedArchetype": 7}}}"#.utf8),
            Data(#"{"dataByProfile": {"Default": {"queriesToSelectedArchetype": {"gh": {"selectedAt": "x", "archetype": {"type": "tab", "associatedValues": {"associatedValue0": {"url": 7}}}}}}}}"#.utf8),
            file.prefix(file.count / 2),
        ]
        for data in garbage {
            #expect(ImportedCommandBarPicks.picks(fromArcRanking: data).isEmpty, "\(String(decoding: data.prefix(80), as: UTF8.self))")
        }
    }
}
