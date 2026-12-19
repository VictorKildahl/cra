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
}
