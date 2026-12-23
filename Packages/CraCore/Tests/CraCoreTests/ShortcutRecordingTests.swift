import CraCore
import Foundation
import Testing

/// Arc's way of recording a shortcut in Settings ▸ Shortcuts (giladgd's recording, #2156).
struct ShortcutRecordingTests {
    private let control = KeyChord.Modifiers.control.rawValue
    private let command = KeyChord.Modifiers.command.rawValue
    private func chord(_ key: String, _ modifiers: UInt) -> KeyChord { KeyChord(key: key, modifiers: modifiers) }

    /// The big keys: the shortcut as it is, then the modifiers held, then none once they're let go.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2156"))
    func theBigKeysFollowTheKeysHeld() {
        var r = ShortcutRecording(action: "copyURL")
        func shown() -> [String] { ShortcutDetailCaps(selected: true, chord: chord("2", control), held: r.held).glyphs }
        #expect(shown() == ["⌃", "2"])
        r.hold(0x10000)   // Caps Lock is no part of a shortcut
        #expect(shown() == ["⌃", "2"])
        r.hold(command)
        #expect(shown() == ["⌘"])
        r.hold(command | control)
        #expect(shown() == ["⌃", "⌘"])
        r.hold(0)
        #expect(shown().isEmpty)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2156"))
    func bothActionsWithTheSameKeysAreMarked() {
        let two = chord("2", control), three = chord("3", control)
        let c = ShortcutConflicts([("space2", "Bookmarks", [two]), ("split", "Add Split View", [two]), ("full", "Capture Full Page", [three, two]), ("none", "Cast", [])])
        #expect(c.conflict(of: "space2", shortcuts: [two]).map { "\($0.shortcut.display) \($0.name)" } == "⌃2 Add Split View")
        #expect(c.conflict(of: "split", shortcuts: [two])?.name == "Bookmarks")
        // Its second shortcut is taken, not its first.
        #expect(c.conflict(of: "full", shortcuts: [three, two])?.shortcut == two)
        #expect(c.conflict(of: "none", shortcuts: []) == nil)
        #expect(ShortcutConflicts([("a", "A", [two, two])]).conflict(of: "a", shortcuts: [two, two]) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2156"))
    func theChipAndRowTakeTheAccentAsArcsDo() {
        #expect(ShortcutChipStyle.accentEdge(hovering: false, recording: false) == 0)
        #expect(ShortcutChipStyle.accentEdge(hovering: true, recording: true) == 1)
        // #D2 on Arc's #1B list.
        #expect(abs(ShortcutChipStyle.recordingFill.over(27.0 / 255) * 255 - 210) < 2)
        // Its chosen row under a red accent (255, 70, 73): 47 red, 67 with a conflict.
        for (conflict, red) in [(false, 47.0), (true, 67.0)] {
            let a = ShortcutChipStyle.rowTint(conflict: conflict)
            #expect(abs(27 * (1 - a) + 255 * a - red) < 1.5)
        }
    }
}
