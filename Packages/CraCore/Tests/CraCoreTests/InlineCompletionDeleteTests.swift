import Testing
@testable import CraCore

struct InlineCompletionDeleteTests {
    // "twitch" typed, completed to "twitch.tv" with ".tv" selected.
    let typed = 6, field = 9

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1846"))
    func deleteOnTheCompletionRemovesOnlyIt() {
        #expect(InlineCompletionDelete.removesOnlyTheSuggestion(selectionStart: 6, selectionLength: 3, typedLength: typed, fieldLength: field))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1846"))
    func selectAllOrToTheStartDeletesEverythingSelected() {
        // ⌘A
        #expect(!InlineCompletionDelete.removesOnlyTheSuggestion(selectionStart: 0, selectionLength: 9, typedLength: typed, fieldLength: field))
        // ⇧⌘← from the end of what was typed
        #expect(!InlineCompletionDelete.removesOnlyTheSuggestion(selectionStart: 0, selectionLength: 6, typedLength: typed, fieldLength: field))
        // Part of the completion only, or part of what was typed with it
        #expect(!InlineCompletionDelete.removesOnlyTheSuggestion(selectionStart: 7, selectionLength: 2, typedLength: typed, fieldLength: field))
        #expect(!InlineCompletionDelete.removesOnlyTheSuggestion(selectionStart: 3, selectionLength: 6, typedLength: typed, fieldLength: field))
        // Nothing selected, or nothing completed
        #expect(!InlineCompletionDelete.removesOnlyTheSuggestion(selectionStart: 9, selectionLength: 0, typedLength: typed, fieldLength: field))
        #expect(!InlineCompletionDelete.removesOnlyTheSuggestion(selectionStart: 0, selectionLength: 6, typedLength: 6, fieldLength: 6))
    }
}
