import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The feature's on-device adapter. Every attempt owns its fitted ID mapping and a fresh session.
@MainActor
enum TidyTabsModel {
    struct Answer {
        let request: TidyTabs.Request
        let proposals: [TidyTabs.Proposal]
    }
    enum Failure: Error {
        case unavailable
        case contextLimit(TidyTabs.Request)
    }
    typealias Attempt = @MainActor (TidyTabs.Request) async throws -> Answer

    static var promptByteLimit: Int {
        #if canImport(FoundationModels)
        if #available(macOS 26.4, *) { return TidyTabs.maximumPromptBytes }
        #endif
        return TidyTabs.fallbackPromptBytes
    }

    /// Whether a request names Today's groups (#2167). macOS 27's model reuses them for tabs that fit and
    /// left an unrelated "Lisbon Trip" and "Gardening" with 0 of 174 tabs (20 Dec 2026, macOS 27.3); macOS 26's
    /// filed 35 of 41 tabs into listed groups (#443), so there they still only join by name.
    static var listsExistingGroups: Bool {
        if #available(macOS 27, *) { return true }
        return false
    }

    /// One context-specific retry only. Other errors and cancellation propagate to the caller.
    static func group(_ request: TidyTabs.Request, attempt: Attempt? = nil) async throws -> Answer {
        let respond = attempt ?? nativeAttempt
        try Task.checkCancellation()
        do {
            return try await respond(request)
        } catch Failure.contextLimit(let failed) {
            try Task.checkCancellation()
            guard let reduced = failed.reduced() else { throw Failure.contextLimit(failed) }
            return try await respond(reduced)
        }
    }

    private static func nativeAttempt(_ initial: TidyTabs.Request) async throws -> Answer {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let model = SystemLanguageModel.default
            guard model.availability == .available else { throw Failure.unavailable }
            var request = initial
            let modelInstructions = initial.modelInstructions
            do {
                if #available(macOS 26.4, *) {
                    // Exact SDK counts per component; 256 tokens reserve message/framing overhead.
                    let instructions = try await model.tokenCount(for: Instructions { modelInstructions })
                    let schema = try await model.tokenCount(for: TidyAnswer.generationSchema)
                    let fixed = instructions + schema + TidyTabs.framingTokens
                    while try await model.tokenCount(for: request.prompt) + fixed + request.responseTokens > model.contextSize {
                        guard let reduced = request.reduced() else { throw Failure.contextLimit(request) }
                        request = reduced
                    }
                } else {
                    guard let fitted = request.fittingEstimatedContext(model.contextSize) else {
                        throw Failure.contextLimit(request)
                    }
                    request = fitted
                }
                try Task.checkCancellation()
                let session = LanguageModelSession(model: model, instructions: modelInstructions)
                let answer = try await session.respond(to: request.prompt, generating: TidyAnswer.self,
                                                       options: GenerationOptions(sampling: .greedy,
                                                                                  maximumResponseTokens: request.responseTokens))
                return Answer(request: request, proposals: TidyTabs.proposals(answer.content.assignments.map { ($0.tab, $0.group) }))
            } catch where LanguageModelFailure(error) == .contextWindow {
                throw Failure.contextLimit(request)
            }
        }
        #endif
        throw Failure.unavailable
    }
}

#if canImport(FoundationModels)
/// Arc's "array of group assignments": a group name for every tab, in order (TidyTabs.instructions).
@available(macOS 26.0, *)
@Generable
struct TidyAnswer {
    @Guide(description: "One assignment for every tab, in the tabs' order")
    var assignments: [TidyAssignment]
}

@available(macOS 26.0, *)
@Generable
struct TidyAssignment {
    @Guide(description: "The tab's id")
    var tab: Int
    @Guide(description: "The name of the tab's group: the topic, trip, task or project it shares with other tabs, in one to three words")
    var group: String
}
#endif
