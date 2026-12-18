import CraCore
import Testing

/// Chrome hands a page's ⌘. back to Cra as a plain Esc (GitHub #1955): the window's full screen took it for Exit and
/// showed "⎋ again to exit fullscreen", and a shortcut the user put on ⌘. never ran over a page.
struct CommandPeriodKeyTests {
    let command = KeyChord.Modifiers.command.rawValue
    func esc(_ modifiers: UInt = 0) -> KeyChord.Press { KeyChord.Press(characters: KeyChord.escape, keyCode: 53, modifiers: modifiers) }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1955"))
    func aPlainEscForCommandPeriodIsCommandPeriod() {
        let pressed = KeyChord.Press(characters: ".", keyCode: 47, modifiers: command)
        #expect(CommandPeriodKey.isItsEscape(fromPage: esc(), pressed: pressed, pressedAgo: 0.05))
        // A layout that types "." elsewhere: the character decides.
        #expect(CommandPeriodKey.isItsEscape(fromPage: esc(), pressed: KeyChord.Press(characters: ".", keyCode: 41, modifiers: command), pressedAgo: 0.05))
    }

    /// A real Esc, or an Esc with nothing pressed behind it, stays Esc.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1955"))
    func aRealEscStaysEsc() {
        #expect(!CommandPeriodKey.isItsEscape(fromPage: esc(), pressed: esc(), pressedAgo: 0.05))
        #expect(!CommandPeriodKey.isItsEscape(fromPage: esc(), pressed: nil, pressedAgo: 0))
        #expect(!CommandPeriodKey.isItsEscape(fromPage: esc(), pressed: KeyChord.Press(characters: ".", keyCode: 47, modifiers: 0), pressedAgo: 0.05),
                "a bare . types a full stop, it is no Cancel")
        #expect(!CommandPeriodKey.isItsEscape(fromPage: KeyChord.Press(characters: "a", keyCode: 0, modifiers: 0),
                                             pressed: KeyChord.Press(characters: ".", keyCode: 47, modifiers: command), pressedAgo: 0.05))
        // ⌘. long ago, the Esc now is a real one the window didn't see go down.
        #expect(!CommandPeriodKey.isItsEscape(fromPage: esc(), pressed: KeyChord.Press(characters: ".", keyCode: 47, modifiers: command),
                                             pressedAgo: 30))
    }
}
