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

    /// The words of a text: its runs between spaces that hold a letter or a digit, so "–" and "|" are none.
    public static func words(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).filter { $0.contains { $0.isLetter || $0.isNumber } }.count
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
/// app calls `show` from each row's layout, runs `step()` on the next turn of the run loop and after each answer, sends
/// each `.ask` to the model and hands its answer to `answered`, and sets the titles each `.change` names.
///
/// Rows change in batches, never one after another. The rows that start to wait for the model together (one layout
/// pass: a launch, a space shown, the end of a resize) form a batch, and its rows change in one go when the last of
/// its answers comes: the prototype swapped 11 rows one by one over 0.7 to 5.0 s at launch. A row that starts to wait
/// while a batch is out goes in the next one, so a page that keeps changing its title can't hold the others.
///
/// While a drag of the sidebar's edge or a live resize of the window runs (`resizeBegan` to `resizeEnded`), no row
/// changes and nothing is asked: the label cuts what it shows. When it ends, every row that has to change goes in one
/// batch for its final width, so it changes once: the prototype asked for every class a drag went through, and a drag
/// from 260 to 164 pt changed 8 of 18 rows twice, the last 3 s after the drag ended.
///
/// One question is out at a time (questions at once measured slower on the Mac's model), oldest first, and only for a
/// key a row of the batch still waits for. Answers are kept per page title and width class, so no key is asked twice.
public struct ResponsiveTitleBoard<Row: Hashable> {
    public typealias Key = ResponsiveTitle.Key

    public struct Question: Hashable, Sendable {
        public let key: Key
        /// The characters of the title that fit the class: the prompt's limit.
        public let characters: Int
    }

    public enum Step: Equatable {
        /// Send this question to the model, then hand its answer to `answered`.
        case ask(Question)
        /// Set these rows' titles now.
        case change([Row: String])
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
        var width: Double
        /// What the row shows: its page title (cut by the label when it doesn't fit) or a short title.
        var shown: String
        /// The width class the shown short title was written for.
        var shownClass: Int?
        var waits: Wait?
    }

    private enum Target {
        case text(String, writtenFor: Int?)
        case ask(Question)
    }

    /// The width of a text as a row draws it.
    public var measure: (String) -> Double
    /// The Mac has no model: rows keep their page titles and nothing is asked.
    public var unavailable = false
    /// The answers so far; nil: the row keeps its page title.
    public private(set) var answers: [Key: String?] = [:]
    /// A drag of the sidebar's edge or a live resize of the window runs.
    public private(set) var resizing = false
    private var rows: [Row: RowState] = [:]
    private var queue: [Question] = []
    private var out: Question?
    /// The batch whose questions are out, and the one rows join now.
    private var open: Int?
    private var next = 0

    public init(measure: @escaping (String) -> Double) {
        self.measure = measure
    }

    /// Rows that wait for a batch to change.
    public var waiting: Int { rows.values.filter { $0.waits != nil }.count }

    /// The text `row` shows now for `title` in `width` points. A row shown for the first time, or whose page changed
    /// its title, shows what it can at once: that is not a change the model made. Else it keeps what it shows, and the
    /// new title comes with its batch; a row in no batch whose title is known changes at once (a button that came
    /// into the row, a double click on the sidebar's edge already ended as a resize).
    public mutating func show(_ row: Row, title: String, width: Double) -> String {
        let old = rows[row].flatMap { $0.title == title ? $0 : nil }
        var r = old ?? RowState(title: title, width: width, shown: title)
        r.width = width
        defer { rows[row] = r }
        if resizing { return r.shown }
        switch target(r) {
        case .text(let text, let writtenFor):
            if text == r.shown {
                r.waits = nil
            } else if let w = r.waits {
                r.waits = .held(batch: w.batch)
            } else {
                r.shown = text
                r.shownClass = writtenFor
            }
        case .ask(let q):
            if case .key(q.key, _)? = r.waits { break }
            r.waits = .key(q.key, batch: next)
            enqueue(q)
        }
        return r.shown
    }

    /// A row that went away, or that shows a name of its own.
    public mutating func forget(_ row: Row) {
        rows[row] = nil
    }

    public mutating func resizeBegan() {
        resizing = true
    }

    /// Every row that has to change for its final width goes in one batch.
    public mutating func resizeEnded() {
        guard resizing else { return }
        resizing = false
        open = nil
        let batch = next
        for (row, var r) in rows {
            switch target(r) {
            case .text(let text, _):
                r.waits = text == r.shown ? nil : .held(batch: batch)
            case .ask(let q):
                r.waits = .key(q.key, batch: batch)
                enqueue(q)
            }
            rows[row] = r
        }
    }

    public mutating func step() -> Step {
        guard !resizing, out == nil else { return .wait }
        while true {
            if open == nil {
                guard rows.values.contains(where: { $0.waits?.batch == next }) else { return .wait }
                open = next
                next += 1
            }
            guard let batch = open else { return .wait }
            let wanted = Set(rows.values.compactMap { r -> Key? in
                if case .key(let k, batch)? = r.waits { return k }
                return nil
            })
            let anyWanted = Set(rows.values.compactMap { r -> Key? in
                if case .key(let k, _)? = r.waits { return k }
                return nil
            })
            queue.removeAll { answers[$0.key] != nil || !anyWanted.contains($0.key) }
            if let q = queue.first(where: { wanted.contains($0.key) }) {
                out = q
                return .ask(q)
            }
            open = nil
            let changed = release(batch)
            if !changed.isEmpty { return .change(changed) }
        }
    }

    /// The model's answer to `question`, nil when it failed. Its rows change with their batch.
    public mutating func answered(_ question: Question, with raw: String?) {
        if out == question { out = nil }
        answers[question.key] = .some(ResponsiveTitle.accept(raw, for: question.key, measure: measure))
    }

    private mutating func enqueue(_ q: Question) {
        if !queue.contains(q) { queue.append(q) }
    }

    /// The batch's rows take the titles for their width, all at once.
    private mutating func release(_ batch: Int) -> [Row: String] {
        var changed: [Row: String] = [:]
        for (row, var r) in rows where r.waits?.batch == batch {
            r.waits = nil
            switch target(r) {
            case .text(let text, let writtenFor):
                if text != r.shown {
                    r.shown = text
                    r.shownClass = writtenFor
                    changed[row] = text
                }
            case .ask(let q):
                r.waits = .key(q.key, batch: next)
                enqueue(q)
            }
            rows[row] = r
        }
        return changed
    }

    /// The title when it fits; the short title shown while it fits and the row has not grown by more than one class
    /// since it was written, so a small resize doesn't swap it; else the answer for the row's class.
    private func target(_ r: RowState) -> Target {
        if r.width <= 0 || measure(r.title) <= r.width { return .text(r.title, writtenFor: nil) }
        let key = Key(title: r.title, widthClass: ResponsiveTitle.widthClass(r.width))
        if r.shown != r.title, let made = r.shownClass, measure(r.shown) <= r.width, key.widthClass <= made + 1 {
            return .text(r.shown, writtenFor: made)
        }
        if let answer = answers[key] {
            return answer.map { .text($0, writtenFor: key.widthClass) } ?? .text(r.title, writtenFor: nil)
        }
        let characters = ResponsiveTitle.characters(of: r.title, fitting: Double(key.widthClass) * ResponsiveTitle.classWidth,
                                                     measure: measure)
        if unavailable || characters < ResponsiveTitle.fewestCharacters { return .text(r.title, writtenFor: nil) }
        return .ask(Question(key: key, characters: characters))
    }
}
