import CraCore
import Testing

/// ⌃J and ⌃K move the command bar's selection, as in Arc (#1102).
struct CommandBarSelectionKeysTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1102"))
    func controlJMovesDownAndControlKMovesUp() {
        #expect(CommandBarSelectionKeys.step(character: "j", controlOnly: true) == 1)
        #expect(CommandBarSelectionKeys.step(character: "k", controlOnly: true) == -1)
        #expect(CommandBarSelectionKeys.step(character: "J", controlOnly: true) == 1)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1102"))
    func otherKeysAndModifiersAreLeftToTheField() {
        // Without Control, or with ⌘, ⌥ or ⇧ as well, j and k are text (or another shortcut).
        #expect(CommandBarSelectionKeys.step(character: "j", controlOnly: false) == nil)
        #expect(CommandBarSelectionKeys.step(character: "k", controlOnly: false) == nil)
        // ⌃A, ⌃E and the rest keep their text-field meaning; ⌃N and ⌃P come as moveDown/moveUp already.
        #expect(CommandBarSelectionKeys.step(character: "a", controlOnly: true) == nil)
        #expect(CommandBarSelectionKeys.step(character: "n", controlOnly: true) == nil)
        #expect(CommandBarSelectionKeys.step(character: nil, controlOnly: true) == nil)
    }
}
