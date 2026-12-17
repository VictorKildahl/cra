import Foundation

/// Delete with an inline completion up in the command bar (GitHub #1846). The completion is the rest of an address
/// written after what was typed and selected ("twitch" + ".tv"): Delete on it takes the suggestion away and keeps what
/// was typed, as in Arc. Any other selection is deleted as it is: ⌘A or ⇧⌘← select what was typed as well, and Arc
/// empties the bar for them in one press, where Cra put the typed text back and took a second Delete.
public enum InlineCompletionDelete {
    /// Whether Delete removes only the completion: the selection is exactly the completed part, from the end of what
    /// was typed to the end of the field. Lengths and places are in UTF-16 units, as the field editor counts them.
    public static func removesOnlyTheSuggestion(selectionStart: Int, selectionLength: Int, typedLength: Int, fieldLength: Int) -> Bool {
        selectionLength > 0 && typedLength < fieldLength && selectionStart == typedLength && selectionStart + selectionLength == fieldLength
    }
}
