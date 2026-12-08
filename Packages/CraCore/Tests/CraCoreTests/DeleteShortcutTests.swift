import Testing
@testable import CraCore

@Suite struct DeleteShortcutTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1360"))
    func modifiedDeleteKeysCanBeShortcuts() {
        let shifted = KeyChord.Modifiers([.command, .shift]).rawValue
        #expect(KeyChord.recordingStep(keyCode: 51, modifiers: shifted) == .record)
        #expect(KeyChord.recordingStep(keyCode: 117, modifiers: shifted) == .record)
        #expect(KeyChord.recordingStep(keyCode: 51, modifiers: KeyChord.Modifiers.option.rawValue) == .record)
        #expect(KeyChord.recordingStep(keyCode: 117, modifiers: KeyChord.Modifiers.control.rawValue) == .record)
        #expect(KeyChord.recordingStep(keyCode: 51, modifiers: 0) == .clear)
        #expect(KeyChord.recordingStep(keyCode: 117, modifiers: 0) == .clear)
        #expect(KeyChord.recordingStep(keyCode: 51, modifiers: KeyChord.Modifiers.shift.rawValue) == .clear)

        let backspace = KeyChord.Press(characters: "\u{7F}", keyCode: 51, modifiers: shifted)
        #expect(backspace.recordedKey == KeyChord.delete)
        #expect(KeyChord(key: KeyChord.delete, modifiers: shifted).match(backspace, typable: { _ in true }) == .character)
        let forward = KeyChord.Press(characters: "\u{F728}", keyCode: 117, modifiers: shifted)
        let chord = KeyChord(key: KeyChord.forwardDelete, modifiers: shifted)
        #expect(chord.display == "⇧⌘⌦")
        #expect(forward.recordedKey == KeyChord.forwardDelete)
        #expect(chord.match(forward, typable: { _ in true }) == .character)
    }
}
