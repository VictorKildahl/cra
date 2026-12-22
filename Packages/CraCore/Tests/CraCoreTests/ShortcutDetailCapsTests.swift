import CraCore
import Testing

/// Settings ▸ Shortcuts' detail column shows every key of a shortcut, including all five of a hyper-key chord (#2348).
struct ShortcutDetailCapsTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2348"))
    func hyperKeyShowsAllFiveKeys() {
        let ctrl = KeyChord.Modifiers.control.rawValue
        let opt = KeyChord.Modifiers.option.rawValue
        let shift = KeyChord.Modifiers.shift.rawValue
        let cmd = KeyChord.Modifiers.command.rawValue
        let hyper = ctrl | opt | shift | cmd

        let cases: [(KeyChord, [String])] = [
            (KeyChord(key: KeyChord.f12, modifiers: 0), ["F12"]),
            (KeyChord(key: "t", modifiers: cmd), ["⌘", "T"]),
            (KeyChord(key: "c", modifiers: shift | cmd), ["⇧", "⌘", "C"]),
            (KeyChord(key: "i", modifiers: opt | shift | cmd), ["⌥", "⇧", "⌘", "I"]),
            (KeyChord(key: "c", modifiers: hyper), ["⌃", "⌥", "⇧", "⌘", "C"]),
            (KeyChord(key: KeyChord.f12, modifiers: hyper), ["⌃", "⌥", "⇧", "⌘", "F12"]),
        ]
        for (chord, expected) in cases {
            let caps = ShortcutDetailCaps(selected: true, chord: chord)
            #expect(caps.glyphs == expected)
            #expect(!caps.dimmed)
        }
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2348"))
    func emptyAndUnselectedStatesKeepTwoCaps() {
        let noneSelected = ShortcutDetailCaps(selected: false, chord: nil)
        #expect(noneSelected.glyphs == ["⌘", "☺"] && !noneSelected.dimmed)

        let cleared = ShortcutDetailCaps(selected: true, chord: nil)
        #expect(cleared.glyphs == ["", ""] && cleared.dimmed)
    }
}
