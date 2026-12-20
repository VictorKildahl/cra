import CraCore
import Foundation
import Testing

struct CommandBarRankingTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// GitHub #617: the empty bar sorted every tab by last activity to take seven. The bounded pick gives
    /// the same seven, in the same order (latest first, ties as given), without sorting 5,000.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/617"))
    func theMostRecentSevenAreTheSortedSeven() {
        var rng = SystemRandomNumberGenerator()
        let items = (0..<5000).map { i in (id: i, date: now.addingTimeInterval(-Double(Int.random(in: 0..<300, using: &rng)) * 60)) }
        let sorted = items.sorted { $0.date > $1.date }.prefix(7).map(\.id)
        #expect(CommandBarRanking.mostRecent(items, count: 7, date: \.date).map(\.id) == Array(sorted))
        // Ties keep their given order, as the stable sort did.
        let tied = (0..<10).map { (id: $0, date: now) }
        #expect(CommandBarRanking.mostRecent(tied, count: 3, date: \.date).map(\.id) == [0, 1, 2])
        #expect(CommandBarRanking.mostRecent([(id: 0, date: now)], count: 7, date: \.date).map(\.id) == [0])
        #expect(CommandBarRanking.mostRecent(tied, count: 0, date: \.date).isEmpty)
    }

    /// The same boosts as before, from one clock reading per keystroke.
    @Test func recencyAndSwitchesFromOneNow() {
        #expect(CommandBarRanking.recencyBoost(age: nil) == 0)
        #expect(CommandBarRanking.recencyBoost(age: 60) == 30)
        #expect(CommandBarRanking.recencyBoost(age: 1800) == 22)
        #expect(CommandBarRanking.recencyBoost(age: 7200) == 14)
        #expect(CommandBarRanking.recencyBoost(age: 3 * 86400) == 7)
        #expect(CommandBarRanking.recencyBoost(age: 8 * 86400) == 0)
        let switches = (0..<15).map { now.addingTimeInterval(-Double($0) * 3600) } + [now.addingTimeInterval(-8 * 86400)]
        #expect(CommandBarRanking.recentSwitches(switches, now: now) == 10)
        #expect(CommandBarRanking.recentSwitches([now.addingTimeInterval(-8 * 86400)], now: now) == 0)
        #expect(CommandBarRanking.recentSwitches(nil, now: now) == 0)
    }

    @Test func switchesExpireAtTheWindowBoundary() {
        let cutoff = now.addingTimeInterval(-CommandBarRanking.switchWindow)
        let fresh = cutoff.addingTimeInterval(1)
        let tab = UUID()
        let dates = [fresh, cutoff, cutoff.addingTimeInterval(-1)]
        var ranking = RankingData(recentlySwitchedToTabs: [tab: dates, UUID(): [cutoff], UUID(): []])
        #expect(CommandBarRanking.recentSwitches(dates, now: now) == 1)
        CommandBarRanking.pruneExpiredSwitches(in: &ranking, now: now)
        #expect(ranking.recentlySwitchedToTabs == [tab: [fresh]])
    }

    @Test func pruningPersistedSwitchesPreservesRanking() throws {
        let tab = UUID(), stale = UUID()
        let expired = now.addingTimeInterval(-CommandBarRanking.switchWindow - 1)
        let fresh = (0..<12).map { now.addingTimeInterval(-Double($0)) }
        let original = RankingData(recentlySwitchedToTabs: [tab: [expired] + fresh, stale: [expired]],
                                   queriesToSelected: ["ex": "https://example.test"], commandUsage: ["settings": 3])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded = try decoder.decode(RankingData.self, from: encoder.encode(original))
        CommandBarRanking.pruneExpiredSwitches(in: &loaded, now: now)
        let saved = try decoder.decode(RankingData.self, from: encoder.encode(loaded))
        #expect(saved.recentlySwitchedToTabs == [tab: fresh])
        #expect(saved.queriesToSelected == original.queriesToSelected)
        #expect(saved.commandUsage == original.commandUsage)
        for (id, dates) in original.recentlySwitchedToTabs {
            #expect(CommandBarRanking.recentSwitches(saved.recentlySwitchedToTabs[id], now: now)
                    == CommandBarRanking.recentSwitches(dates, now: now))
        }
    }

    /// Arc lists the space whose name starts with the typed text first and selects it: "finan" with a space called
    /// FINANCE. Cra's rows are ranked first, and an archived "… Financial …" page outscored "Switch to FINANCE", so
    /// the space never led. Rows are given in rank order, nil for a row that switches to no space.
    /// A ranked row, for `namedCommand`: a page, or a command scored at `score` whose name the text may start.
    struct Row { var command = false; var score = 100.0; var startsName = false }

    /// "dar" with Dark Reader installed: darkreader.org completed the text, two Chrome Web Store pages and an archived help
    /// tab outranked "Extension: Dark Reader" (80, the start of its name), and the bar's five rows showed only pages and
    /// the typed search. Arc lists the extension. The command goes right under the typed row, above the pages; with
    /// nothing completing it goes first.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1775"))
    func aCommandTheTextStartsGoesAboveThePages() {
        let rows = [Row(), Row(), Row(), Row(), Row(), Row(command: true, score: 80, startsName: true)]
        func named(_ r: Row) -> Bool { r.command && r.score >= 68 }
        let index = CommandBarRanking.namedCommand("dar", in: rows, named: named, startsName: \.startsName)
        #expect(index == 5)
        #expect(CommandBarRanking.firstRow("dar", space: nil, completion: 0, command: index != nil) == .completion(0))
        #expect(CommandBarRanking.namedCommandSlot(.completion(0)) == 2)
        #expect(CommandBarRanking.firstRow("dark", space: nil, completion: nil, command: index != nil) == .command)
        #expect(CommandBarRanking.namedCommandSlot(.command) == 0)
        // Two letters start too many names to lift one over the pages.
        #expect(CommandBarRanking.namedCommand("da", in: rows, named: named, startsName: \.startsName) == nil)
        // A command that only has a later word starting with the text stays where it ranked.
        let later = [Row(), Row(command: true, score: 68)]
        #expect(CommandBarRanking.namedCommand("dar", in: later, named: named, startsName: \.startsName) == nil)
        // The top row named by the text leads as before, from any length ("sett", Settings).
        let top = [Row(command: true, score: 80, startsName: true), Row()]
        #expect(CommandBarRanking.namedCommand("se", in: top, named: named, startsName: \.startsName) == 0)
        // A space's lead and the typed row keep the command where it ranked.
        #expect(CommandBarRanking.namedCommandSlot(.space(1)) == nil)
        #expect(CommandBarRanking.namedCommandSlot(.typed) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/911"))
    func aSpaceTheTextStartsLeads() {
        let rows: [String?] = [nil, nil, "FINANCE", nil]
        #expect(CommandBarRanking.leadingSpace("finan", in: rows, spaceTitle: { $0 }) == 2)
        #expect(CommandBarRanking.leadingSpace("finance", in: rows, spaceTitle: { $0 }) == 2)
    }

    /// With spaces RNDM and RNDM EU and a tab on rndm-ad…, "rndm" listed the tab first, completed the text to its
    /// address, and showed no "Focus on" row: the completing row took the first place before the space was tried, and
    /// the space's row ranked below the five shown. The space goes first and is selected, the tab one row down. One
    /// typed letter names no space, so a completion from one letter (#1244 asks for it, as in Arc) still leads.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/911"))
    func aSpaceTheTextNamesGoesBeforeATabWhoseAddressItCompletes() {
        #expect(CommandBarRanking.firstRow("rndm", space: (4, "RNDM"), completion: 0, command: false) == .space(4))
        // A command the text names doesn't take it back while an address completes the text.
        #expect(CommandBarRanking.firstRow("rndm", space: (4, "RNDM"), completion: 0, command: true) == .space(4))
        let rows: [String?] = [nil, nil, nil, "RNDM EU", "RNDM"]
        #expect(CommandBarRanking.leadingSpace("r", in: rows, spaceTitle: { $0 }) == nil)
        #expect(CommandBarRanking.firstRow("r", space: nil, completion: 0, command: false) == .completion(0))
        // The rest of the order stays: the completion, then a command the text names, then the typed row.
        #expect(CommandBarRanking.firstRow("sett", space: nil, completion: 2, command: true) == .completion(2))
        #expect(CommandBarRanking.firstRow("sett", space: nil, completion: nil, command: true) == .command)
        #expect(CommandBarRanking.firstRow("library", space: (1, "Library"), completion: nil, command: true) == .command)
        #expect(CommandBarRanking.firstRow("finan", space: (1, "FINANCE"), completion: nil, command: false) == .space(1))
        #expect(CommandBarRanking.firstRow("weather", space: nil, completion: nil, command: false) == .typed)
    }

    /// A space typed after the name, as in Arc ("rt " lists Focus on RT first): the space goes first over a command the
    /// text names too ("library " with a space called Library and Open Library…). The bar trims the text, so "rndm "
    /// found what "rndm" found, the tab first.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/911"))
    func aSpaceTypedAfterTheNamePutsTheSpaceFirst() {
        #expect(CommandBarRanking.firstRow("library ", space: (2, "Library"), completion: nil, command: true) == .space(2))
        #expect(CommandBarRanking.firstRow("rndm ", space: (4, "RNDM"), completion: 0, command: false) == .space(4))
        #expect(CommandBarRanking.firstRow("sett ", space: nil, completion: nil, command: true) == .command)
    }

    /// The space after the name goes before a command only when each typed word is a whole word of the name, in any
    /// case: "rndm " for RNDM, "rndm eu " for RNDM EU. After only the start of a name ("new ", a space called News) the
    /// command the text names keeps the first row (New Tab…) while nothing completes, as with no space after the text.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/911"))
    func aSpaceAfterOnlyTheStartOfANameKeepsTheCommandFirst() {
        #expect(CommandBarRanking.firstRow("new ", space: (2, "News"), completion: nil, command: true) == .command)
        #expect(CommandBarRanking.firstRow("rndm ", space: (2, "RNDM"), completion: nil, command: true) == .space(2))
        #expect(CommandBarRanking.firstRow("rndm eu ", space: (2, "RNDM EU"), completion: nil, command: true) == .space(2))
        #expect(CommandBarRanking.firstRow("rndm e ", space: (2, "RNDM EU"), completion: nil, command: true) == .command)
    }

    /// A text that ends in a space picks its space among the names that hold each typed word whole: "new " with News and
    /// New York gives New York, though News is shorter. With News alone the command keeps the first row, and without the
    /// space News is still the shortest match.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/911"))
    func aSpaceAfterTheTextPicksTheSpaceThatHoldsTheWordWhole() {
        let both: [String?] = [nil, "News", "New York"]
        #expect(CommandBarRanking.leadingSpace("new", endsInSpace: true, in: both, spaceTitle: { $0 }) == 2)
        #expect(CommandBarRanking.leadingSpace("new", endsInSpace: true, in: [nil, "News"], spaceTitle: { $0 }) == nil)
        #expect(CommandBarRanking.leadingSpace("new", in: both, spaceTitle: { $0 }) == 1)
    }

    /// Cra goes past Arc, which matches the start of the whole name only: each typed word starts a word of the name, in
    /// order, from its first word. "lo s" and "lo spac ne" find LONG SPACE NEME, in any case. A word from inside the name
    /// ("space") still finds nothing, so a search that shares a word with a space keeps Return; nor does one letter.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/911"))
    func typedWordsThatStartTheWordsOfTheNameFindTheSpace() {
        let rows: [String?] = [nil, "Finance", "LONG SPACE NEME", nil]
        #expect(CommandBarRanking.leadingSpace("lo s", in: rows, spaceTitle: { $0 }) == 2)
        #expect(CommandBarRanking.leadingSpace("lo spac ne", in: rows, spaceTitle: { $0 }) == 2)
        #expect(CommandBarRanking.leadingSpace("LO SPAC NE", in: rows, spaceTitle: { $0 }) == 2)
        #expect(CommandBarRanking.leadingSpace("long space neme", in: rows, spaceTitle: { $0 }) == 2)
        #expect(CommandBarRanking.namesSpace("lo s", name: "LONG SPACE NEME"))
        #expect(CommandBarRanking.namesSpace("work st", name: "Work-Stuff"))
        #expect(!CommandBarRanking.namesSpace("space", name: "LONG SPACE NEME"))
        #expect(!CommandBarRanking.namesSpace("spac ne", name: "LONG SPACE NEME"))
        #expect(!CommandBarRanking.namesSpace("lo ne", name: "LONG SPACE NEME"))
        #expect(!CommandBarRanking.namesSpace("lo s n x", name: "LONG SPACE NEME"))
        #expect(CommandBarRanking.leadingSpace("space", in: rows, spaceTitle: { $0 }) == nil)
        #expect(CommandBarRanking.leadingSpace("l", in: rows, spaceTitle: { $0 }) == nil)
    }

    /// Several spaces match: the exact name wins ("rndm", RNDM before RNDM EU), then the shortest name ("fin", Finance
    /// before Fine Art), then the rank order.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/911"))
    func theExactNameThenTheShortestLeads() {
        #expect(CommandBarRanking.leadingSpace("rndm", in: [nil, "RNDM EU", "RNDM"], spaceTitle: { $0 }) == 2)
        #expect(CommandBarRanking.leadingSpace("fin", in: [nil, "Fine Art", "Finance"], spaceTitle: { $0 }) == 2)
        #expect(CommandBarRanking.leadingSpace("ab", in: [nil, "Abd", "Abc"], spaceTitle: { $0 }) == 1)
    }

    /// The whole name only: a word inside it would take Return from a search that shares the word. Nor an address,
    /// a single letter, or text longer than the name.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/911"))
    func otherwiseNoSpaceLeads() {
        #expect(CommandBarRanking.leadingSpace("proj", in: ["Side Projects"], spaceTitle: { $0 }) == nil)
        #expect(CommandBarRanking.leadingSpace("localhost", in: ["Localhost"], spaceTitle: { $0 }) == nil)
        #expect(CommandBarRanking.leadingSpace("cra.app", in: ["cra.app notes"], spaceTitle: { $0 }) == nil)
        #expect(CommandBarRanking.leadingSpace("f", in: ["Finance"], spaceTitle: { $0 }) == nil)
        #expect(CommandBarRanking.leadingSpace("finances", in: ["Finance"], spaceTitle: { $0 }) == nil)
        #expect(CommandBarRanking.leadingSpace("weather", in: [nil, "Finance"], spaceTitle: { $0 }) == nil)
        #expect(CommandBarRanking.leadingSpace("finan", in: [String?](), spaceTitle: { $0 }) == nil)
    }

    @Test func topScoredBoundsAndDeduplicatesByKey() {
        var collector = CommandBarRanking.TopScored<String>(capacity: 3)
        var built = 0
        func add(_ key: String, _ score: Double, _ label: String) {
            collector.consider(key: key, score: score) {
                built += 1
                return label
            }
        }
        add("a", 80, "a1")
        add("b", 90, "b1")
        add("c", 90, "c1")
        // Lower than current minimum (80): rejected without invoking builder closure.
        add("d", 70, "d1")
        #expect(built == 3)
        // Higher score replaces lowest item; ties preserve first-seen order (b1 before c1).
        add("e", 95, "e1")
        #expect(collector.items == ["e1", "b1", "c1"])
        // Duplicate key with lower score is ignored without building; higher score upgrades in place.
        let builtBefore = built
        add("c", 85, "c-low")
        #expect(built == builtBefore)
        add("c", 98, "c-high")
        #expect(collector.items == ["c-high", "e1", "b1"])
        // Repeated duplicate URLs never crowd out distinct items.
        for i in 0..<20 { add("c", 97 + Double(i) * 0.01, "c-dup-\(i)") }
        #expect(collector.items.count == 3)
        #expect(collector.items[1] == "e1" && collector.items[2] == "b1")
    }

    @Test func topScoredSkipsKeyClosureBelowMinScore() {
        var collector = CommandBarRanking.TopScored<String>(capacity: 2)
        var keyCalls = 0
        func add(_ key: String, _ score: Double, _ label: String) {
            collector.consider(score: score, key: {
                keyCalls += 1
                return key
            }) { label }
        }
        add("a", 80, "a1")
        add("b", 90, "b1")
        #expect(keyCalls == 2)
        // Below or equal to current minimum (80): rejected before evaluating key closure.
        add("c", 80, "c1")
        add("d", 50, "d1")
        add("a", 75, "a-low")
        #expect(keyCalls == 2)
        // Above minimum: evaluates key closure and updates collector.
        add("a", 95, "a-high")
        #expect(keyCalls == 3)
        #expect(collector.items == ["a-high", "b1"])
    }
}
