import Foundation

/// Esc while an icon picker is up: a space's (Change Space Icon…, the new space's "+", the New Space sheet), a split's,
/// a tab's or a favorite's, or a folder's Change Icon…. Arc's picker closes on Esc, the search field holding the keys
/// or not, except that Esc with text in the search field empties it first and the next Esc closes the picker (tried by
/// hand in Arc 1.176.0, 1 Dec 2026). Cra's didn't close at all: AppKit leaves the browser window key under a popover
/// that hangs from it, so the press was the browser window's, and nothing there knew the picker.
public enum IconPickerEscape {
    public enum Outcome: Equatable, Sendable {
        /// The picker closes, and nothing is picked.
        case close
        /// The search field empties, and the picker stays.
        case clearSearch
        /// The strip of skin tones closes, and the picker stays (#2320).
        case closeTones
    }

    /// What a key press does to the picker: Esc with none of ⇧⌃⌥⌘ (`PeekEscapePresses.isEscape`), on its press only
    /// (a held Esc's repeats go where they would without the picker). `searchText` is what the search field shows
    /// (none on the Icon tab or in a folder's picker); with text in it, Esc empties it and the picker stays.
    /// `hasMarkedText`: what has the keys holds an input method's unfinished text (a word in kana before it is
    /// converted), and Esc cancels that, as in any text field. `showsTones`: an emoji's skin tones are open over the
    /// picker, and Esc goes to what opened last. nil: the key isn't the picker's.
    public static func outcome(keyCode: UInt16, modifiers: UInt, isRepeat: Bool, searchText: String,
                               hasMarkedText: Bool, showsTones: Bool = false) -> Outcome? {
        guard !isRepeat, !hasMarkedText, PeekEscapePresses.isEscape(keyCode: keyCode, modifiers: modifiers) else { return nil }
        if showsTones { return .closeTones }
        return searchText.isEmpty ? .close : .clearSearch
    }
}
