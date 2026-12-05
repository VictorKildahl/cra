import CraCore
import Testing

/// How long Cra watches for an extension popup to frame it (1Password's popup after it unlocks, 5 Dec 2026).
struct ExtensionPopupPlacementTests {
    @Test func anActionWithoutAPopupPageStopsTheWatchSoon() {
        #expect(ExtensionPopupPlacement.keepsLooking(elapsed: 0, pageLoading: false))
        #expect(ExtensionPopupPlacement.keepsLooking(elapsed: 2.9, pageLoading: false))
        #expect(!ExtensionPopupPlacement.keepsLooking(elapsed: 3, pageLoading: false))
    }

    @Test func aPopupWhosePageStillLoadsIsWaitedFor() {
        // 1Password's popup, opened as its app unlocked, showed about 4 s later: unframed under the old 3 s.
        #expect(ExtensionPopupPlacement.keepsLooking(elapsed: 4, pageLoading: true))
        #expect(ExtensionPopupPlacement.keepsLooking(elapsed: 29, pageLoading: true))
        #expect(!ExtensionPopupPlacement.keepsLooking(elapsed: 30, pageLoading: true))
    }
}
