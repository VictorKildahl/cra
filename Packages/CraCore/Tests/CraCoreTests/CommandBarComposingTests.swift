import Testing
import CraCore

struct CommandBarComposingTests {
    /// Text an input method still composes lists at once, never completes inline, and leaves ⌘Z and what counts as
    /// typed to the confirmed text; a confirmed change does all of it, completing unless it deleted.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1803"))
    func composingTextListsWithoutCompletingOrSettling() {
        let composing = CommandBarComposing.change(composing: true, deleting: false)
        #expect(composing.lists && !composing.completes && !composing.settles)
        #expect(CommandBarComposing.change(composing: true, deleting: true) == composing)
        let typed = CommandBarComposing.change(composing: false, deleting: false)
        #expect(typed.lists && typed.completes && typed.settles)
        let deleted = CommandBarComposing.change(composing: false, deleting: true)
        #expect(deleted.lists && !deleted.completes && deleted.settles)
    }
}
