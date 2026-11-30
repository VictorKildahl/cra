import Foundation

/// Esc in a browser window with the Library open. Arc leaves the Library by Escape as by its back arrow, its
/// shortcut or a swipe (`LibraryCloseSource.escape`), on any of its pages. Cra's Library heard Esc only from
/// a view of its own that had the keys, so once the Spaces page had hidden the search field (AppKit then gives
/// the keys to the window) Esc did nothing there, nor on the pages picked after it.
///
/// Esc reaches the Library only once whatever holds the keys has left it alone: a text field being edited keeps
/// it (a rename ends; the Library's own search field leaves the Library), an Easel canvas drops its picks, a
/// menu, popover, sheet or dialog closes, and a page sees it first and hands back one it didn't use, as for a
/// Peek (#520). What is left leaves the Library: the Esc that reached the browser window, and the one the page
/// handed back.
public enum LibraryEscape {
    /// Whether a key press leaves the Library: Esc with none of ⇧⌃⌥⌘ (⇧⎋ can be Open Task Manager's, #855;
    /// ⌘. is Stop Loading's), not a held key's repeat (a rename that the press ended, or a page's own use of
    /// it, keeps the rest of the hold), while the Library is in or on its way in (`libraryShown`), and no text
    /// field is being edited (`editingText`: one with no use for Esc keeps it too, rather than lose the
    /// Library around the text being typed).
    public static func leaves(keyCode: UInt16, modifiers: UInt, isRepeat: Bool, libraryShown: Bool, editingText: Bool) -> Bool {
        libraryShown && !editingText && !isRepeat && PeekEscapePresses.isEscape(keyCode: keyCode, modifiers: modifiers)
    }
}
