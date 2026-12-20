import CraCore
import Foundation
import Testing

/// The board driven as the app drives it, on a manual clock: rows lay out, a fake model answers each question a fixed
/// `delay` after it is asked, and every change of a row's title after its first is recorded with its time.
private struct Drive {
    typealias Board = ResponsiveTitleBoard<Int>
    struct Change { let time: Double; let row: Int; let text: String }

    /// 7 pt a character, so a title's width is easy to read off.
    static let measure: (String) -> Double = { Double($0.count) * 7 }

    var board = Board(measure: Drive.measure)
    let titles: [String]
    let delay: Double
    /// The fake model: the title's words from its start that fit the budget, separators dropped; or one of `fixed`.
    var fixed: [String: String] = [:]
    var now = 0.0
    var labels: [Int: String] = [:]
    var changes: [Change] = []
    var asked: [Board.Question] = []
    var askedAt: [Double] = []
    private var out: (question: Board.Question, at: Double)?

    init(_ titles: [String], delay: Double = 0.25, fixed: [String: String] = [:]) {
        self.titles = titles
        self.delay = delay
        self.fixed = fixed
    }

    func answer(_ q: Board.Question) -> String {
        if let f = fixed[q.key.title] { return f }
        var words: [Substring] = []
        for w in q.key.title.split(separator: " ") where w.contains(where: { $0.isLetter || $0.isNumber }) {
            guard (words + [w]).joined(separator: " ").count <= q.characters else { break }
            words.append(w)
        }
        return words.joined(separator: " ")
    }

    mutating func set(_ row: Int, _ text: String) {
        if let old = labels[row], old != text { changes.append(Change(time: now, row: row, text: text)) }
        labels[row] = text
    }

    /// Every row lays out at `width`, then the board runs as the app's pump does on the next turn.
    mutating func layout(_ width: Double) {
        for (row, title) in titles.enumerated() { set(row, board.show(row, title: title, width: width)) }
        run()
    }

    mutating func run() {
        while true {
            switch board.step() {
            case .wait: return
            case .change(let rows): for (row, text) in rows { set(row, text) }
            case .ask(let q):
                asked.append(q)
                askedAt.append(now)
                out = (q, now + delay)
                return
            }
        }
    }

    /// The clock moves to `time`; each answer due by then arrives at its own time.
    mutating func advance(to time: Double) {
        while let o = out, o.at <= time {
            now = o.at
            out = nil
            board.answered(o.question, with: answer(o.question))
            run()
        }
        now = time
    }

    /// A drag of the sidebar's edge from `from` to `to` points of title width over `seconds`, a layout every 1/60 s.
    mutating func drag(_ from: Double, _ to: Double, seconds: Double = 1) {
        board.resizeBegan()
        let steps = Int(seconds * 60)
        for i in 1...steps {
            layout(from + (to - from) * Double(i) / Double(steps))
            advance(to: now + 1 / 60)
        }
        board.resizeEnded()
        run()
    }

    func words(_ text: String) -> Int { text.split(separator: " ").filter { $0.contains(where: { $0.isLetter || $0.isNumber }) }.count }
}

/// Titles seen in the prototype's measurement (18 Dec 2026), 7 pt a character here: 186 pt of title is a 260 pt
/// sidebar, 90 pt is the narrowest, 164 pt.
private let titles = [
    "Foundation Models | Apple Developer Documentation",
    "Arc (web browser) - Wikipedia",
    "British Broadcasting Corporation",
    "Coroutines and tasks — Python 3.15.3 documentation",
    "Swarmholler: Search Anna's Archive and other book and paper catalogs offline",
    "Redis Confirms GitHub Breach: Hijacked Accounts Hit Signing Key",
    "New versions of CockroachDB are going to be closed source",
    "Run Gemma 4 faster on desktop with new LiteRT accelerators",
    "Academic Conferences Are Overloaded. Peer Review Is Broken",
    "Hacker News",
]
private let wide = 186.0, narrow = 90.0

struct ResponsiveTitleTests {
    /// Settings ▸ Max ▸ Responsive tab titles: off on a new Mac and in a settings.json that predates it, saved when on, and
    /// reported like the other settings.
    @Test func theSwitchStartsOffAndIsReportedLikeTheOthers() throws {
        #expect(!AppSettings().responsiveTabTitles)
        #expect(!(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))).responsiveTabTitles)
        var on = AppSettings()
        on.responsiveTabTitles = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(on)).responsiveTabTitles)
        #expect(UsageStats.reportedSettings.contains("responsiveTabTitles"))
        #expect(!UsageStats.unreportedSettings.contains("responsiveTabTitles"))
        #expect(UsageStats.changedSettings(on)["responsiveTabTitles"] == "true")
    }

    /// A row shows the model's title only with the switch on, Apple Intelligence available, no name of its own and no
    /// rename under way; any one of them missing keeps the page title.
    @Test func aRowRewritesOnlyWithTheSwitchOnAndTheModelAvailable() {
        let rows: [(switchOn: Bool, model: Bool, custom: Bool, editing: Bool, expected: Bool)] = [
            (true, true, false, false, true),
            (false, true, false, false, false),
            (true, false, false, false, false),
            (true, true, true, false, false),
            (true, true, false, true, false),
            (false, false, false, false, false),
        ]
        for row in rows {
            #expect(ResponsiveTitle.rewrites(switchOn: row.switchOn, modelAvailable: row.model, customTitle: row.custom,
                                             editing: row.editing) == row.expected, "\(row)")
        }
    }

    @Test func aTitleThatFitsShowsAsItIsAndAsksNothing() {
        var d = Drive(["Hacker News"])
        d.layout(wide)
        d.advance(to: 5)
        #expect(d.labels[0] == "Hacker News")
        #expect(d.asked.isEmpty)
    }

    /// Answers are kept per page title and width class: two rows with one title ask once, and a row that comes back
    /// to a class it had asks nothing.
    @Test func aRowNeverAsksTwiceForTheSameAnswer() {
        var d = Drive([titles[0], titles[0], titles[3]])
        d.layout(wide)
        d.advance(to: 5)
        #expect(d.asked.count == 2)
        #expect(Set(d.asked.map(\.key)).count == d.asked.count)
        #expect(d.labels[0] == d.labels[1])
        let before = d.asked.count
        _ = d.board.show(7, title: titles[3], width: wide)
        d.run()
        d.advance(to: 10)
        #expect(d.asked.count == before)
    }

    /// An answer wider than its class and the next would be cut as well: the row keeps the page title.
    @Test func anAnswerTooWideKeepsThePageTitle() {
        let title = "Show HN: 107.9 tok/s on one RTX 3090 with Mistral 5 Nano (95B) (chonk.cpp)"
        var d = Drive([title], fixed: [title: "107.9 tok/s RTX 3090 Mistral 5 Nano"])
        d.layout(wide)
        d.advance(to: 5)
        #expect(d.asked.count == 1)
        #expect(d.labels[0] == title)
    }

    /// A Mac with no model asks nothing, and every row keeps its page title.
    @Test func withNoModelEveryRowKeepsItsTitle() {
        var d = Drive(titles)
        d.board.unavailable = true
        d.layout(wide)
        d.advance(to: 5)
        #expect(d.asked.isEmpty)
        #expect(d.labels == Dictionary(uniqueKeysWithValues: titles.enumerated().map { ($0, $1) }))
    }

    /// The answer's first line, without quotes or a "Title:" the model put first, and only when it is shorter.
    @Test func cleaningAnAnswer() {
        #expect(ResponsiveTitle.clean("Title: \"Redis breach\"\nBecause…", title: titles[5]) == "Redis breach")
        #expect(ResponsiveTitle.clean(titles[5] + "!", title: titles[5]) == nil)
        #expect(ResponsiveTitle.clean("  ", title: titles[5]) == nil)
        #expect(ResponsiveTitle.clean(nil, title: titles[5]) == nil)
    }
    /// A drag of the sidebar's edge changes no title while it runs and asks the model nothing; after it ends, each row
    /// changes at most once, to the title for the final width. The prototype asked for every class the drag went
    /// through and swapped rows as answers came: 21 changes in a drag from 260 to 164 pt, 8 rows twice, the last 3 s
    /// after the drag ended.
    @Test func aDragChangesNoTitleUntilItEndsThenEachRowOnce() {
        var d = Drive(titles)
        d.layout(wide)
        d.advance(to: 10)
        for (from, to) in [(wide, narrow), (narrow, wide)] {
            let changed = d.changes.count, asked = d.asked.count
            d.drag(from, to)
            let end = d.now
            d.advance(to: end + 10)
            let changes = d.changes[changed...]
            #expect(changes.allSatisfy { $0.time >= end }, "no title changes while the drag runs")
            #expect(d.askedAt[asked...].allSatisfy { $0 >= end }, "no question while the drag runs")
            #expect(d.asked[asked...].allSatisfy { $0.key.widthClass == ResponsiveTitle.widthClass(to) })
            #expect(Dictionary(grouping: changes, by: \.row).values.allSatisfy { $0.count == 1 }, "each row changes at most once")
            #expect(Set(changes.map(\.time)).count <= 1, "the rows change together")
            #expect(!changes.isEmpty)
            var fresh = Drive(titles)
            fresh.layout(to)
            fresh.advance(to: 10)
            #expect(d.labels == fresh.labels, "each row ends on the title for the final width")
        }
    }

    /// A live resize of the window goes through the same two calls: one in the middle of a batch holds it until it
    /// ends, and the batch's rows then change once.
    @Test func aResizeInTheMiddleOfABatchHoldsIt() {
        var d = Drive(titles)
        d.layout(wide)
        d.advance(to: 0.6)
        d.board.resizeBegan()
        d.advance(to: 5)
        #expect(d.changes.isEmpty)
        d.board.resizeEnded()
        d.run()
        let end = d.now
        d.advance(to: 15)
        #expect(!d.changes.isEmpty)
        #expect(Set(d.changes.map(\.time)).count == 1)
        #expect(d.changes.allSatisfy { $0.time >= end })
        #expect(Set(d.asked.map(\.key)).count == d.asked.count, "the answers that came during the resize are kept")
    }

    /// At launch every row that waits for the model changes in one go, when the last answer comes, not one after
    /// another: the prototype swapped 11 rows over 0.7 to 5.0 s.
    @Test func atLaunchTheRowsChangeTogether() {
        var d = Drive(titles)
        d.layout(wide)
        d.advance(to: 10)
        #expect(d.changes.count == 9)
        #expect(Set(d.changes.map(\.row)).count == d.changes.count)
        #expect(Set(d.changes.map(\.time)) == [Double(d.asked.count) * d.delay])
    }

    /// A row that starts to wait while a batch is out goes in the next one, so a page that keeps changing its title
    /// can't hold the other rows.
    @Test func aRowThatComesLateWaitsForTheNextBatch() {
        var d = Drive(Array(titles.prefix(4)))
        d.layout(wide)
        d.advance(to: 0.3)
        d.set(9, d.board.show(9, title: titles[6], width: wide))
        d.run()
        d.advance(to: 10)
        let first = d.changes.filter { $0.row != 9 }, late = d.changes.filter { $0.row == 9 }
        #expect(Set(first.map(\.time)) == [1.0])
        #expect(late.map(\.time) == [1.25])
    }

    /// The page's own title is not the model's: a page that changes its title shows the new one at once, during a
    /// drag too.
    @Test func aNewPageTitleShowsAtOnce() {
        var d = Drive([titles[0]])
        d.layout(wide)
        d.advance(to: 5)
        d.board.resizeBegan()
        #expect(d.board.show(0, title: "Hacker News", width: 120) == "Hacker News")
        #expect(d.board.show(0, title: titles[5], width: 110) == titles[5])
    }

    /// A short title of one word drops what tells the page apart ("Arc", "BBC", "Models", "PR" in the prototype's
    /// measurement): the row keeps its page title, cut by the row, instead. The prompt asks for two words or more.
    @Test func aShortTitleIsNeverOneWord() {
        var d = Drive(titles, fixed: [titles[1]: "Arc", titles[2]: "BBC"])
        d.layout(wide)
        d.advance(to: 10)
        #expect(d.labels[1] == titles[1])
        #expect(d.labels[2] == titles[2])
        d.drag(wide, narrow)
        d.advance(to: d.now + 10)
        let short = d.changes.filter { $0.text != titles[$0.row] }
        #expect(!short.isEmpty)
        #expect(short.allSatisfy { d.words($0.text) >= 2 }, "\(short.filter { d.words($0.text) < 2 }.map(\.text))")
        #expect(ResponsiveTitle.prompt(title: titles[0], characters: 9).hasSuffix("Write it in 2 words and at most 9 characters."))
        #expect(ResponsiveTitle.prompt(title: titles[0], characters: 25).hasSuffix("Write it in 2 to 3 words and at most 25 characters."))
    }
}
