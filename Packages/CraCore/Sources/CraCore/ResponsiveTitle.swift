import Foundation

/// Responsive tab titles, after Dia's demo: when a tab's page title doesn't fit its sidebar row, the Mac's model writes
/// a shorter one for about the row's width. This holds the prompt and how an answer is read; `ResponsiveTitleBoard`
/// decides what each row shows and when. Measuring text and asking the model belong to the app (ResponsiveTitles).
public enum ResponsiveTitle {
    /// A title is asked for once per width class, this many points wide.
    public static let classWidth = 16.0
    /// A row with room for fewer characters than this keeps the cut title.
    public static let fewestCharacters = 8
    /// A short title of one word drops what tells the page apart: the prototype's measurement (18 Dec 2026) wrote
    /// "Arc" for "Arc (web browser) - Wikipedia", "BBC", "Models", "PR" and "Speed". The cut page title keeps its first
    /// words, usually the subject, so a row keeps that instead; asking again for a wider class would double the
    /// questions and give a title the row cuts anyway.
    public static let fewestWords = 2
    /// A title that changed is asked for only after it has been this many seconds still. A page that writes a timer, an
    /// unread count or a score into its title changes it about once a second, and each change was a question whose
    /// answer came too late to use: 60 changes gave 60 questions. Three seconds is three such beats, and a page that
    /// has stopped is shortened long before a reader looks at the row.
    public static let settle = 3.0
    /// A title that changed this many times, each within `restlessGap` of the one before, keeps the page's own title:
    /// it never rests, so a shorter title would be out of date as soon as it came.
    public static let restlessChanges = 3
    /// Two title changes this far apart, or less, are beats of one page that keeps changing its title. The count was
    /// `settle` wide and started again at the first change that came later, so a page that wrote a new title every 4 to
    /// 10 seconds — a video's clock, a build's status, a count of messages — never reached `restlessChanges` and asked
    /// for every title it wrote. A longer gap is a rest: the count starts again there.
    public static let restlessGap = 10.0
    /// The answers kept at most, the oldest out first. A Mac shows about 200 rows over its spaces, and a row asks for
    /// one or two width classes, so the limit holds a full sidebar twice over; each answer is two short titles.
    public static let answerLimit = 400

    /// One question to the model: a page title in a width class.
    public struct Key: Hashable, Sendable {
        public let title: String
        public let widthClass: Int

        public init(title: String, widthClass: Int) {
            self.title = title
            self.widthClass = widthClass
        }
    }

    public static func widthClass(_ width: Double) -> Int { Int(width / classWidth) }

    /// Whether a tab's row may show the model's shorter title: only with Settings ▸ Max ▸ Responsive tab titles on, while
    /// Apple Intelligence can run, for a tab with no name of its own and not in rename. Otherwise the row shows its page
    /// title and nothing is asked. The switch is off by default, as CONTRIBUTING asks of a feature Arc never had.
    public static func rewrites(switchOn: Bool, modelAvailable: Bool, customTitle: Bool, editing: Bool) -> Bool {
        switchOn && modelAvailable && !customTitle && !editing
    }

    public static let instructions = """
        You shorten the titles of browser tabs so that they fit a narrow sidebar. Keep the words that \
        tell this page apart from other pages: the subject first, the site name only if there is room. \
        Drop separators, filler words and a repeated site name. Keep the language of the title. Answer \
        with the shorter title only: no quotes, no explanation.
        """

    /// The model keeps a word limit better than a character limit, so the prompt gives both, and at least
    /// `fewestWords`: asked for one word, it gave one.
    public static func prompt(title: String, characters: Int) -> String {
        let words = max(fewestWords, characters / 7)
        let count = words == fewestWords ? "\(words)" : "\(fewestWords) to \(words)"
        return "Title: \(title)\nWrite it in \(count) words and at most \(characters) characters."
    }

    /// The words of a text: its runs between spaces that hold a letter or a digit, so "–" and "|" are none. A run of
    /// Chinese, Japanese or Thai holds several.
    public static func words(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }
            .reduce(0) { $0 + UnspacedScript.count(in: $1) }
    }

    /// The answer's first line without quotes, when it is shorter than the title.
    public static func clean(_ raw: String?, title: String) -> String? {
        guard let raw else { return nil }
        let line = raw.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.lowercased().hasPrefix("title:") { text = String(text.dropFirst(6)) }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’").union(.whitespaces))
        guard !text.isEmpty, text.count < title.count else { return nil }
        return text
    }

    /// The short title a row may show for `key`, or nil when the row keeps the page title: an answer of one word, or
    /// one wider than its class and the next, which would be cut too.
    public static func accept(_ raw: String?, for key: Key, measure: (String) -> Double) -> String? {
        guard let text = clean(raw, title: key.title), words(text) >= fewestWords else { return nil }
        return measure(text) <= Double(key.widthClass + 1) * classWidth ? text : nil
    }

    /// How many characters of `title` fit in `width`.
    public static func characters(of title: String, fitting width: Double, measure: (String) -> Double) -> Int {
        var low = 0, high = title.count
        while low < high {
            let mid = (low + high + 1) / 2
            if measure(String(title.prefix(mid))) <= width { low = mid } else { high = mid - 1 }
        }
        return low
    }
}

/// What each sidebar row shows of its tab's title, which question goes to the model next and when rows change. The
/// app calls `show` from each row's layout, runs `step(now:)` on the next turn of the run loop, after each answer and
/// at the time a `.sleep` names, sends each `.ask` to the model and hands its answer to `answered`, and sets the titles
/// each `.change` names. `now` is a clock in seconds that only goes forward.
///
/// Rows change in batches, never one after another. The rows that start to wait for the model together (one layout
/// pass: a launch, a space shown, the end of a resize) form a batch, and its rows change in one go when the last of
/// its answers comes: the prototype swapped 11 rows one by one over 0.7 to 5.0 s at launch. A row that starts to wait
/// while a batch is out goes in the next one, so a page that keeps changing its title can't hold the others.
///
/// A title that changed is asked for only once it has been `ResponsiveTitle.settle` seconds still, and the row keeps
/// the short title it shows until then: a page that writes a timer or an unread count into its title asked a question
/// on every change, and the row went back to the long title while it waited. A title that keeps changing
/// (`ResponsiveTitle.restlessChanges` changes, each within `ResponsiveTitle.restlessGap` of the one before) stays on
/// the page's own title, which the label cuts.
///
/// That wait is a page's own. A row that goes to another page shows the new page's title at once: `show` takes the page
/// the row holds, and a page that is not the one before drops everything the row kept, so a click on a link never
/// leaves the title of the page the reader left on the row.
///
/// While a drag of the sidebar's edge or a live resize of a window runs (`resizeBegan` to `resizeEnded`), the rows of
/// that window don't change and nothing is asked for them: the label cuts what they show. Another window's rows go on
/// as usual. When it ends, every row the resize held and that has to change goes in one batch for its final width, so
/// it changes once: the prototype asked for every class a drag went through, and a drag from 260 to 164 pt changed 8 of
/// 18 rows twice, the last 3 s after the drag ended.
///
/// One question is out at a time (questions at once measured slower on the Mac's model), oldest first, and only for a
/// key a row of the batch still waits for. Answers are kept per page title and width class, so no key is asked twice;
/// the oldest goes once there are `ResponsiveTitle.answerLimit` of them, and they all go when the font changes.
public struct ResponsiveTitleBoard<Row: Hashable> {
    public typealias Key = ResponsiveTitle.Key

    public struct Question: Hashable, Sendable {
        public let key: Key
        /// The characters of the title that fit the class: the prompt's limit.
        public let characters: Int

        public init(key: Key, characters: Int) {
            self.key = key
            self.characters = characters
        }
    }

    public enum Step: Equatable {
        /// Send this question to the model, then hand its answer to `answered`.
        case ask(Question)
        /// Set these rows' titles now.
        case change([Row: String])
        /// Nothing to do until this time, when a title that changed has been still: run `step(now:)` again then.
        case sleep(until: Double)
        /// Nothing to do until a row, an answer or the end of a resize comes.
        case wait
    }

    /// Why a row is in a batch: it waits for the answer to a key, or it knows its new title and waits for the others.
    private enum Wait: Equatable {
        case key(Key, batch: Int)
        case held(batch: Int)

        var batch: Int {
            switch self {
            case .key(_, let b), .held(let b): return b
            }
        }
    }

    private struct RowState {
        var title: String
        /// The page the row's tab shows now (its address, or whatever names one load): another page's short title is
        /// never this page's.
        var page: String
        var width: Double
        /// What the row shows: its page title (cut by the label when it doesn't fit) or a short title.
        var shown: String
        /// The question the shown short title answers (its page title and width class); nil: `shown` is a page title.
        var shownFor: Key?
        /// When the title it shows now last changed; nil: it never changed.
        var changedAt: Double?
        /// The title changes so far, each within `ResponsiveTitle.restlessGap` of the one before.
        var changes = 0
        /// The title keeps changing: the row shows the page's own title and asks nothing.
        var restless = false
        var waits: Wait?
    }

    private enum Target {
        case text(String, writtenFor: Key?)
        case ask(Question)
        /// The title changed less than `ResponsiveTitle.settle` ago: the row keeps what it shows until this time.
        case hold(until: Double)
    }

    /// The width of a text as a row draws it.
    public private(set) var measure: (String) -> Double
    /// The Mac has no model: rows keep their page titles and nothing is asked.
    public var unavailable = false
    /// The answers so far; nil: the row keeps its page title.
    public private(set) var answers: [Key: String?] = [:]
    /// The answers in the order they came, so the oldest goes first at `ResponsiveTitle.answerLimit`.
    private var answerOrder: [Key] = []
    /// A drag of the sidebar's edge or a live resize of a window runs.
    public private(set) var resizing = false
    /// Whether a row is in the window whose resize runs.
    private var held: (Row) -> Bool = { _ in false }
    private var rows: [Row: RowState] = [:]
    private var queue: [Question] = []
    /// The question currently out to the model and the font generation it was asked for.
    private var out: (question: Question, generation: Int)?
    /// Bumped on every `fontChanged(measure:)` so an in-flight reply from an earlier font is dropped.
    private var generation = 0
    /// The batch whose questions are out, and the one rows join now.
    private var open: Int?
    private var next = 0

    public init(measure: @escaping (String) -> Double) {
        self.measure = measure
    }

    /// Rows that wait for a batch to change.
    public var waiting: Int { rows.values.filter { $0.waits != nil }.count }

    /// The sidebar's font changed (Settings ▸ Tabs ▸ Text size): a `Key` holds no font, so a title that fitted at the
    /// old size may not fit now. Every answer goes and the rows ask again for what they need.
    public mutating func fontChanged(measure: @escaping (String) -> Double) {
        self.measure = measure
        generation &+= 1
        answers = [:]
        answerOrder = []
        queue = []
    }

    /// The text `row` shows now for `title` of `page` in `width` points. A row shown for the first time shows what it
    /// can at once: that is not a change the model made. A row whose page changed its title keeps the short title it
    /// shows until the new title is still; a row that shows a page title follows the new one at once. Else it keeps
    /// what it shows, and the new title comes with its batch; a row in no batch whose title is known changes at once (a
    /// button that came into the row, a double click on the sidebar's edge already ended as a resize).
    ///
    /// A row that goes to another page (a click on a link, or a row that took another tab) shows that page's own title
    /// at once: the short title of the page the reader left is not this page's, and the new page's title beat is its
    /// own.
    public mutating func show(_ row: Row, title: String, page: String, width: Double, now: Double) -> String {
        var r = rows[row] ?? RowState(title: title, page: page, width: width, shown: title)
        if r.page != page {
            r = RowState(title: title, page: page, width: width, shown: title)
        } else if r.title != title {
            // A change within ResponsiveTitle.restlessGap of the one before is another beat of a page that keeps
            // changing its title; a longer gap is a rest, and the count starts again.
            r.changes = r.changedAt.map { now - $0 <= ResponsiveTitle.restlessGap } == true ? r.changes + 1 : 1
            r.restless = r.changes >= ResponsiveTitle.restlessChanges
            r.changedAt = now
            r.title = title
            r.waits = nil
            if r.shownFor == nil || r.restless {
                r.shown = title
                r.shownFor = nil
            }
        }
        r.width = width
        defer { rows[row] = r }
        if holds(row) { return r.shown }
        switch target(r, now) {
        case .text(let text, let writtenFor):
            if text == r.shown {
                r.waits = nil
            } else if let w = r.waits {
                r.waits = .held(batch: w.batch)
            } else {
                r.shown = text
                r.shownFor = writtenFor
            }
        case .ask(let q):
            if case .key(q.key, _)? = r.waits { break }
            r.waits = .key(q.key, batch: next)
            enqueue(q)
        case .hold:
            r.waits = nil
        }
        return r.shown
    }

    /// A row that went away, or that shows a name of its own.
    public mutating func forget(_ row: Row) {
        rows[row] = nil
    }

    /// A drag of the sidebar's edge, or a live resize of a window, began. `held` is which rows that window holds; by
    /// default every row, as a board of one window's rows would.
    public mutating func resizeBegan(_ held: @escaping (Row) -> Bool = { _ in true }) {
        self.held = held
        resizing = true
    }

    /// Every row the resize held and that has to change for its final width goes in one batch.
    public mutating func resizeEnded(now: Double) {
        guard resizing else { return }
        let wasHeld = held
        resizing = false
        held = { _ in false }
        let batch = next
        for (row, var r) in rows where wasHeld(row) {
            switch target(r, now) {
            case .text(let text, _):
                r.waits = text == r.shown ? nil : .held(batch: batch)
            case .ask(let q):
                r.waits = .key(q.key, batch: batch)
                enqueue(q)
            case .hold:
                r.waits = nil
            }
            rows[row] = r
        }
    }

    public mutating func step(now: Double) -> Step {
        guard out == nil else { return .wait }
        enqueueStilled(now)
        while true {
            if open == nil {
                guard rows.contains(where: { $0.value.waits?.batch == next && !holds($0.key) }) else { return sleeping(now) }
                open = next
                next += 1
            }
            guard let batch = open else { return sleeping(now) }
            let wanted = Set(rows.compactMap { row, r -> Key? in
                if case .key(let k, batch)? = r.waits, !holds(row) { return k }
                return nil
            })
            let anyWanted = Set(rows.compactMap { row, r -> Key? in
                if case .key(let k, _)? = r.waits, !holds(row) { return k }
                return nil
            })
            queue.removeAll { answers[$0.key] != nil || !anyWanted.contains($0.key) }
            if let q = queue.first(where: { wanted.contains($0.key) }) {
                out = (q, generation)
                return .ask(q)
            }
            open = nil
            let changed = release(batch, now)
            if !changed.isEmpty { return .change(changed) }
        }
    }

    /// The model's answer to `question`, nil when it failed. Its rows change with their batch.
    public mutating func answered(_ question: Question, with raw: String?) {
        if let active = out, active.question == question {
            out = nil
            guard active.generation == generation else { return }
        }
        let answer = ResponsiveTitle.accept(raw, for: question.key, measure: measure)
        if answers.updateValue(answer, forKey: question.key) == nil { answerOrder.append(question.key) }
        while answerOrder.count > ResponsiveTitle.answerLimit {
            answers[answerOrder.removeFirst()] = nil
        }
    }

    /// A row of the window whose resize runs: it shows what it shows, and nothing is asked for it, until the resize
    /// ends.
    private func holds(_ row: Row) -> Bool { resizing && held(row) }

    /// A row whose title has been still long enough (ResponsiveTitle.settle) joins the batch rows join now, without
    /// another layout pass.
    private mutating func enqueueStilled(_ now: Double) {
        for (row, var r) in rows where r.waits == nil && !holds(row) {
            guard case .ask(let q) = target(r, now) else { continue }
            r.waits = .key(q.key, batch: next)
            enqueue(q)
            rows[row] = r
        }
    }

    /// Nothing to do: the time the first title that changed is still, or nothing at all.
    private func sleeping(_ now: Double) -> Step {
        let due = rows.compactMap { row, r -> Double? in
            guard !holds(row), case .hold(let until) = target(r, now) else { return nil }
            return until
        }.min()
        return due.map { .sleep(until: $0) } ?? .wait
    }

    private mutating func enqueue(_ q: Question) {
        if !queue.contains(q) { queue.append(q) }
    }

    /// The batch's rows take the titles for their width, all at once.
    private mutating func release(_ batch: Int, _ now: Double) -> [Row: String] {
        var changed: [Row: String] = [:]
        for (row, var r) in rows where r.waits?.batch == batch && !holds(row) {
            r.waits = nil
            switch target(r, now) {
            case .text(let text, let writtenFor):
                if text != r.shown {
                    r.shown = text
                    r.shownFor = writtenFor
                    changed[row] = text
                }
            case .ask(let q):
                r.waits = .key(q.key, batch: next)
                enqueue(q)
            case .hold:
                break
            }
            rows[row] = r
        }
        return changed
    }

    /// The title when it fits; the page's own title for a page that keeps changing it; the short title shown while it
    /// was written for this title, still fits and the row has not grown by more than one class since (so a small resize
    /// doesn't swap it); the answer for the row's class; else a hold until the title is still, or a question.
    private func target(_ r: RowState, _ now: Double) -> Target {
        if r.width <= 0 || measure(r.title) <= r.width { return .text(r.title, writtenFor: nil) }
        if r.restless { return .text(r.title, writtenFor: nil) }
        let key = Key(title: r.title, widthClass: ResponsiveTitle.widthClass(r.width))
        if let made = r.shownFor, made.title == r.title, measure(r.shown) <= r.width, key.widthClass <= made.widthClass + 1 {
            return .text(r.shown, writtenFor: made)
        }
        if let answer = answers[key] {
            return answer.map { .text($0, writtenFor: key) } ?? .text(r.title, writtenFor: nil)
        }
        let characters = ResponsiveTitle.characters(of: r.title, fitting: Double(key.widthClass) * ResponsiveTitle.classWidth,
                                                     measure: measure)
        if unavailable || characters < ResponsiveTitle.fewestCharacters { return .text(r.title, writtenFor: nil) }
        if let changed = r.changedAt, now < changed + ResponsiveTitle.settle {
            return .hold(until: changed + ResponsiveTitle.settle)
        }
        return .ask(Question(key: key, characters: characters))
    }
}
