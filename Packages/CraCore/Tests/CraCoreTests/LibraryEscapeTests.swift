import CraCore
import Testing

/// Esc leaves the Library on every page, as Arc's does (LibraryCloseSource.escape), once nothing that holds
/// the keys has used it.
struct LibraryEscapeTests {
    private func leaves(keyCode: UInt16 = 53, modifiers: UInt = 0, isRepeat: Bool = false, libraryShown: Bool = true,
                        editingText: Bool = false) -> Bool {
        LibraryEscape.leaves(keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat, libraryShown: libraryShown,
                             editingText: editingText)
    }

    @Test
    func aPlainEscLeavesTheLibrary() {
        #expect(leaves())
        // Caps Lock (1 << 16) and fn (1 << 23) aren't held for a shortcut.
        #expect(leaves(modifiers: 1 << 16 | 1 << 23))
    }

    @Test
    func withTheLibraryClosedEscIsLeftAlone() {
        #expect(!leaves(libraryShown: false))
    }

    @Test
    func anEscWithAModifierIsAnotherKey() {
        typealias M = KeyChord.Modifiers
        // ⇧⎋ can be Open Task Manager's (#855); ⌃⎋, ⌥⎋ and ⌘⎋ are the page's or another shortcut's.
        for held in [M.shift, .control, .option, .command, [.command, .shift]] {
            #expect(!leaves(modifiers: held.rawValue))
        }
        // ⌘. reaches AppKit as cancelOperation: too, but it is Stop Loading's key.
        #expect(!leaves(keyCode: 47, modifiers: M.command.rawValue))
    }

    @Test
    func aHeldEscLeavesOnlyOnItsPress() {
        // Its first press ended a rename, or the page used it: the repeats that reach the window don't leave.
        #expect(!leaves(isRepeat: true))
    }

    @Test
    func aFieldBeingEditedKeepsEsc() {
        // A field with no use for Esc passes it up to the window; the Library stays around the text.
        #expect(!leaves(editingText: true))
    }
}
