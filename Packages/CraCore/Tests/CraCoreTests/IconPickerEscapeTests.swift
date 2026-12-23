import CraCore
import Testing

/// Esc closes an icon picker, as Arc's does, once nothing else has a use for the key.
struct IconPickerEscapeTests {
    private func outcome(keyCode: UInt16 = 53, modifiers: UInt = 0, isRepeat: Bool = false, searchText: String = "",
                         hasMarkedText: Bool = false) -> IconPickerEscape.Outcome? {
        IconPickerEscape.outcome(keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat, searchText: searchText,
                                 hasMarkedText: hasMarkedText)
    }

    @Test
    func aPlainEscClosesThePicker() {
        #expect(outcome() == .close)
        // Caps Lock (1 << 16) and fn (1 << 23) aren't held for a shortcut.
        #expect(outcome(modifiers: 1 << 16 | 1 << 23) == .close)
    }

    @Test
    func withTextTypedTheFirstEscEmptiesTheSearchAndTheNextEscCloses() {
        // Arc 1.176.0, by hand, 1 Dec 2026: the first Esc clears the text and the picker stays; the next Esc closes it.
        #expect(outcome(searchText: "cat") == .clearSearch)
        #expect(outcome(searchText: "") == .close)
    }

    @Test
    func anEscWithAModifierIsAnotherKey() {
        typealias M = KeyChord.Modifiers
        // ⇧⎋ can be Open Task Manager's (#855); ⌃⎋, ⌥⎋ and ⌘⎋ are other shortcuts'.
        for held in [M.shift, .control, .option, .command, [.command, .shift]] {
            #expect(outcome(modifiers: held.rawValue) == nil)
        }
        // ⌘. reaches AppKit as cancelOperation: too, but it is Stop Loading's key; a letter is the search field's.
        #expect(outcome(keyCode: 47, modifiers: M.command.rawValue) == nil)
        #expect(outcome(keyCode: 8) == nil)
    }

    @Test
    func anEscDuringAnInputMethodsTextIsTheInputMethods() {
        // Japanese typed as kana, not converted yet: Esc cancels that text, as in any text field, and the picker stays.
        #expect(outcome(searchText: "ねこ", hasMarkedText: true) == nil)
        // In a window under the picker too: what has the keys there is the input method's first.
        #expect(outcome(hasMarkedText: true) == nil)
    }

    @Test
    func aHeldEscActsOnlyOnItsPress() {
        #expect(outcome(isRepeat: true) == nil)
        #expect(outcome(isRepeat: true, searchText: "cat") == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2320"))
    func withSkinTonesOpenEscClosesOnlyThem() {
        func escape(_ search: String, isRepeat: Bool = false) -> IconPickerEscape.Outcome? {
            IconPickerEscape.outcome(keyCode: 53, modifiers: 0, isRepeat: isRepeat, searchText: search, hasMarkedText: false, showsTones: true)
        }
        #expect(escape("") == .closeTones)
        #expect(escape("thumbs") == .closeTones)
        #expect(escape("", isRepeat: true) == nil)
    }
}
