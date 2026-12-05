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

    /// Arc lists the space whose name starts with the typed text first and selects it: "finan" with a space called
    /// FINANCE. Cra's rows are ranked first, and an archived "… Financial …" page outscored "Switch to FINANCE", so
    /// the space never led. Rows are given in rank order, nil for a row that switches to no space.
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
        #expect(CommandBarRanking.firstRow(space: 4, completion: 0, command: false, trailingSpace: false) == .space(4))
        // A command the text names doesn't take it back while an address completes the text.
        #expect(CommandBarRanking.firstRow(space: 4, completion: 0, command: true, trailingSpace: false) == .space(4))
        let rows: [String?] = [nil, nil, nil, "RNDM EU", "RNDM"]
        #expect(CommandBarRanking.leadingSpace("r", in: rows, spaceTitle: { $0 }) == nil)
        #expect(CommandBarRanking.firstRow(space: nil, completion: 0, command: false, trailingSpace: false) == .completion(0))
        // The rest of the order stays: the completion, then a command the text names, then the typed row.
        #expect(CommandBarRanking.firstRow(space: nil, completion: 2, command: true, trailingSpace: false) == .completion(2))
        #expect(CommandBarRanking.firstRow(space: nil, completion: nil, command: true, trailingSpace: false) == .command)
        #expect(CommandBarRanking.firstRow(space: 1, completion: nil, command: true, trailingSpace: false) == .command)
        #expect(CommandBarRanking.firstRow(space: 1, completion: nil, command: false, trailingSpace: false) == .space(1))
        #expect(CommandBarRanking.firstRow(space: nil, completion: nil, command: false, trailingSpace: false) == .typed)
    }

    /// A space typed after the name, as in Arc ("rt " lists Focus on RT first): the space goes first over a command the
    /// text names too ("library " with a space called Library and Open Library…). The bar trims the text, so "rndm "
    /// found what "rndm" found, the tab first.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/911"))
    func aSpaceTypedAfterTheNamePutsTheSpaceFirst() {
        #expect(CommandBarRanking.firstRow(space: 2, completion: nil, command: true, trailingSpace: true) == .space(2))
        #expect(CommandBarRanking.firstRow(space: 4, completion: 0, command: false, trailingSpace: true) == .space(4))
        #expect(CommandBarRanking.firstRow(space: nil, completion: nil, command: true, trailingSpace: true) == .command)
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
}
