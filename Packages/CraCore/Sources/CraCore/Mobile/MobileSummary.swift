import Foundation

/// Arc Search's page summary ("Summarize" in the page menu, or a pinch): a paragraph, then a few
/// titled sections. In Cra the device's own model writes it; these are its instructions, the
/// prompt, and the shape of the answer.
public enum MobileSummary {
    public struct Section: Equatable, Sendable, Identifiable {
        public var title: String
        public var body: String
        /// An SF Symbol name the model picked for the section's round icon, when it picked one.
        public var symbol: String?
        public var id: String { title }

        public init(title: String, body: String, symbol: String? = nil) {
            self.title = title
            self.body = body
            self.symbol = symbol
        }
    }

    public struct Answer: Equatable, Sendable {
        public var overview: String
        public var sections: [Section]

        public init(overview: String, sections: [Section]) {
            self.overview = overview
            self.sections = sections
        }

        /// The summary as text for Copy and Share: the page's title, the overview, each section
        /// under its title, then the credit and the page's address (trackers removed).
        public func plainText(title: String, address: String?) -> String {
            var parts: [String] = []
            let heading = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !heading.isEmpty { parts.append(heading) }
            if !overview.isEmpty { parts.append(overview) }
            parts += sections.map { "\($0.title)\n\($0.body)" }
            var credit = MobileSummary.credit
            if let address, !address.isEmpty { credit += "\n" + CleanURL.withoutTrackers(address) }
            parts.append(credit)
            return parts.joined(separator: "\n\n")
        }

        /// Trimmed, without empty sections; nil when the model said nothing usable.
        public var cleaned: Answer? {
            let overview = overview.trimmingCharacters(in: .whitespacesAndNewlines)
            let sections = sections.compactMap { section -> Section? in
                let title = section.title.trimmingCharacters(in: .whitespacesAndNewlines)
                var body = section.body.trimmingCharacters(in: .whitespacesAndNewlines)
                let symbol = section.symbol?.trimmingCharacters(in: .whitespacesAndNewlines)
                if let symbol, symbol.contains("."),
                   let suffix = body.range(of: symbol, options: [.anchored, .backwards, .literal]) {
                    let prefix = body[..<suffix.lowerBound]
                    if prefix.isEmpty || prefix.last?.isWhitespace == true {
                        body = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                return title.isEmpty || body.isEmpty ? nil : Section(title: title, body: body, symbol: symbol?.isEmpty == false ? symbol : nil)
            }
            return overview.isEmpty && sections.isEmpty ? nil : Answer(overview: overview, sections: Array(sections.prefix(maxSections)))
        }
    }

    public static let maxSections = 5
    /// The on-device model reads 4,096 tokens in all: about 6,000 characters of page leave room
    /// for the instructions and the answer.
    public static let maxTextLength = 6_000

    public static let instructions = """
    You summarize a web page for someone who has not read it. Write one short paragraph that says what the page is about, \
    then three to five sections, each with a short title and two or three sentences. Stay with what the page says. \
    Keep the writer's point of view. Do not mention that you are summarizing.
    """

    /// The instructions when the model refused the typed answer (#1294). Apple's permissive guardrails,
    /// made for summarizing text the user brings, apply only to plain text answers, so the sections come
    /// back as lines that start with "## ", read by `answer(fromPlainText:)`.
    public static let plainInstructions = """
    You summarize a web page for someone who has not read it. Write one short paragraph that says what the page is about. \
    Then write three to five sections. Start each section with its title, two to five words, on a line of its own after "## ", \
    and put two or three sentences under it. Stay with what the page says. Keep the writer's point of view. \
    Do not mention that you are summarizing.
    """

    /// A plain text summary read into its overview and sections: lines starting with "#" or written all
    /// in bold are titles, the text before the first title is the overview. Without any title the whole
    /// text is the overview; with nothing before the first title, that section's text is (measured: the
    /// model titled its opening paragraph with the page's headline). Nil when nothing usable is left.
    public static func answer(fromPlainText text: String) -> Answer? {
        var overview: [String] = []
        var sections: [(title: String, lines: [String])] = []
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let title = title(of: line) {
                sections.append((title, []))
            } else if sections.isEmpty {
                overview.append(line)
            } else {
                sections[sections.count - 1].lines.append(line)
            }
        }
        let joined = { (lines: [String]) in lines.filter { !$0.isEmpty }.joined(separator: " ") }
        if joined(overview).isEmpty, sections.count > 1 {
            overview = sections.removeFirst().lines
        }
        let opening = sections.isEmpty
            ? overview.split(separator: "", omittingEmptySubsequences: true).map { joined(Array($0)) }.joined(separator: "\n\n")
            : joined(overview)
        return Answer(overview: opening, sections: sections.map { Section(title: $0.title, body: joined($0.lines)) }).cleaned
    }

    /// The title on a line ("## Title", "**Title**"), or nil for an ordinary line.
    private static func title(of line: String) -> String? {
        if line.hasPrefix("#") {
            return String(line.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
        }
        if line.count > 4, line.hasPrefix("**"), line.hasSuffix("**") {
            let inner = line.dropFirst(2).dropLast(2)
            return inner.contains("**") ? nil : inner.trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// Why there is no summary: the page has too little text, or the model wrote none (it refused even
    /// the plain text summary, or failed). Only the first says the page is too short (#1294).
    public enum Failure: Error, Equatable, Sendable {
        case tooLittleText
        case notWritten

        /// The failure for a page with `text` once the model has given up on it.
        public init(text: String) {
            self = MobileSummary.canSummarize(text: text) ? .notWritten : .tooLittleText
        }

        public var message: String {
            switch self {
            case .tooLittleText: L10n.tr("This page has too little text to summarize.")
            case .notWritten: L10n.tr("Apple Intelligence couldn't summarize this page.")
            }
        }
    }

    /// The page as handed to the model: its title, then its text cut at a sentence where it can be.
    public static func prompt(title: String, text: String, language: String) -> String {
        "Answer in \(language).\n\nWEB PAGE:\n<webpage>\nTitle: \(title)\n\(clipped(text))\n</webpage>"
    }

    /// `text` without runs of blank space, cut to `maxTextLength` at the last sentence end in reach.
    public static func clipped(_ text: String, limit: Int = maxTextLength) -> String {
        let tidy = text.split(whereSeparator: \.isNewline).map { $0.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ") }
            .filter { !$0.isEmpty }.joined(separator: "\n")
        guard tidy.count > limit else { return tidy }
        let cut = String(tidy.prefix(limit))
        if let end = cut.lastIndex(where: { ".!?".contains($0) }), cut.distance(from: cut.startIndex, to: end) > limit / 2 {
            return String(cut[...end])
        }
        return cut
    }

    /// Whether a page has enough text to be worth summarizing.
    public static func canSummarize(text: String) -> Bool {
        clipped(text).count >= 200
    }

    /// The footer under every summary.
    public static let credit = L10n.tr("Summarized for you by Cra")

    /// A stand-in answer for tests, built from the page's own first sentences.
    public static func fakeAnswer(title: String, text: String) -> Answer {
        let sentences = clipped(text).split(whereSeparator: { ".!?\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let overview = sentences.first.map { $0 + "." } ?? title
        let sections = sentences.dropFirst().prefix(3).enumerated().map { Section(title: "Point \($0.offset + 1)", body: $0.element + ".") }
        return Answer(overview: overview, sections: sections)
    }

    /// `fakeAnswer` as the plain text the permissive model writes after a refusal, for tests.
    public static func fakePlainText(title: String, text: String) -> String {
        let answer = fakeAnswer(title: title, text: text)
        return ([answer.overview] + answer.sections.map { "## \($0.title)\n\($0.body)" }).joined(separator: "\n\n")
    }
}
