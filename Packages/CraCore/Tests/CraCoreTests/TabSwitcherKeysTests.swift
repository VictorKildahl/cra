import CraCore
import Foundation
import Testing

/// What a key does while the tab switcher is open with ⌃ held (Arc's ModalItemSwitcher).
struct TabSwitcherKeysTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/696"))
    func graveGoesBackLikeTheAppSwitcher() {
        // ⌃` steps back, as ` does in macOS's ⌘Tab switcher and in Arc; ⌃⇧` forward again.
        // The key above Tab: kVK_ANSI_Grave (50), and 10 on an ISO keyboard (§, a Danish Mac's ½).
        #expect(TabSwitcherKeys.action(keyCode: 50, shift: false) == .move(-1))
        #expect(TabSwitcherKeys.action(keyCode: 10, shift: false) == .move(-1))
        #expect(TabSwitcherKeys.action(keyCode: 50, shift: true) == .move(1))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/696"))
    func theOtherKeysStayAsTheyWere() {
        #expect(TabSwitcherKeys.action(keyCode: 48, shift: false) == .move(1))   // Tab
        #expect(TabSwitcherKeys.action(keyCode: 48, shift: true) == .move(-1))   // ⇧Tab
        #expect(TabSwitcherKeys.action(keyCode: 124, shift: false) == .move(1))  // →
        #expect(TabSwitcherKeys.action(keyCode: 123, shift: false) == .move(-1)) // ←
        #expect(TabSwitcherKeys.action(keyCode: 53, shift: false) == .cancel)    // Esc
        #expect(TabSwitcherKeys.action(keyCode: 36, shift: false) == .commit)    // Return
        #expect(TabSwitcherKeys.action(keyCode: 76, shift: false) == .commit)    // Enter
        #expect(TabSwitcherKeys.action(keyCode: 0, shift: false) == nil)         // A
    }
}

struct TabSwitcherRingTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1526"))
    func onlyAPickFromAnotherSpaceIsRinged() {
        #expect(TabSwitcherRing.rings(changedSpace: true), "⌃⌥Tab into another space: Arc's ring on the tab it lands on")
        #expect(!TabSwitcherRing.rings(changedSpace: false), "⌃Tab within the space: the selection marks it")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1526"))
    func theRingCanBeHidden() {
        #expect(!TabSwitcherRing.rings(changedSpace: true, hidden: true))
        #expect(!TabSwitcherRing.rings(changedSpace: false, hidden: true))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1526"))
    func theSwitchIsOffByDefaultAndRemembered() throws {
        #expect(!AppSettings().hideTabSwitcherRing)
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!older.hideTabSwitcherRing)
        var settings = AppSettings()
        settings.hideTabSwitcherRing = true
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.hideTabSwitcherRing)
        #expect(UsageStats.reportedSettings.contains("hideTabSwitcherRing"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1526"))
    func theRingGoesWhenTheSelectionLeavesItsTab() {
        let ringed = UUID(), other = UUID()
        #expect(TabSwitcherRing.stays(on: ringed, isTab: true, selected: ringed), "still on the tab it landed on")
        #expect(!TabSwitcherRing.stays(on: ringed, isTab: true, selected: other), "⌃Tab or ⌘1 on: no ring left behind on the old tab")
        #expect(!TabSwitcherRing.stays(on: ringed, isTab: true, selected: nil), "no tab selected: nothing to ring")
        #expect(TabSwitcherRing.stays(on: ringed, isTab: false, selected: other), "a folder the command bar revealed keeps its ring")
    }
}
