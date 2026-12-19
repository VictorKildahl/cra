import Foundation

/// Responsive tab titles, after Dia's demo: when a tab's page title doesn't fit its sidebar row, the Mac's model writes
/// a shorter one for about the row's width. This holds the prompt and how an answer is read; `ResponsiveTitleBoard`
/// decides what each row shows and when. Measuring text and asking the model belong to the app (ResponsiveTitles).
public enum ResponsiveTitle {
    /// A title is asked for once per width class, this many points wide.
    public static let classWidth = 16.0
    /// A row with room for fewer characters than this keeps the cut title.
    public static let fewestCharacters = 8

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

    public static let instructions = """
        You shorten the titles of browser tabs so that they fit a narrow sidebar. Keep the words that \
        tell this page apart from other pages: the subject first, the site name only if there is room. \
        Drop separators, filler words and a repeated site name. Keep the language of the title. Answer \
        with the shorter title only: no quotes, no explanation.
        """

    /// The model keeps a word limit better than a character limit, so the prompt gives both.
    public static func prompt(title: String, characters: Int) -> String {
        let words = max(1, characters / 7)
        return "Title: \(title)\nWrite it in at most \(words) \(words == 1 ? "word" : "words") and at most \(characters) characters."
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

    /// The short title a row may show for `key`, or nil when the row keeps the page title: an answer wider than its
    /// class and the next one would be cut too.
    public static func accept(_ raw: String?, for key: Key, measure: (String) -> Double) -> String? {
        guard let text = clean(raw, title: key.title) else { return nil }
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
/// app calls `show` from each row's layout, sends each `.ask` of `step()` to the model and hands its answer to
/// `answered`, and sets the titles each `.change` names. One question is out at a time (questions at once measured
/// slower on the Mac's model), oldest first, and only for a key a row still waits for. Answers are kept per page title
/// and width class, so no key is asked twice.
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

    private struct RowState {
        var title: String
        var width: Double
        /// What the row shows: its page title (cut by the label when it doesn't fit) or a short title.
        var shown: String
        /// The width class the shown short title was written for.
        var shownClass: Int?
        var waits: Key?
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
    private var rows: [Row: RowState] = [:]
    private var queue: [Question] = []
    private var out: Question?
    private var changes: [Row: String] = [:]

    public init(measure: @escaping (String) -> Double) {
        self.measure = measure
    }

    /// The text `row` shows now for `title` in `width` points.
    public mutating func show(_ row: Row, title: String, width: Double) -> String {
        var r = rows[row] ?? RowState(title: title, width: width, shown: title)
        if r.title != title { r = RowState(title: title, width: width, shown: title) }
        r.width = width
        switch target(r) {
        case .text(let text, let writtenFor):
            r.waits = nil
            r.shown = text
            r.shownClass = writtenFor
        case .ask(let q):
            if r.waits != q.key {
                r.waits = q.key
                if !queue.contains(q) { queue.append(q) }
            }
            // While the model works: the short title shown while it fits, else the page title.
            if r.shown != title, measure(r.shown) > width { r.shown = title; r.shownClass = nil }
        }
        rows[row] = r
        return r.shown
    }

    /// A row that went away, or that shows a name of its own.
    public mutating func forget(_ row: Row) {
        rows[row] = nil
        changes[row] = nil
    }

    public mutating func resizeBegan() {}

    public mutating func resizeEnded() {}

    public mutating func step() -> Step {
        if !changes.isEmpty {
            defer { changes = [:] }
            return .change(changes)
        }
        guard out == nil else { return .wait }
        let wanted = Set(rows.values.compactMap(\.waits))
        queue.removeAll { !wanted.contains($0.key) || answers[$0.key] != nil }
        guard let next = queue.first else { return .wait }
        out = next
        return .ask(next)
    }

    /// The model's answer to `question`, nil when it failed.
    public mutating func answered(_ question: Question, with raw: String?) {
        if out == question { out = nil }
        answers[question.key] = .some(ResponsiveTitle.accept(raw, for: question.key, measure: measure))
        for (row, var r) in rows where r.waits == question.key {
            r.waits = nil
            if case .text(let text, let writtenFor) = target(r), text != r.shown {
                r.shown = text
                r.shownClass = writtenFor
                changes[row] = text
            }
            rows[row] = r
        }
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
