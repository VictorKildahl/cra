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
    /// The page each row shows now; one of its own until `navigate` sends it to another.
    var pages: [Int: String] = [:]
    var changes: [Change] = []
    var asked: [Board.Question] = []
    var askedAt: [Double] = []
    private var out: (question: Board.Question, at: Double)?
    /// When the board asked to be run again, because a title that changed is still then.
    private var wake: Double?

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

    /// The page a row shows: one of its own until `navigate` sends it to another.
    func page(_ row: Int) -> String { pages[row] ?? "https://example.invalid/\(row)" }

    /// Every row lays out at `width`, then the board runs as the app's pump does on the next turn.
    mutating func layout(_ width: Double) {
        for (row, title) in titles.enumerated() {
            set(row, board.show(row, title: title, page: page(row), width: width, now: now))
        }
        run()
    }

    /// One row lays out with a title of its own, as a page that renamed itself does, then the board runs.
    mutating func retitle(_ row: Int, _ title: String, width: Double) {
        set(row, board.show(row, title: title, page: page(row), width: width, now: now))
        run()
    }

    /// One row goes to another page, as a click on a link sends it, with that page's title, then the board runs.
    mutating func navigate(_ row: Int, to page: String, title: String, width: Double) {
        pages[row] = page
        set(row, board.show(row, title: title, page: page, width: width, now: now))
        run()
    }

    mutating func run() {
        while true {
            switch board.step(now: now) {
            case .wait:
                wake = nil
                return
            case .sleep(let until):
                wake = until
                return
            case .change(let rows): for (row, text) in rows { set(row, text) }
            case .ask(let q):
                asked.append(q)
                askedAt.append(now)
                out = (q, now + delay)
                return
            }
        }
    }

    /// The clock moves to `time`; each answer due by then arrives at its own time, and so does each time the board
    /// asked to be run again.
    mutating func advance(to time: Double) {
        while let due = [out?.at, wake].compactMap({ $0 }).min(), due <= time {
            now = due
            if let o = out, o.at <= due {
                out = nil
                board.answered(o.question, with: answer(o.question))
            }
            if wake.map({ $0 <= due }) == true { wake = nil }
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
        board.resizeEnded(now: now)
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
        _ = d.board.show(7, title: titles[3], page: d.page(7), width: wide, now: d.now)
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
        d.board.resizeEnded(now: d.now)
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
        d.set(9, d.board.show(9, title: titles[6], page: d.page(9), width: wide, now: d.now))
        d.run()
        d.advance(to: 10)
        let first = d.changes.filter { $0.row != 9 }, late = d.changes.filter { $0.row == 9 }
        #expect(Set(first.map(\.time)) == [1.0])
        #expect(late.map(\.time) == [1.25])
    }

    /// The page's own title is not the model's: a row that shows its page title follows a new one at once, during a
    /// drag too. A row that shows a short title keeps it until the new title is still, so it doesn't jump back to a
    /// long title on every change a page makes.
    @Test func aNewPageTitleShowsAtOnceAndAShortTitleHoldsInstead() {
        var d = Drive(["Hacker News"])
        d.layout(wide)
        d.advance(to: 5)
        #expect(d.labels[0] == "Hacker News")
        d.board.resizeBegan()
        #expect(d.board.show(0, title: titles[5], page: d.page(0), width: 110, now: d.now) == titles[5])

        var s = Drive([titles[0]])
        s.layout(wide)
        s.advance(to: 5)
        let short = s.labels[0]
        #expect(short != titles[0])
        #expect(s.board.show(0, title: titles[5], page: s.page(0), width: wide, now: s.now) == short)
    }

    /// A title that changed is asked for only once it has been still (ResponsiveTitle.settle), and the row keeps the
    /// short title it shows until the answer comes: a page with a timer or an unread count in its title made a question
    /// on every change, and its row went back to the long title while it waited.
    @Test func aChangedTitleIsAskedForOnlyOnceItIsStill() {
        var d = Drive([titles[0]])
        d.layout(wide)
        d.advance(to: 5)
        let short = d.labels[0], asked = d.asked.count
        #expect(short != titles[0])
        d.retitle(0, titles[3], width: wide)
        d.advance(to: 5 + ResponsiveTitle.settle - 0.1)
        #expect(d.asked.count == asked, "nothing is asked while the page may change its title again")
        #expect(d.labels[0] == short, "the row keeps the short title it shows")
        d.advance(to: 5 + ResponsiveTitle.settle + d.delay + 0.1)
        #expect(d.asked.count == asked + 1)
        #expect(d.asked.last?.key.title == titles[3])
        #expect(d.labels[0] != short && d.labels[0] != titles[3])
    }

    /// A page that writes a new title every few seconds — a video's clock, a build's status — keeps changing it, so its
    /// row stays on the title the page writes. The count of changes was `settle` wide and started again at the first
    /// change that came later, so a beat of 5 s reached one change every time and the row asked for every title the
    /// page wrote.
    @Test func aTitleThatChangesEveryFewSecondsIsRestlessTooAndAsksNoMore() {
        var d = Drive([titles[5]])
        d.layout(wide)
        d.advance(to: 5)
        let asked = d.asked.count
        #expect(d.labels[0] != titles[5], "it starts on a short title")
        for i in 1...6 {
            d.retitle(0, "(\(i)) \(titles[5])", width: wide)
            d.advance(to: d.now + 5)
        }
        #expect(d.asked.count == asked + ResponsiveTitle.restlessChanges - 1,
                "it asks for the changes up to the third and nothing after it")
        #expect(d.labels[0] == "(6) \(titles[5])", "the row shows the page's own title")
        // A rest longer than restlessGap, then a new title: the count starts again and the row is shortened again.
        d.advance(to: d.now + ResponsiveTitle.restlessGap + 1)
        d.retitle(0, titles[7], width: wide)
        d.advance(to: d.now + ResponsiveTitle.settle + d.delay + 0.1)
        #expect(d.labels[0] != titles[7], "a title that comes after a rest is shortened again")
    }

    /// A row that goes to another page shows that page's own title at once: the short title of the page the reader left
    /// is not this page's. The row kept it for up to `settle` seconds after a click on a link, because a new title is
    /// held until it is still.
    @Test func anotherPageDropsTheShortTitleAtOnce() {
        var d = Drive([titles[0]])
        d.layout(wide)
        d.advance(to: 5)
        let short = d.labels[0]
        #expect(short != titles[0])
        d.navigate(0, to: "https://example.invalid/next", title: titles[3], width: wide)
        #expect(d.labels[0] == titles[3], "the new page's own title, not the one before's short title")
        // And the new page's title is shortened as any other, once it has been still.
        d.advance(to: d.now + ResponsiveTitle.settle + d.delay + 0.1)
        #expect(d.labels[0] != titles[3])
        #expect(d.labels[0] != short)
    }

    /// A page that keeps changing its title is one page: the row that goes to another page counts that page's changes
    /// from the start, so it is shortened again.
    @Test func anotherPageStartsTheRestlessCountAgain() {
        var d = Drive([titles[5]])
        d.layout(wide)
        d.advance(to: 5)
        for i in 1...5 {
            d.retitle(0, "(\(i)) \(titles[5])", width: wide)
            d.advance(to: d.now + 0.5)
        }
        #expect(d.labels[0] == "(5) \(titles[5])", "a restless page's own title")
        d.navigate(0, to: "https://example.invalid/next", title: titles[3], width: wide)
        d.advance(to: d.now + ResponsiveTitle.settle + d.delay + 0.1)
        #expect(d.labels[0] != titles[3], "the page that follows it is shortened")
    }

    /// A page that keeps changing its title (a timer, an unread count, a score: 60 changes gave 60 questions in the
    /// prototype) asks nothing and stays on the title it writes, which the row cuts. Its next title after a rest is
    /// shortened again.
    @Test func aTitleThatKeepsChangingStaysOnThePagesOwnTitle() {
        var d = Drive([titles[5]])
        d.layout(wide)
        d.advance(to: 5)
        let asked = d.asked.count
        #expect(d.labels[0] != titles[5])
        for i in 1...60 {
            d.retitle(0, "(\(i)) \(titles[5])", width: wide)
            d.advance(to: d.now + 0.5)
        }
        #expect(d.asked.count == asked, "a page that keeps changing its title asks nothing more")
        #expect(d.labels[0] == "(60) \(titles[5])", "the row shows the page's own title")
        d.advance(to: d.now + 10)
        #expect(d.asked.count == asked, "and it stays on it while that title stands")
        d.retitle(0, titles[7], width: wide)
        d.advance(to: d.now + ResponsiveTitle.settle + d.delay + 0.1)
        #expect(d.asked.count == asked + 1, "the next title that comes after a rest is shortened again")
        #expect(d.labels[0] != titles[7])
    }

    /// The answers are capped, the oldest out first: they stayed until Cra quit.
    @Test func theOldestAnswerGoesAtTheLimit() {
        var d = Drive([titles[0]])
        let keys = (0...ResponsiveTitle.answerLimit).map {
            ResponsiveTitle.Key(title: "Page \($0) of a site with a long name", widthClass: 11)
        }
        for key in keys { d.board.answered(.init(key: key, characters: 20), with: "Page short") }
        #expect(d.board.answers.count == ResponsiveTitle.answerLimit)
        #expect(d.board.answers[keys[0]] == nil)
        #expect(d.board.answers[keys[1]] != nil)
        #expect(d.board.answers[keys[keys.count - 1]] != nil)
    }

    /// A Key holds no font, so after Settings ▸ Tabs ▸ Text size changes an answer written for the old size may not fit
    /// any more: every answer goes and the rows ask again for the new size.
    @Test func anotherTextSizeThrowsTheAnswersAway() {
        var d = Drive([titles[0]])
        d.layout(wide)
        d.advance(to: 5)
        let small = d.labels[0]
        #expect(small != titles[0])
        #expect(!d.board.answers.isEmpty)
        // Settings ▸ Tabs ▸ Text size, two points up: 9 pt a character, so the short title shown no longer fits.
        d.board.fontChanged(measure: { Double($0.count) * 9 })
        #expect(d.board.answers.isEmpty)
        d.run()
        d.advance(to: d.now + d.delay + 0.1)
        #expect(d.asked.count == 2)
        #expect(d.labels[0] != small, "the row shows a title written for the new size")
        #expect(d.labels[0] != titles[0])
    }

    /// A resize holds the titles of the window it runs in, and of no other: `resizing` held every window's rows, so a
    /// drag in one window stopped the titles in all of them.
    @Test func aResizeHoldsOnlyTheRowsOfItsOwnWindow() {
        var d = Drive([titles[0], titles[3]])
        d.layout(wide)
        d.advance(to: 10)
        let before = d.changes.count, held = d.labels[0]
        // The sidebar of the window that holds row 0 is dragged; both windows lay out at 130 pt of title.
        d.board.resizeBegan { $0 == 0 }
        d.layout(130)
        d.advance(to: d.now + 10)
        #expect(d.changes[before...].allSatisfy { $0.row == 1 }, "only the other window's row changes")
        #expect(!d.changes[before...].isEmpty)
        #expect(d.labels[0] == held)
        let ended = d.changes.count
        d.board.resizeEnded(now: d.now)
        d.run()
        d.advance(to: d.now + 10)
        #expect(!d.changes[ended...].isEmpty)
        #expect(d.changes[ended...].allSatisfy { $0.row == 0 }, "the held row changes once the resize ends")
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

    /// A reply that was already in flight when Settings ▸ Tabs ▸ Text size made the font larger was written for the old
    /// width budget: accepting it against the new measure failed and cached nil, sticking the row on its raw title.
    @Test func aReplyThatStartedBeforeALargerFontIsNotCached() {
        var board = ResponsiveTitleBoard<Int>(measure: { Double($0.count) * 7 })
        #expect(board.show(0, title: titles[0], page: "https://example.invalid/0", width: wide, now: 0) == titles[0])
        guard case .ask(let oldQ) = board.step(now: 0) else {
            Issue.record("expected initial question")
            return
        }
        #expect(oldQ.characters == 25)
        // Font grows to 9 pt/char while oldQ is in flight; 25 chars fits 7 pt (175 <= 192) but fails 9 pt (225 > 192).
        board.fontChanged(measure: { Double($0.count) * 9 })
        #expect(board.step(now: 0) == .wait, "one question stays out until the stale reply returns")
        board.answered(oldQ, with: "Foundation Models | Apple")
        #expect(board.answers.isEmpty, "stale reply must not be cached as nil for the new font")
        // Even with no second show(), step() re-asks with the larger font's character budget (19).
        guard case .ask(let newQ) = board.step(now: 0) else {
            Issue.record("expected re-ask for the larger font")
            return
        }
        #expect(newQ.key == oldQ.key)
        #expect(newQ.characters == 19)
        board.answered(newQ, with: "Foundation Models")
        guard case .change(let changed) = board.step(now: 0) else {
            Issue.record("expected row change after fresh answer")
            return
        }
        #expect(changed == [0: "Foundation Models"])
    }

    /// A reply that started before the font shrank still fits the smaller font, so accepting it would cache an overly
    /// short title for the new budget instead of asking again for the wider room.
    @Test func aReplyThatStartedBeforeASmallerFontIsNotCached() {
        var board = ResponsiveTitleBoard<Int>(measure: { Double($0.count) * 9 })
        #expect(board.show(0, title: titles[0], page: "https://example.invalid/0", width: wide, now: 0) == titles[0])
        guard case .ask(let oldQ) = board.step(now: 0) else {
            Issue.record("expected initial question")
            return
        }
        #expect(oldQ.characters == 19)
        // Font shrinks to 7 pt/char while oldQ is in flight; a subsequent show() hits the existing .key wait branch.
        board.fontChanged(measure: { Double($0.count) * 7 })
        #expect(board.show(0, title: titles[0], page: "https://example.invalid/0", width: wide, now: 0) == titles[0])
        #expect(board.step(now: 0) == .wait)
        // 17 chars fits 7 pt (119 <= 192), so without invalidation this overly short reply would be cached.
        board.answered(oldQ, with: "Foundation Models")
        #expect(board.answers.isEmpty, "stale reply must not be cached for the smaller font")
        guard case .ask(let newQ) = board.step(now: 0) else {
            Issue.record("expected re-ask for the smaller font")
            return
        }
        #expect(newQ.key == oldQ.key)
        #expect(newQ.characters == 25)
        board.answered(newQ, with: "Foundation Models | Apple")
        guard case .change(let changed) = board.step(now: 0) else {
            Issue.record("expected row change after fresh answer")
            return
        }
        #expect(changed == [0: "Foundation Models | Apple"])
    }

    /// Small -> Large -> Small while one request is in flight brings back the original key, character budget and measure,
    /// yet the in-flight reply still belongs to an earlier font generation and must be dropped and asked again.
    @Test func aReplyThatSpansMultipleFontChangesIncludingBackToTheOriginalSizeIsNotCached() {
        var board = ResponsiveTitleBoard<Int>(measure: { Double($0.count) * 7 })
        #expect(board.show(0, title: titles[0], page: "https://example.invalid/0", width: wide, now: 0) == titles[0])
        guard case .ask(let oldQ) = board.step(now: 0) else {
            Issue.record("expected initial question")
            return
        }
        board.fontChanged(measure: { Double($0.count) * 9 })
        board.fontChanged(measure: { Double($0.count) * 7 })
        #expect(board.step(now: 0) == .wait)
        board.answered(oldQ, with: "Short Old")
        #expect(board.answers.isEmpty, "reply from an earlier generation must not be cached even if key and characters match")
        guard case .ask(let newQ) = board.step(now: 0) else {
            Issue.record("expected re-ask after font changed A -> B -> A")
            return
        }
        #expect(newQ == oldQ)
        board.answered(newQ, with: "Foundation Models | Apple")
        guard case .change(let changed) = board.step(now: 0) else {
            Issue.record("expected row change after fresh answer")
            return
        }
        #expect(changed == [0: "Foundation Models | Apple"])
    }

    /// After a font change mid-batch and a stale reply clearing `out`, all waiting rows in the batch are re-asked with
    /// the new font's budget and still change together in one batch.
    @Test func aBatchReasksAndChangesTogetherAfterAStaleReply() {
        var board = ResponsiveTitleBoard<Int>(measure: { Double($0.count) * 7 })
        let page0 = "https://example.invalid/0", page1 = "https://example.invalid/1"
        _ = board.show(0, title: titles[0], page: page0, width: wide, now: 0)
        _ = board.show(1, title: titles[3], page: page1, width: wide, now: 0)
        guard case .ask(let oldQ) = board.step(now: 0) else {
            Issue.record("expected first question of batch")
            return
        }
        board.fontChanged(measure: { Double($0.count) * 9 })
        // Re-layout both rows while oldQ is still out, exercising the existing .key wait path.
        _ = board.show(0, title: titles[0], page: page0, width: wide, now: 0)
        _ = board.show(1, title: titles[3], page: page1, width: wide, now: 0)
        #expect(board.step(now: 0) == .wait)
        board.answered(oldQ, with: "Old Short Title")
        #expect(board.answers.isEmpty)

        let fresh: [String: String] = [
            titles[0]: "Foundation Models",
            titles[3]: "Coroutines Python",
        ]
        var reasked: [ResponsiveTitleBoard<Int>.Question] = []
        var released: [Int: String]?
        while true {
            switch board.step(now: 0) {
            case .ask(let q):
                reasked.append(q)
                board.answered(q, with: fresh[q.key.title])
            case .change(let rows):
                released = rows
            case .wait, .sleep:
                Issue.record("batch stopped before releasing")
                return
            }
            if released != nil { break }
            if reasked.count > 2 {
                Issue.record("must not loop re-asking")
                return
            }
        }
        #expect(reasked.count == 2)
        #expect(reasked.allSatisfy { $0.characters == 19 })
        #expect(released == [0: "Foundation Models", 1: "Coroutines Python"])
    }

    /// When a font change happens during a resize with an in-flight request, the stale reply is dropped without caching
    /// and the held row is asked again for the new font once the resize ends.
    @Test func aFontChangeDuringResizeDropsTheStaleReplyAndReasksAfterResizeEnds() {
        var board = ResponsiveTitleBoard<Int>(measure: { Double($0.count) * 7 })
        _ = board.show(0, title: titles[0], page: "https://example.invalid/0", width: wide, now: 0)
        guard case .ask(let oldQ) = board.step(now: 0) else {
            Issue.record("expected initial question")
            return
        }
        board.resizeBegan()
        board.fontChanged(measure: { Double($0.count) * 9 })
        board.answered(oldQ, with: "Foundation Models | Apple")
        #expect(board.answers.isEmpty, "stale reply during resize must not be cached")
        #expect(board.step(now: 0) == .wait, "row stays held until resize ends")
        board.resizeEnded(now: 0)
        guard case .ask(let newQ) = board.step(now: 0) else {
            Issue.record("expected re-ask after resize ends")
            return
        }
        #expect(newQ.characters == 19)
    }

    /// When a smaller font lets the page title fit completely, a stale reply still must not pollute the cache and no
    /// follow-up question is asked.
    @Test func aStaleReplyIsDroppedWhenTheNewFontFitsTheTitle() {
        var board = ResponsiveTitleBoard<Int>(measure: { Double($0.count) * 7 })
        #expect(board.show(0, title: titles[2], page: "https://example.invalid/2", width: wide, now: 0) == titles[2])
        guard case .ask(let oldQ) = board.step(now: 0) else {
            Issue.record("expected initial question")
            return
        }
        // "British Broadcasting Corporation" (32 chars) * 5 = 160 <= 186.
        board.fontChanged(measure: { Double($0.count) * 5 })
        board.answered(oldQ, with: "British Broadcasting")
        #expect(board.answers.isEmpty, "stale reply must not pollute cache even when title now fits")
        #expect(board.step(now: 0) == .wait)
    }

    /// A reply for some other question arriving while a stale request is still in flight must not clear `out`.
    @Test func anUnrelatedAnswerDoesNotClearAStaleInFlightRequest() {
        var board = ResponsiveTitleBoard<Int>(measure: { Double($0.count) * 7 })
        #expect(board.show(0, title: titles[0], page: "https://example.invalid/0", width: wide, now: 0) == titles[0])
        guard case .ask(let oldQ) = board.step(now: 0) else {
            Issue.record("expected initial question")
            return
        }
        board.fontChanged(measure: { Double($0.count) * 9 })
        let other = ResponsiveTitleBoard<Int>.Question(key: .init(title: titles[3], widthClass: 11), characters: 19)
        board.answered(other, with: "Coroutines Python")
        #expect(board.step(now: 0) == .wait, "unrelated answer must not release the in-flight slot")
        board.answered(oldQ, with: "Foundation Models | Apple")
        #expect(board.answers[oldQ.key] == nil, "stale reply must still be dropped after the unrelated answer")
        guard case .ask(let newQ) = board.step(now: 0) else {
            Issue.record("expected re-ask once oldQ finally returns")
            return
        }
        #expect(newQ.characters == 19)
    }
}
