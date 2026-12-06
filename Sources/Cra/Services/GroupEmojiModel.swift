import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// The model call behind Add emoji to new tab groups: one emoji for a group's tab titles, or nil. GroupEmojiService
/// decides when to ask and saves the answer.
@MainActor
protocol GroupEmojiModel {
    func emoji(titles: [String]) async -> String?
}

/// The Mac's own Apple Intelligence model, as Tidy Tab Titles asks it: one fresh session, greedy, and the answer's first
/// emoji (`GroupEmoji.emoji(in:)`). Nothing leaves the Mac.
struct AppleIntelligenceGroupEmoji: GroupEmojiModel {
    func emoji(titles: [String]) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: GroupEmoji.instructions)
                let answer = try await session.respond(to: GroupEmoji.prompt(titles: titles), generating: GroupEmojiAnswer.self,
                    options: GenerationOptions(sampling: .greedy, maximumResponseTokens: GroupEmoji.responseTokenLimit))
                return GroupEmoji.emoji(in: answer.content.emoji)
            } catch {
                if !Task.isCancelled { CraLog.note("Group emoji: model generation failed") }
                return nil
            }
        }
        #endif
        return nil
    }
}

/// CRA_TIDY_FAKE_MODEL=1: the same emoji for every group, so a test copy gets one without Apple Intelligence.
struct FakeGroupEmoji: GroupEmojiModel {
    func emoji(titles: [String]) async -> String? { titles.isEmpty ? nil : "🧭" }
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
struct GroupEmojiAnswer {
    @Guide(description: "One emoji that fits the tab titles")
    var emoji: String
}
#endif
