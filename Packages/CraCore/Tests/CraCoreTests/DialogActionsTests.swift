import CraCore
import Testing

struct DialogActionsTests {
    @Test func destructiveConfirmationKeepsResponseOrderButPutsCancelOnTheLeft() {
        let actions = DialogActions([DialogAction("Delete Folder", role: .destructive), .cancel])
        #expect(actions.buttons[0].title == "Delete Folder")
        #expect(actions.buttons[0].role == .destructive)
        #expect(actions.displayOrder == [1, 0])
        #expect(actions.defaultIndex == 0)
        #expect(actions.cancelIndex == 1)
        #expect(actions.key(at: 0) == "↩")
        #expect(actions.key(at: 1) == "ESC")
    }

    @Test func threeButtonsKeepForceQuitSeparateFromTheDefaultAction() {
        let actions = DialogActions([DialogAction("Try Again"), DialogAction("Force Quit", role: .destructive), .cancel])
        #expect(actions.displayOrder == [2, 1, 0])
        #expect(actions.defaultIndex == 0)
        #expect(actions.cancelIndex == 2)
        #expect(actions.key(at: 1).isEmpty)
    }

    /// Arc 1.172.1's Quit sheet: "Quit, and don’t ask again" at the card's left edge, Cancel and Quit at its right.
    @Test func quitPutsTheSecondaryChoiceAtTheLeftEdge() {
        let actions = DialogActions([DialogAction("Quit"), .cancel, DialogAction("Quit, and don’t ask again", role: .secondary)])
        #expect(actions.leadingOrder == [2])
        #expect(actions.trailingOrder == [1, 0])
        #expect(actions.key(at: 2).isEmpty)
    }

    @Test func singleAcknowledgementAcceptsReturnAndEscape() {
        let actions = DialogActions([DialogAction("OK")])
        #expect(actions.defaultIndex == 0)
        #expect(actions.cancelIndex == 0)
        #expect(actions.displayOrder == [0])
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2427")) func aQuestionThatNeedsAClickIgnoresReturnAndStillTakesEscape() {
        let actions = DialogActions([DialogAction("Allow"), DialogAction("Don\u{2019}t Allow", role: .cancel)], needsClick: true)
        #expect(actions.keyOutcome(keyCode: 36, modifiers: 0, hasMarkedText: false) == .swallow)
        #expect(actions.keyOutcome(keyCode: 76, modifiers: 0, hasMarkedText: false) == .swallow)
        #expect(actions.keyOutcome(keyCode: 53, modifiers: 0, hasMarkedText: false) == .press(1))
        #expect(actions.key(at: 0).isEmpty)
        #expect(actions.isEnabled(at: 0, input: nil, requiresInput: false))
        #expect(actions.trailingOrder == [1, 0])
    }

    @Test func cancellationIsExplicitRatherThanGuessedFromTheTitle() {
        let actions = DialogActions([DialogAction("Allow"), DialogAction("Block", role: .cancel)])
        #expect(actions.cancelIndex == 1)
        #expect(actions.buttons[1].title == "Block")
        let secondary = DialogActions([DialogAction("Other", role: .secondary), DialogAction("Close", role: .cancel)])
        #expect(secondary.defaultIndex == nil)
        #expect(secondary.displayOrder == [1, 0])
        #expect(secondary.key(at: 0).isEmpty)
        #expect(DialogActions([DialogAction("Yes"), DialogAction("No", role: .secondary)]).cancelIndex == nil)
    }

    @Test(arguments: [nil, "", "   ", "\n\t"] as [String?])
    func emptyInputDisablesOnlyTheDefaultAction(_ input: String?) {
        let actions = DialogActions([DialogAction("Rename"), .cancel])
        #expect(!actions.isEnabled(at: 0, input: input, requiresInput: true))
        #expect(actions.isEnabled(at: 1, input: input, requiresInput: true))
        #expect(actions.isEnabled(at: 0, input: input, requiresInput: false))
    }

    @Test func nonemptyInputEnablesSubmission() {
        let actions = DialogActions([DialogAction("Rename"), .cancel])
        #expect(actions.isEnabled(at: 0, input: " Work ", requiresInput: true))
    }

    /// The install sheet's Add Extension is off for its first half second (#998); Cancel never is, and a name typed
    /// doesn't turn a held default back on.
    @Test(.bug("https://github.com/crabrowser/cra/issues/998"))
    func aHeldDefaultIsOffAndNothingElseIs() {
        let install = DialogActions([DialogAction("Add Extension"), .cancel])
        #expect(!install.isEnabled(at: 0, input: nil, requiresInput: false, held: true))
        #expect(install.isEnabled(at: 1, input: nil, requiresInput: false, held: true))
        #expect(install.isEnabled(at: 0, input: nil, requiresInput: false, held: false))
        let rename = DialogActions([DialogAction("Rename"), .cancel])
        #expect(!rename.isEnabled(at: 0, input: "Work", requiresInput: true, held: true))
    }

    @Test func returnAndEnterPressTheDefaultAndEscTheCancel() {
        let actions = DialogActions([DialogAction("Rename"), .cancel])
        #expect(actions.keyOutcome(keyCode: 36, modifiers: 0, hasMarkedText: false) == .press(0))
        #expect(actions.keyOutcome(keyCode: 76, modifiers: 0, hasMarkedText: false) == .press(0))
        #expect(actions.keyOutcome(keyCode: 53, modifiers: 0, hasMarkedText: false) == .press(1))
        // Caps Lock (1 << 16) and fn (1 << 23) aren't held for a shortcut.
        #expect(actions.keyOutcome(keyCode: 36, modifiers: 1 << 16 | 1 << 23, hasMarkedText: false) == .press(0))
        // A dialog without such a button still keeps the key from the field.
        let noDefault = DialogActions([DialogAction("Other", role: .secondary), DialogAction("Close", role: .cancel)])
        #expect(noDefault.keyOutcome(keyCode: 36, modifiers: 0, hasMarkedText: false) == .swallow)
        let noCancel = DialogActions([DialogAction("Yes"), DialogAction("No", role: .secondary)])
        #expect(noCancel.keyOutcome(keyCode: 53, modifiers: 0, hasMarkedText: false) == .swallow)
    }

    @Test func otherKeysAndChordsGoToTheField() {
        typealias M = KeyChord.Modifiers
        let actions = DialogActions([DialogAction("Rename"), .cancel])
        for held in [M.shift, .control, .option, .command] {
            #expect(actions.keyOutcome(keyCode: 36, modifiers: held.rawValue, hasMarkedText: false) == nil)
            #expect(actions.keyOutcome(keyCode: 53, modifiers: held.rawValue, hasMarkedText: false) == nil)
        }
        #expect(actions.keyOutcome(keyCode: 8, modifiers: 0, hasMarkedText: false) == nil)
    }

    /// Japanese typed as kana in Rename Space…: the Return that picks the conversion commits the word and the dialog
    /// stays, and Esc cancels the conversion, as in any text field. The next Return renames, the next Esc cancels.
    @Test func returnAndEscDuringAnInputMethodsTextAreTheInputMethods() {
        let actions = DialogActions([DialogAction("Rename"), .cancel])
        for keyCode: UInt16 in [36, 76, 53] {
            #expect(actions.keyOutcome(keyCode: keyCode, modifiers: 0, hasMarkedText: true) == nil)
        }
    }

    @Test func quitWithoutAskingAgainIsNotTheReturnOrEscapeAction() {
        let actions = DialogActions([DialogAction("Quit"), .cancel, DialogAction("Quit, and don’t ask again", role: .secondary)])
        #expect(actions.displayOrder == [2, 1, 0])
        #expect(actions.defaultIndex == 0)
        #expect(actions.cancelIndex == 1)
        #expect(actions.key(at: 2).isEmpty)
    }
}
