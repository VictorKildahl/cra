import CraCore
import Testing

/// GitHub #1512: Arc's Exit, ⎋ by default, a shortcut of its own that full screen and Peek follow.
struct ExitShortcutTests {
    static let esc = KeyChord.Press(characters: "\u{1B}", keyCode: 53, modifiers: 0)

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1512"))
    func escapeByDefault() {
        let chords = [ExitShortcut.defaultChord]
        #expect(ExitShortcut.matches(Self.esc, chords: chords, typable: { _ in true }))
        // Caps Lock doesn't count; ⇧⎋ is another key (Task Manager, #855).
        #expect(ExitShortcut.matches(.init(characters: "\u{1B}", keyCode: 53, modifiers: 1 << 16), chords: chords, typable: { _ in true }))
        #expect(!ExitShortcut.matches(.init(characters: "\u{1B}", keyCode: 53, modifiers: KeyChord.Modifiers.shift.rawValue), chords: chords, typable: { _ in true }))
        #expect(ExitShortcut.keys(chords) == "⎋")
        #expect(ExitShortcut.entryText(keys: "⎋") == "To exit full screen, press ⎋.", "Arc's words, as before #1512")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1512"))
    func anotherKeyTakesItsPlace() {
        let chords = [KeyChord(key: "e", modifiers: KeyChord.Modifiers.control.rawValue)]
        #expect(ExitShortcut.matches(.init(characters: "e", keyCode: 14, modifiers: KeyChord.Modifiers.control.rawValue), chords: chords, typable: { _ in true }))
        #expect(!ExitShortcut.matches(Self.esc, chords: chords, typable: { _ in true }), "⎋ no longer exits")
        #expect(ExitShortcut.keys(chords) == "⌃E")
        #expect(ExitShortcut.entryText(keys: "⌃E") == "To exit full screen, press ⌃E.")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1512"))
    func noKeysNothingExitsByKey() {
        #expect(!ExitShortcut.matches(Self.esc, chords: [], typable: { _ in true }))
        #expect(ExitShortcut.keys([]) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1512"))
    func neverLookedUpAsACommand() {
        // Plain ⎋ is the page's and then whatever is open: a key lookup that found Exit would take every Esc.
        #expect(!ExitShortcut.isLookedUpByKey("exit"))
        #expect(ExitShortcut.isLookedUpByKey("closeTab"))
    }
}
