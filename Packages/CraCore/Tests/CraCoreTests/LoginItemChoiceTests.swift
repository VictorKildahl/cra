import Testing
@testable import CraCore

struct LoginItemChoiceTests {
    /// Onboarding opens before macOS has said whether Cra opens at login. Continue without a pick changes nothing,
    /// whichever way the answer turns out.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1677")) func anAnswerThatComesLateIsNeverUndone() {
        let choice = LoginItemChoice()
        #expect(!choice.isOn(current: false), "macOS hasn't answered yet")
        #expect(choice.isOn(current: true), "the tick follows the answer")
        #expect(choice.change(current: true) == nil, "a login item the user had stays on")
        #expect(choice.change(current: false) == nil)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1677")) func aPickIsKeptAndSet() {
        var choice = LoginItemChoice()
        choice.toggle(current: false)
        #expect(choice.isOn(current: false) && choice.change(current: false) == true)
        #expect(choice.change(current: true) == nil, "already on: nothing to ask macOS")
        choice.toggle(current: false)
        #expect(!choice.isOn(current: true) && choice.change(current: true) == false, "unticked again: off")
    }
}
