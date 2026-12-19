import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Notify Me's calls to the selected Max provider, one fresh session per call, each with its own small @Generable answer.
/// Which calls a check makes, and what their answers decide, is CraCore's
/// (`PageWatchJudging`); the test model (CRA_TIDY_FAKE_MODEL=1) is `PageWatchModelCalls.fixture`, chosen by the app's
/// wiring.
@MainActor
enum PageWatchModel {
    /// The longest answer is the any-change one: a sentence, a short check and a flag, with room for the structure.
    static let maximumResponseTokens = 160

    static var calls: PageWatchModelCalls {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return PageWatchModelCalls(
                condition: { await respond($0, PageWatchGeneratedCondition.self) { $0.reply } },
                question: { await respond($0, PageWatchGeneratedQuestion.self) { $0.question } },
                amounts: { await respond($0, PageWatchGeneratedAmounts.self) { PageWatchAmountsReply(before: $0.before, after: $0.after) } },
                evidence: { await respond($0, PageWatchGeneratedEvidence.self) { $0.line } },
                line: { await respond($0, PageWatchGeneratedLineAnswer.self) { $0.answer.value } },
                lines: { await respond($0, PageWatchGeneratedLineAnswer.self) { $0.answer.value } },
                anyChange: { await respond($0, PageWatchGeneratedAnswer.self) { PageWatchAnswer(matches: $0.matches, summary: $0.summary) } },
                countTokens: tokenCount, estimatedTokenCount: estimatesTokens)
        }
        #endif
        return PageWatchModelCalls(condition: { _ in .failed }, question: { _ in .failed }, amounts: { _ in .failed },
                                   evidence: { _ in .failed }, line: { _ in .failed }, lines: { _ in .failed },
                                   anyChange: { _ in .failed }, estimatedTokenCount: true)
    }

    /// Whether `tokenCount` is nil and `PageWatchPrompt` counts bytes instead, as before macOS 26.4.
    static var estimatesTokens: Bool {
        if #available(macOS 26.4, *) { return false }
        return true
    }

    /// The model's own count of a stage's request with that stage's answer schema, as Ask on Page measures its own (nil
    /// before macOS 26.4, which has no tokenizer: bytes are counted instead, never fewer than tokens).
    static var tokenCount: PageWatchPrompt.TokenCount? {
        #if canImport(FoundationModels)
        if #available(macOS 26.4, *) {
            return { stage, instructions, prompt in
                if MaxProvider.external { return (instructions.utf8.count + prompt.utf8.count + 2) / 3 + 256 }
                return switch stage {
                case .condition: try await count(PageWatchGeneratedCondition.self, instructions, prompt)
                case .question: try await count(PageWatchGeneratedQuestion.self, instructions, prompt)
                case .amounts: try await count(PageWatchGeneratedAmounts.self, instructions, prompt)
                case .evidence: try await count(PageWatchGeneratedEvidence.self, instructions, prompt)
                case .line, .lines: try await count(PageWatchGeneratedLineAnswer.self, instructions, prompt)
                case .anyChange: try await count(PageWatchGeneratedAnswer.self, instructions, prompt)
                }
            }
        }
        #endif
        return nil
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func respond<Answer: Generable, Value>(_ request: PageWatchModelRequest, _ type: Answer.Type,
                                                          _ value: (Answer) -> Value) async -> PageWatchReply<Value> {
        do {
            try Task.checkCancellation()
            if MaxProvider.external {
                let a = try await MaxProvider.answer(type, request.fitted.instructions, request.fitted.prompt)
                return .answer(value(a))
            }
            let session = LanguageModelSession(instructions: request.fitted.instructions)
            let result = try await session.respond(to: request.fitted.prompt, generating: Answer.self, options: options)
            return .answer(value(result.content))
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .refusal, .guardrailViolation: return .refused
            default:
                // The kind only: the error's description can quote the request, which holds page text.
                CraLog.note("Notify Me: the model failed at \(request.stage.rawValue) (\(kind(of: error)))")
                return .failed
            }
        } catch {
            return .failed
        }
    }

    @available(macOS 26.4, *)
    private static func count<Answer: Generable>(_ type: Answer.Type, _ instructions: String, _ prompt: String) async throws -> Int {
        try Task.checkCancellation()
        let model = SystemLanguageModel.default
        let session = LanguageModelSession(instructions: instructions)
        let segments: [Transcript.Segment] = [.text(.init(content: prompt))]
        let base = try await model.tokenCount(for: Array(session.transcript) + [.prompt(.init(segments: segments, options: options))])
        let schema = try await model.tokenCount(for: Answer.generationSchema)
        let typed = try await model.tokenCount(for: Array(session.transcript) + [.prompt(.init(segments: segments, options: options,
            responseFormat: .init(type: Answer.self)))])
        return max(typed, base + schema)
    }

    @available(macOS 26.0, *)
    private static var options: GenerationOptions {
        GenerationOptions(sampling: .greedy, maximumResponseTokens: maximumResponseTokens)
    }

    @available(macOS 26.0, *)
    private static func kind(of error: LanguageModelSession.GenerationError) -> String {
        switch error {
        case .exceededContextWindowSize: "context window"
        case .assetsUnavailable: "assets unavailable"
        case .rateLimited: "rate limited"
        case .concurrentRequests: "concurrent requests"
        case .decodingFailure: "decoding"
        case .unsupportedGuide: "unsupported guide"
        case .unsupportedLanguageOrLocale: "language"
        default: "other"
        }
    }
    #endif
}

#if canImport(FoundationModels)
// The answers' names and guides are part of the prompt: the model reads them. Each was measured with
// scripts/test-page-watch.sh --real against the alternatives noted, and a change to one is a change to the judgement.

/// `condition`: what the sentence alone says about a number. A direction and an amount are separate fields because
/// the model reliably copies an amount but often names "goes down" for "drops below $300"; CraCore combines them.
@available(macOS 26.0, *)
@Generable
enum PageWatchGeneratedDirection {
    case fallsBelowAnAmount, risesAboveAnAmount, goesDown, goesUp, notAboutANumber
}

/// Whether the sentence is about a discount, told apart from a price (`PageWatchCondition.isReduction`). A choice of
/// three with the price as one of them: asked as a flag ("true when the number is a discount, a saving or a price
/// cut") the model said yes to every sentence about a price, "the price drops below $300" included (11 of 24
/// sentences right, against 22 for this).
@available(macOS 26.0, *)
@Generable
enum PageWatchGeneratedNumberKind {
    case aPrice, aDiscountOrSaving, somethingElse
}

@available(macOS 26.0, *)
@Generable
struct PageWatchGeneratedCondition {
    @Guide(description: "The number the sentence is about, in one or two words, such as price, stock count or temperature; empty when the sentence is not about a number")
    var number: String
    var kind: PageWatchGeneratedDirection
    @Guide(description: "The amount the sentence names, copied as written, such as $300 or 150 Euro; empty when it names none")
    var amount: String
    // Last, and without the word "number" in its name or guide: the schema is part of the prompt, and as `numberIs`
    // ("What the number is: ...") it made the model name the number by its amount ("450" for "price") in 8 of the 38
    // sentences of the recorded and held-out cases, 11 as the first field, 4 like this with every verdict unchanged.
    @Guide(description: "A price is what something costs; a discount or saving is how much is taken off a price, as in 30% off")
    var asksAbout: PageWatchGeneratedNumberKind

    var reply: PageWatchConditionReply {
        let direction: PageWatchConditionReply.Direction = switch kind {
        case .fallsBelowAnAmount: .fallsBelow
        case .risesAboveAnAmount: .risesAbove
        case .goesDown: .goesDown
        case .goesUp: .goesUp
        case .notAboutANumber: .none
        }
        return PageWatchConditionReply(number: number, direction: direction, amount: amount, isReduction: asksAbout == .aDiscountOrSaving)
    }
}

/// `question`: its own call. Asked in the same answer as `condition`, the question lost the item it was about
/// ("Is a Leica M6 a listing?") and the judgement after it got worse (27 of 30 against 29).
@available(macOS 26.0, *)
@Generable
struct PageWatchGeneratedQuestion {
    @Guide(description: "The sentence turned into one short yes-or-no question about the page as it is now, in the sentence's language, keeping every name, size, colour, place, kind and amount it gives")
    var question: String
}

@available(macOS 26.0, *)
@Generable
struct PageWatchGeneratedAmounts {
    @Guide(description: "The number as it is written in the LINES REMOVED, copied exactly; empty when they do not show it")
    var before: String
    @Guide(description: "The number as it is written in the LINES ADDED, copied exactly; empty when they do not show it")
    var after: String
}

/// `evidence`: a line's number rather than the line copied out, so checking it is a lookup and a line the model
/// half-remembers can't pass for one of the page's. Measured: copying the line out missed a match (a time slot), and
/// it turned the injected comment down only because the model copied a fragment of it. Picking the line and
/// answering in one call got 27 of 30 (three false notifications) against 29 for two calls.
@available(macOS 26.0, *)
@Generable
struct PageWatchGeneratedEvidence {
    // Two lists of `PageWatchDiff.maximumLines`.
    @Guide(description: "The number of the one line that best answers yes to QUESTION, or 0 when no line does", .range(0...80))
    var line: Int
}

/// `line` and `lines`: a question with three answers. Measured on the 30 recorded changes, one line judged with a flag,
/// a five-way verdict ("will happen later", "a different item"), reasoning written before the answer, or the line's
/// neighbours shown with it, each got 24 to 26 right; this, with "does not say" sent on to all the changed lines,
/// 29: the model read "Only 3 left" as in stock only from the whole change, not with the line it replaced beside it.
@available(macOS 26.0, *)
@Generable
enum PageWatchGeneratedAnswerChoice {
    case yes, no, theLineDoesNotSay

    var value: PageWatchLineAnswer {
        switch self {
        case .yes: .yes
        case .no: .no
        case .theLineDoesNotSay: .doesNotSay
        }
    }
}

@available(macOS 26.0, *)
@Generable
struct PageWatchGeneratedLineAnswer {
    var answer: PageWatchGeneratedAnswerChoice
}

/// `anyChange`: what changed, then a check, then the verdict.
@available(macOS 26.0, *)
@Generable
struct PageWatchGeneratedAnswer {
    // Guided generation follows declaration order, and the small model's verdict follows what it has already written.
    // Measured with scripts/test-page-watch.sh --real: with the verdict first it either said yes to nearly every
    // change or, told to be strict, missed real matches. Saying what changed, then comparing that with what was asked
    // in `check` (never shown), keeps every match and cuts the false notifications.
    @Guide(description: "One short sentence, under twenty words, saying what changed on the page and naming the detail, such as the new price or date")
    var summary: String
    @Guide(description: "Under fifteen words: what WHAT TO LOOK FOR asks for, and whether the changed lines show exactly that")
    var check: String
    @Guide(description: "True only when the added or removed lines show what WHAT TO LOOK FOR asks about: that it has happened, or for any change, meaningful content rather than noise")
    var matches: Bool
}
#endif
