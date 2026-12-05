import Foundation
import Testing
@testable import CraCore

/// A tab's "Unload Tab" (Cra's own, not in Arc: Zen's Unload Tab, asked on X by @NandiyaLive, Victor 5 Dec 2026).
struct TabUnloadTests {
    /// The row is there on every tab, dimmed while the tab has no live page to close.
    @Test func unloadTabIsOnlyEnabledWithALivePage() {
        #expect(TabUnload.isEnabled(awake: true))
        #expect(!TabUnload.isEnabled(awake: false), "a tab never loaded, or already put to sleep, has nothing to unload")
    }

    /// The open tab unloading hands over to the newest tab shown before it that still has a page, never to one of its own
    /// panes, and to nothing when no such tab is left.
    @Test func theOpenTabHandsOverToTheLastTabShownThatIsStillLoaded() {
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let loaded: Set<UUID> = [b, c, d]
        #expect(TabUnload.successor(unloading: [d], shownBefore: [a, b, c], counts: loaded.contains) == b,
                "a was shown last but has no page; b is the newest that does")
        #expect(TabUnload.successor(unloading: [c, d], shownBefore: [d, c, b], counts: loaded.contains) == b,
                "a split's own panes don't count")
        #expect(TabUnload.successor(unloading: [d], shownBefore: [a], counts: loaded.contains) == nil, "nothing loaded: no tab")
        #expect(TabUnload.successor(unloading: [d], shownBefore: [], counts: loaded.contains) == nil)
    }
}
