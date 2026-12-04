import CraCore
import Testing

/// ⌘-click on Reload duplicates the tab (#1149), as in Arc, Safari and Chrome.
struct ReloadClickTests {
    /// A ⌘-click on ↻ opens a copy of the tab right after it and leaves it in the background, as Chrome's does; with ⇧
    /// too the copy comes to the front. ⌘R, a plain click and ⇧ alone reload, as before.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1149"))
    func commandClickDuplicates() {
        #expect(ReloadClick.action(commandHeld: true, shiftHeld: false, byMouse: true) == .duplicate(select: false))
        #expect(ReloadClick.action(commandHeld: true, shiftHeld: true, byMouse: true) == .duplicate(select: true))
        #expect(ReloadClick.action(commandHeld: false, shiftHeld: false, byMouse: true) == .reload)
        #expect(ReloadClick.action(commandHeld: false, shiftHeld: true, byMouse: true) == .reload)
        #expect(ReloadClick.action(commandHeld: true, shiftHeld: false, byMouse: false) == .reload, "⌘R reloads")
    }
}
