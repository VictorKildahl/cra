import CraCore
import Testing

/// A click on a Library ▸ Spaces card's brush while its theme editor is open closes the editor, as in Arc; the
/// editor closed on the mouse-down and the brush opened it again on the mouse-up.
struct ThemeEditorClickTests {
    /// The brush that opened the editor: it closes, and neither half of the click reaches the brush.
    @Test func aClickOnTheBrushThatOpenedItOnlyCloses() {
        #expect(ThemeEditorClick.outcome(inEditor: false, onOpener: true, leftButton: true) == .closeOnly)
    }

    /// Anywhere else, another card's brush included, it closes and the click goes on, as before: that brush
    /// opens its own space's editor.
    @Test func aClickElsewhereClosesAndGoesOn() {
        #expect(ThemeEditorClick.outcome(inEditor: false, onOpener: false, leftButton: true) == .close)
        // A right click on the brush closes it and opens the card's menu, as before.
        #expect(ThemeEditorClick.outcome(inEditor: false, onOpener: true, leftButton: false) == .close)
        #expect(ThemeEditorClick.outcome(inEditor: false, onOpener: false, leftButton: false) == .close)
    }

    /// In the editor the click is the editor's.
    @Test func aClickInTheEditorKeepsIt() {
        #expect(ThemeEditorClick.outcome(inEditor: true, onOpener: false, leftButton: true) == .keep)
        #expect(ThemeEditorClick.outcome(inEditor: true, onOpener: false, leftButton: false) == .keep)
    }
}
