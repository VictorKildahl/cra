import CraCore
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Writes a page's summary with the device's own model (`MobileSummary` has the prompt and the
/// answer's shape). Nothing leaves the phone.
enum Summarizer {
    private static var language: String { AnswerLanguage.englishName }

    /// The summary, or why there is none: too little text, or the model wrote none (`MobileSummary.Failure`).
    static func summarize(title: String, text: String) async -> Result<MobileSummary.Answer, MobileSummary.Failure> {
        guard MobileSummary.canSummarize(text: text) else { return .failure(.tooLittleText) }
        let prompt = MobileSummary.prompt(title: title, text: text, language: language)
        do {
            if let answer = try await typed(prompt: prompt, title: title, text: text) { return .success(answer) }
        } catch where refused(error) {
            // A refusal ("May contain sensitive content" on a news story, #1294): plain text under the
            // guardrails Apple gives summarizing, which apply only to text answers, as Ask on Page does (#584).
            if let answer = try? await plain(prompt: prompt, title: title, text: text) { return .success(answer) }
        } catch {}
        return .failure(MobileSummary.Failure(text: text))
    }

    /// The typed answer (overview and sections with their symbols).
    private static func typed(prompt: String, title: String, text: String) async throws -> MobileSummary.Answer? {
        if let fake = LaunchOptions.fakeModelMode {
            try? await Task.sleep(for: .seconds(0.8))
            guard fake == .answers else { throw FakeRefusal() }
            return MobileSummary.fakeAnswer(title: title, text: text).cleaned
        }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions: MobileSummary.instructions)
            let response = try await session.respond(to: prompt, generating: GeneratedSummary.self, options: GenerationOptions(sampling: .greedy))
            return MobileSummary.Answer(overview: response.content.overview,
                                        sections: response.content.sections.map { .init(title: $0.title, body: $0.body, symbol: $0.symbol) }).cleaned
        }
        #endif
        return nil
    }

    /// The plain text answer under the permissive guardrails, read into its overview and sections.
    private static func plain(prompt: String, title: String, text: String) async throws -> MobileSummary.Answer? {
        if let fake = LaunchOptions.fakeModelMode {
            guard fake == .refusesTyped else { throw FakeRefusal() }
            return MobileSummary.answer(fromPlainText: MobileSummary.fakePlainText(title: title, text: text))
        }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations),
                                               instructions: MobileSummary.plainInstructions)
            let response = try await session.respond(to: prompt, options: GenerationOptions(sampling: .greedy))
            return MobileSummary.answer(fromPlainText: response.content)
        }
        #endif
        return nil
    }

    private static func refused(_ error: Error) -> Bool {
        if error is FakeRefusal { return true }
        #if canImport(FoundationModels)
        #if compiler(>=6.4) // Xcode 27: iOS 27's model throws this instead, and Xcode 26 doesn't know it.
        if #available(iOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .refusal, .guardrailViolation: return true
            default: return false
            }
        }
        #endif
        if #available(iOS 26.0, *), let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .refusal, .guardrailViolation: return true
            default: return false
            }
        }
        #endif
        return false
    }

    /// The fake model's refusal (`-CraFakeModel REFUSES` / `DECLINES`).
    private struct FakeRefusal: Error {}
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
private struct GeneratedSummary {
    @Guide(description: "One short paragraph saying what the page is about.")
    var overview: String
    @Guide(description: "Three to five sections covering the page's main points.", .count(3...5))
    var sections: [GeneratedSection]
}

@available(iOS 26.0, *)
@Generable
private struct GeneratedSection {
    @Guide(description: "A short title, two to five words.")
    var title: String
    @Guide(description: "Two or three sentences.")
    var body: String
    @Guide(description: "Relevant SF Symbol systemName, e.g. \"heart.fill\", \"leaf.fill\", \"clock.fill\"")
    var symbol: String
}
#endif
