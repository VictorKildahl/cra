import Foundation

/// Arc's "Exit" shortcut (GitHub #1512): View ▸ Exit, ⎋, identifier `exit`, in Arc 1.177's MainMenu.nib with the
/// command-bar triggers "Exit; Exit Modal; Exit Full Screen", and in Settings ▸ Shortcuts as "Exit the current context.
/// Such as closing a Peek window or exiting fullscreen." Its keys close a Peek (PeekEscapePresses) and leave the
/// window's full screen (WindowFullscreenEscape); the hint those keys show ("[⎋] again to exit fullscreen") carries
/// Arc's "Edit the shortcut" accessory, which opens Settings ▸ Shortcuts on this row.
///
/// Its keys are read by those places, never looked up as a command's: plain ⎋ belongs to the page first, then to
/// whatever is open (a rename, the Command Bar, Find, a dialog), and only then to these. Esc on a page's own element
/// full screen stays Chrome's.
public enum ExitShortcut {
    public static let id = "exit"
    public static let name = L10n.tr("Exit")
    public static let summary = L10n.tr("Exit the current context. Such as closing a Peek window or exiting fullscreen.")
    public static let triggers = ["exit", "exit modal", "exit full screen"]
    public static let defaultChord = KeyChord(key: KeyChord.escape, modifiers: 0)
    /// Arc's toast accessory: "Toast accessory indicating that the user can edit the shortcut consumed by the web content."
    public static let editTitle = L10n.tr("Edit the shortcut")

    /// Whether a lookup of commands by their keys considers `id`: every one but Exit.
    public static func isLookedUpByKey(_ id: String) -> Bool { id != Self.id }

    /// Whether `press` is one of Exit's `chords` (none: Exit has no keys, and nothing it did happens by key).
    public static func matches(_ press: KeyChord.Press, chords: [KeyChord], typable: (String) -> Bool) -> Bool {
        chords.contains { $0.match(press, typable: typable) != nil }
    }

    /// The keys the full-screen toasts show: the first of Exit's chords, "⎋" by default; nil when it has none.
    public static func keys(_ chords: [KeyChord]) -> String? { chords.first?.display }

    /// Arc's toast on the way into full screen, with Exit's keys ("To exit full screen, press ⎋.").
    public static func entryText(keys: String) -> String { L10n.tr("To exit full screen, press \(keys).") }
}
