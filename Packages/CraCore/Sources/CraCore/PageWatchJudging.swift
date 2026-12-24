import Foundation

/// One of the model's answers: the value, a refusal (its guardrails: the same request would be refused again, so the
/// check moves on) or a failure (tried again later).
public enum PageWatchReply<Value> {
    case answer(Value)
    case refused
    case failed
}

extension PageWatchReply: Equatable where Value: Equatable {}
extension PageWatchReply: Sendable where Value: Sendable {}

/// What one line, or the changed lines, say to the `question`.
public enum PageWatchLineAnswer: Equatable, Sendable { case yes, no, doesNotSay }

/// The number asked about, copied from the lines that disappeared (`before`) and appeared (`after`), each empty when
/// the model found none.
public struct PageWatchAmountsReply: Equatable, Sendable {
    public var before: String
    public var after: String

    public init(before: String, after: String) {
        self.before = before
        self.after = after
    }
}

/// One model call: the fitted request, and what it was made from (the test model answers from those).
public struct PageWatchModelRequest: Equatable, Sendable {
    public let fitted: PageWatchPrompt.Fitted
    /// The person's sentence for `condition` and `question`, the question for `evidence`, `line` and `lines`, the
    /// number's name for `amounts`, empty for `anyChange`.
    public let text: String
    /// The page lines the prompt shows, in its order: `evidence` numbers them from 1, `line` has its one line.
    public let lines: [String]
    /// The change being judged; empty for the sentence stages.
    public let diff: PageWatchDiff

    public var stage: PageWatchPrompt.Stage { fitted.stage }

    public init(fitted: PageWatchPrompt.Fitted, text: String, lines: [String], diff: PageWatchDiff) {
        self.fitted = fitted
        self.text = text
        self.lines = lines
        self.diff = diff
    }
}

/// The model's calls, one per `PageWatchPrompt.Stage`, and its tokenizer: the app's are the Mac's model
/// (PageWatchModel.swift), a harness scripts them, and `fixture` is the test model a scenario steers.
public struct PageWatchModelCalls {
    public typealias Call<Value> = (PageWatchModelRequest) async -> PageWatchReply<Value>

    public var condition: Call<PageWatchConditionReply>
    public var question: Call<String>
    public var amounts: Call<PageWatchAmountsReply>
    /// The number of the line `evidence` picked, 0 for none.
    public var evidence: Call<Int>
    public var line: Call<PageWatchLineAnswer>
    public var lines: Call<PageWatchLineAnswer>
    public var anyChange: Call<PageWatchAnswer>
    /// Nil counts UTF-8 bytes (`estimatedTokenCount`).
    public var countTokens: PageWatchPrompt.TokenCount?
    public var estimatedTokenCount: Bool

    public init(condition: @escaping Call<PageWatchConditionReply>, question: @escaping Call<String>,
                amounts: @escaping Call<PageWatchAmountsReply>, evidence: @escaping Call<Int>,
                line: @escaping Call<PageWatchLineAnswer>, lines: @escaping Call<PageWatchLineAnswer>,
                anyChange: @escaping Call<PageWatchAnswer>, countTokens: PageWatchPrompt.TokenCount? = nil,
                estimatedTokenCount: Bool = false) {
        self.condition = condition
        self.question = question
        self.amounts = amounts
        self.evidence = evidence
        self.line = line
        self.lines = lines
        self.anyChange = anyChange
        self.countTokens = countTokens
        self.estimatedTokenCount = estimatedTokenCount
    }

    /// The test model (CRA_TIDY_FAKE_MODEL=1), so a scenario can steer a check without Apple Intelligence: no sentence
    /// is about a number, the question is the sentence, and a watch matches when an added line contains its sentence
    /// (any case); a watch for any change always matches (`fixtureAnswer`).
    public static var fixture: PageWatchModelCalls {
        PageWatchModelCalls(
            condition: { _ in .answer(PageWatchConditionReply(number: "", direction: .none, amount: "")) },
            question: { .answer($0.text) },
            amounts: { _ in .answer(PageWatchAmountsReply(before: "", after: "")) },
            evidence: { request in
                let added = request.lines.prefix(request.fitted.addedShown)
                return .answer(added.firstIndex { $0.localizedCaseInsensitiveContains(request.text) }.map { $0 + 1 } ?? 0)
            },
            line: { _ in .answer(.yes) },
            lines: { _ in .answer(.no) },
            anyChange: { .answer(PageWatchPrompt.fixtureAnswer(lookFor: "", diff: $0.diff)) })
    }
}

/// What the model decided about a change.
public enum PageWatchJudgement: Equatable, Sendable {
    case answer(PageWatchAnswer)
    /// The model's guardrails refused: the same change would be refused again, so the watch moves on.
    case refused
    /// A call failed, or the change couldn't be measured: the old snapshot stays and the change is judged again.
    case failed
}

/// Notify Me's judgement of a changed page, in stages (`PageWatchPrompt` has each call). A sentence about a number is
/// decided by comparing the number before and after; any other sentence by the one changed line that best answers its
/// question, checked to be a line of the change, then asked about alone. Measured on scripts/test-page-watch.sh
/// --real's recorded changes (macOS 27.2.1): one call over the whole change gave 8 false notifications of 30, these
/// stages one (the injected line) and no missed match.
public enum PageWatchJudging {
    /// The most calls judging one change makes, beyond reading a sentence the watch has no condition for yet (which
    /// a check normally does at the baseline, when nothing is judged).
    public static let maximumCalls = 3

    public struct Result: Equatable, Sendable {
        public var judgement: PageWatchJudgement
        /// The sentence's reading when this check made it, for the watch to keep; nil when it had one already.
        public var condition: PageWatchCondition?
        /// Model calls made, the sentence's reading included.
        public var calls: Int
        /// The line of the page the number asked about was read from, when this check read it, for the watch to keep
        /// (`PageWatch.reading`).
        public var reading: String?

        public init(judgement: PageWatchJudgement, condition: PageWatchCondition? = nil, calls: Int = 0, reading: String? = nil) {
            self.judgement = judgement
            self.condition = condition
            self.calls = calls
            self.reading = reading
        }
    }

    /// Why the stages stopped early.
    private enum Stop: Error { case refused, failed }

    /// Counts the calls and turns refusals, failures and cancellation into `Stop`.
    private final class Asker {
        let calls: PageWatchModelCalls
        var made = 0
        /// The line the number was last read from before this check, and the one this check read it from.
        let known: String?
        var reading: String?
        init(_ calls: PageWatchModelCalls, known: String? = nil) {
            self.calls = calls
            self.known = known
        }

        func ask<Value>(_ call: PageWatchModelCalls.Call<Value>, _ request: PageWatchModelRequest) async throws -> Value {
            if Task.isCancelled { throw Stop.failed }
            made += 1
            let reply = await call(request)
            // A check cancelled while the model ran records nothing, whatever it said.
            if Task.isCancelled { throw Stop.failed }
            switch reply {
            case .answer(let value): return value
            case .refused: throw Stop.refused
            case .failed: throw Stop.failed
            }
        }

        /// A request that couldn't be measured is a failure, tried again later.
        func fitted(_ fit: () async throws -> PageWatchPrompt.Fitted?) async throws -> PageWatchPrompt.Fitted? {
            do { return try await fit() } catch { throw Stop.failed }
        }
    }

    /// `sentence` read once, from the sentence alone: two calls. A refused reading falls back to a sentence that isn't
    /// about a number, asked as it is, so a sentence the guardrails dislike still gets judged; a failure is nil.
    public static func condition(for sentence: String, calls: PageWatchModelCalls) async -> (condition: PageWatchCondition?, calls: Int) {
        let asker = Asker(calls)
        do {
            let c = try await read(sentence, asker)
            return (c, asker.made)
        } catch {
            return (nil, asker.made)
        }
    }

    private static func read(_ sentence: String, _ asker: Asker) async throws -> PageWatchCondition {
        let none = PageWatchConditionReply(number: "", direction: .none, amount: "")
        // A sentence too long to ask about (never, at its 300 characters) or refused reads as `fallback`.
        func ask<Value>(_ stage: PageWatchPrompt.Stage, _ call: PageWatchModelCalls.Call<Value>, fallback: Value) async throws -> Value {
            guard let fitted = try await asker.fitted({
                try await PageWatchPrompt.fit(stage, sentence: sentence, countTokens: asker.calls.countTokens,
                                              estimatedTokenCount: asker.calls.estimatedTokenCount)
            }) else { return fallback }
            do {
                return try await asker.ask(call, PageWatchModelRequest(fitted: fitted, text: sentence, lines: [], diff: .empty))
            } catch Stop.refused {
                return fallback
            }
        }
        let reply = try await ask(.condition, asker.calls.condition, fallback: none)
        let question = try await ask(.question, asker.calls.question, fallback: sentence)
        return PageWatchCondition(reply: reply, question: question, sentence: sentence)
    }

    /// `diff` of `watch`'s page judged against what it watches for.
    public static func judge(_ watch: PageWatch, diff: PageWatchDiff, language: String, calls: PageWatchModelCalls) async -> Result {
        let asker = Asker(calls, known: watch.reading)
        var derived: PageWatchCondition?
        do {
            let answer: PageWatchAnswer
            if watch.watchesAnyChange {
                answer = try await anyChange(watch, diff: diff, language: language, asker)
            } else {
                let condition: PageWatchCondition
                if let kept = watch.condition {
                    condition = kept
                } else {
                    condition = try await read(watch.lookFor, asker)
                    derived = condition
                }
                answer = try await judge(condition, diff: diff, asker)
            }
            return Result(judgement: .answer(answer), condition: derived, calls: asker.made, reading: asker.reading)
        } catch Stop.refused {
            return Result(judgement: .refused, condition: derived, calls: asker.made)
        } catch {
            return Result(judgement: .failed, condition: derived, calls: asker.made)
        }
    }

    private static func anyChange(_ watch: PageWatch, diff: PageWatchDiff, language: String, _ asker: Asker) async throws -> PageWatchAnswer {
        guard let fitted = try await asker.fitted({
            try await PageWatchPrompt.fitAnyChange(title: watch.title, url: watch.url, diff: diff, language: language,
                                                   countTokens: asker.calls.countTokens, estimatedTokenCount: asker.calls.estimatedTokenCount)
        }) else {
            // Lines are capped well under the budget, so this is a tokenizer that disagrees; asking again would too.
            return noMatch(diff)
        }
        let request = PageWatchModelRequest(fitted: fitted, text: "", lines: PageWatchPrompt.numbered(diff, fitted), diff: diff)
        return try await asker.ask(asker.calls.anyChange, request)
    }

    private static func judge(_ condition: PageWatchCondition, diff: PageWatchDiff, _ asker: Asker) async throws -> PageWatchAnswer {
        let start = asker.made
        let counts = (countTokens: asker.calls.countTokens, estimated: asker.calls.estimatedTokenCount)
        if condition.isNumeric, let decided = try await amounts(condition, in: diff, asker) {
            return decided.matches ? decided : noMatch(diff)
        }
        // Not about a number, or the number didn't show in the change: the line that best answers the question. Of
        // a change too long to show whole, the lines that have most to do with the question.
        let whole = diff
        let diff = whole.focused(on: condition.question)
        guard let fitted = try await asker.fitted({
            try await PageWatchPrompt.fitEvidence(question: condition.question, diff: diff, countTokens: counts.countTokens,
                                                  estimatedTokenCount: counts.estimated)
        }) else { return noMatch(whole) }
        let numbered = PageWatchPrompt.numbered(diff, fitted)
        let picked = try await asker.ask(asker.calls.evidence, PageWatchModelRequest(fitted: fitted, text: condition.question,
                                                                                    lines: numbered, diff: diff))
        // Only a number the prompt showed is a line of the change; anything else, or 0, is no evidence.
        guard let evidence = evidence(picked, numbered: numbered, addedShown: fitted.addedShown) else { return noMatch(whole) }
        guard let lineFitted = try await asker.fitted({
            try await PageWatchPrompt.fitLine(question: condition.question, line: evidence.line, appeared: evidence.appeared,
                                              countTokens: counts.countTokens, estimatedTokenCount: counts.estimated)
        }) else { return noMatch(whole) }
        let said = try await asker.ask(asker.calls.line, PageWatchModelRequest(fitted: lineFitted, text: condition.question,
                                                                              lines: [evidence.line], diff: diff))
        switch said {
        case .yes: return PageWatchAnswer(matches: true, summary: evidence.line)
        case .no: return noMatch(whole)
        case .doesNotSay:
            // One line can be too little to tell (measured: "Only 3 left" read as in stock only from the whole change),
            // so the question goes to all the changed lines, while the ceiling allows.
            guard asker.made - start < maximumCalls, let allFitted = try await asker.fitted({
                try await PageWatchPrompt.fitLines(question: condition.question, diff: diff, countTokens: counts.countTokens,
                                                   estimatedTokenCount: counts.estimated)
            }) else { return noMatch(whole) }
            let all = try await asker.ask(asker.calls.lines, PageWatchModelRequest(
                fitted: allFitted, text: condition.question, lines: PageWatchPrompt.numbered(diff, allFitted), diff: diff))
            return all == .yes ? PageWatchAnswer(matches: true, summary: evidence.line) : noMatch(whole)
        }
    }

    /// The number `condition` is about, copied by the model from `diff`'s lines (of a change too long to show whole,
    /// those with a number and most to do with it) and compared in code; nil when they don't decide it.
    private static func amounts(_ condition: PageWatchCondition, in diff: PageWatchDiff, _ asker: Asker) async throws -> PageWatchAnswer? {
        let shown = diff.focused(on: condition.quantity, amountsFirst: true)
        guard let fitted = try await asker.fitted({
            try await PageWatchPrompt.fitAmounts(quantity: condition.quantity, reduction: condition.isReduction, diff: shown,
                                                 countTokens: asker.calls.countTokens,
                                                 estimatedTokenCount: asker.calls.estimatedTokenCount)
        }) else { return nil }
        let reply = try await asker.ask(asker.calls.amounts, PageWatchModelRequest(
            fitted: fitted, text: condition.quantity, lines: PageWatchPrompt.numbered(shown, fitted), diff: shown))
        let decided = decide(condition, reply, diff: shown, known: asker.known)
        asker.reading = decided?.reading
        return decided?.answer
    }

    /// Whether a page just taken as a watch's baseline already shows what `condition` asks for: its `lines` (the
    /// snapshot) read as lines that all appeared. Only a limit is asked about (`PageWatchCondition.judgedAtBaseline`),
    /// in one call: a price already under the amount would otherwise say nothing until it fell further, and the
    /// person would wait for a notification that was owed at the start. A direction has nothing to compare with yet,
    /// and a question ("is there a new post?") can't be told from one look at a page.
    public static func judgeBaseline(_ condition: PageWatchCondition, lines: [String], calls: PageWatchModelCalls) async -> Result {
        let none = PageWatchAnswer(matches: false, summary: "")
        guard condition.judgedAtBaseline else { return Result(judgement: .answer(none)) }
        let asker = Asker(calls)
        do {
            let answer = try await amounts(condition, in: PageWatchDiff(old: [], new: PageWatchDiff.snapshot(lines)), asker)
            return Result(judgement: .answer(answer?.matches == true ? answer! : none), calls: asker.made, reading: asker.reading)
        } catch Stop.refused {
            return Result(judgement: .refused, calls: asker.made)
        } catch {
            return Result(judgement: .failed, calls: asker.made)
        }
    }

    /// The amounts the model copied, checked against the change and compared, with the line the new value stands on;
    /// nil when they don't decide it.
    ///
    /// `known` is the line the number was read from before (`PageWatch.reading`). A new value without its old one
    /// only appeared; while the known line is still on the page the number itself hasn't changed, so what appeared is
    /// another amount beside it. Measured: with "Or $29.17 per month for 12 months" added under an unchanged $349.99
    /// the model copies $29.17 as the price whatever its instructions say, and a watch for under $300 notified.
    static func decide(_ condition: PageWatchCondition, _ reply: PageWatchAmountsReply, diff: PageWatchDiff,
                       known: String? = nil) -> (answer: PageWatchAnswer, reading: String?)? {
        // The new value must be in an added line and the old one in a removed line: a copied amount that isn't there
        // (made up, or the other side's) counts as not shown.
        guard let after = PageWatchAmount.found(reply.after, in: diff.added) else { return nil }
        let before = PageWatchAmount.found(reply.before, in: diff.removed)
        if before == nil, let known, !diff.removes(known) { return (noMatch(diff), nil) }
        guard let matches = condition.decide(before: before?.value, after: after.value) else { return nil }
        guard matches else { return (noMatch(diff), after.line) }
        let summary = before.map { L10n.tr("\(shown(reply.after, after)), was \(shown(reply.before, $0))") } ?? after.line
        return (PageWatchAnswer(matches: true, summary: summary), after.line)
    }

    /// An amount as the notification shows it: the model's copy. `PageWatchAmount.found` takes the page's sign over
    /// a copy that got it wrong, and then the copy is shown with that sign. Not the page's line in its place: the
    /// amount can stand anywhere in a long one, and shortening the line could cut it off.
    static func shown(_ copied: String, _ found: (value: Double, line: String)) -> String {
        let text = amountText(copied)
        if PageWatchAmount.value(text) == found.value { return text }
        var signed = text
        if found.value < 0 {
            signed = "-" + text
        } else if let minus = text.firstIndex(where: PageWatchAmount.minusSigns.contains) {
            signed.remove(at: minus)
        }
        // Whatever else the copy is (clipped mid-number), the value compared is what gets shown.
        return PageWatchAmount.value(signed) == found.value ? signed : String(format: "%g", found.value)
    }

    /// The line numbered `n` in `numbered` and whether it appeared (it is one of the first `addedShown`), or nil.
    static func evidence(_ n: Int, numbered: [String], addedShown: Int) -> (line: String, appeared: Bool)? {
        guard numbered.indices.contains(n - 1) else { return nil }
        return (numbered[n - 1], n <= addedShown)
    }

    /// A change that isn't what was asked for, summed up by its first line in the page's own words.
    static func noMatch(_ diff: PageWatchDiff) -> PageWatchAnswer {
        PageWatchAnswer(matches: false, summary: diff.added.first ?? diff.removed.first ?? "")
    }

    static func amountText(_ text: String) -> String {
        TidyTabs.clip(PageWatch.oneLine(text), 40)
    }
}

extension PageWatchDiff {
    /// No change: what the sentence stages carry as their diff.
    static let empty = PageWatchDiff(old: [], new: [])
}
