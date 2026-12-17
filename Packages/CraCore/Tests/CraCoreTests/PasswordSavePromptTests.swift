import CraCore
import Foundation
import Testing

struct PasswordSavePromptTests {
    /// Chromium's save prompt as the engine sends it reads as Arc 1.178's sheet: "Save password for <host>?", Arc's line under
    /// it, and its three buttons, word for word from Arc's own strings (Arc 1.178.1, 17 Dec 2026).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1513"))
    func theEnginesPromptReadsAsArcs() throws {
        let prompt = try #require(PasswordSavePrompt(bridge: ["host": "the-internet.herokuapp.com", "username": "tomsmith"]))
        #expect(prompt.host == "the-internet.herokuapp.com")
        #expect(prompt.username == "tomsmith")
        #expect(prompt.title == "Save password for the-internet.herokuapp.com?")
        #expect(PasswordSavePrompt.message == "That way, it\u{2019}ll be auto-filled next time")
        #expect(PasswordSavePrompt.buttons == ["Save", "No", "Never on this site"])
    }

    /// Without a host (a page of the browser's own, a file) Arc asks "Save this password?".
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1513"))
    func withoutAHostArcAsksPlainly() throws {
        #expect(try #require(PasswordSavePrompt(bridge: ["host": ""])).title == "Save this password?")
        #expect(try #require(PasswordSavePrompt(bridge: [:])).title == "Save this password?")
    }

    /// Whatever the engine sends that isn't text is left out rather than read as text.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1513"))
    func aDictionaryOfTheWrongTypesReadsAsNothing() {
        #expect(PasswordSavePrompt(bridge: ["host": 7]) == nil)
        #expect(PasswordSavePrompt(bridge: ["host": "a.test", "username": 7])?.username == "")
    }

    /// The sheet's buttons in the order PasswordSavePrompt.buttons lists them answer as Chromium's bubble does: Save saves,
    /// No is Chromium's Not now, Never on this site blocks the site; closed without a choice (its window went, or Chromium
    /// took it back) is no answer at all, which Chromium counts as the bubble's ✕.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1513"))
    func eachButtonAnswersAsChromiumsBubble() {
        #expect(PasswordSavePrompt.answer(button: 0) == .save)
        #expect(PasswordSavePrompt.answer(button: 1) == .notNow)
        #expect(PasswordSavePrompt.answer(button: 2) == .never)
        #expect(PasswordSavePrompt.answer(button: nil) == .dismissed)
        #expect(PasswordSavePrompt.answer(button: 3) == .dismissed)
        // The raw values the engine's hook reads (engine/chromium/cra/password_prompt.mm).
        #expect([PasswordSavePrompt.Answer.save, .notNow, .never, .dismissed].map(\.rawValue) == [0, 1, 2, 3])
    }

    /// The sheet's buttons as Arc lays them out: Save the default (Return), No the cancel (Esc), Never on this site at the
    /// card's left edge.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1513"))
    func theButtonsSitAsArcs() {
        let actions = DialogActions(PasswordSavePrompt.actions)
        #expect(actions.buttons.map(\.title) == PasswordSavePrompt.buttons)
        #expect(actions.key(at: 0) == "↩")
        #expect(actions.key(at: 1) == "ESC")
        #expect(actions.leadingOrder == [2])
        #expect(actions.trailingOrder == [1, 0])
    }
}
