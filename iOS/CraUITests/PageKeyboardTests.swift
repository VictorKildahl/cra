import XCTest

/// A page's own text field and the keyboard: what the person types stays on screen.
final class PageKeyboardTests: BrowserTestCase {
    /// A composer fixed to the bottom of the screen rides above the keyboard while typed into.
    func testAFixedComposerStaysAboveTheKeyboard() {
        composerStaysAboveTheKeyboard(path: "/composer", title: "Composer")
    }

    // promise: #949
    /// Gemini and Google AI Mode are app shells: the document doesn't scroll, the chat scrolls inside, and the
    /// composer ends the column. Typed into, it comes up above the keyboard, as in Safari; in Cra 0.1.3 it stayed
    /// behind it, so nobody could see what they typed (GitHub #949). Put away, it goes back onto the bar's top.
    func testAnAppShellsComposerStaysAboveTheKeyboard() {
        composerStaysAboveTheKeyboard(path: "/composer-shell", title: "Shell")
    }

    func testAComposerFittedToTheVisualViewportStaysAboveTheKeyboard() {
        composerStaysAboveTheKeyboard(path: "/composer-vv", title: "Shell VV")
    }

    private func composerStaysAboveTheKeyboard(path: String, title: String) {
        launch(["-CraOpenURL", fixtureBase + path, "-CraSearch", "NO", "-CraAppearance", "light"])
        waitForPage(title)
        let prompt = app.webViews.textViews.firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        prompt.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        sleep(1)
        prompt.typeText("Can you see me")
        sleep(1)
        keep("typing into \(title)")
        XCTAssertLessThanOrEqual(prompt.frame.maxY, keyboard.frame.minY + 1,
                                 "the composer \(prompt.frame) is above the keyboard \(keyboard.frame)")
        let send = app.webViews.buttons["Send"]
        XCTAssertTrue(send.exists)
        XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY + 1,
                                 "the send button \(send.frame) is above the keyboard \(keyboard.frame)")

        // Put away with ✓, the composer goes back to the bottom, on the bar's top, not under it.
        let keyboardTop = keyboard.frame.minY
        let done = app.toolbars.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        let bar = app.buttons["bar-search"]
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        sleep(1)
        keep("\(title) after the keyboard")
        XCTAssertGreaterThan(prompt.frame.minY, keyboardTop, "the composer \(prompt.frame) went back down")
        XCTAssertLessThanOrEqual(send.frame.maxY, bar.frame.minY,
                                 "the send button \(send.frame) is above the bar's button \(bar.frame)")
    }
}
