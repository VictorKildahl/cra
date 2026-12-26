import Foundation
import Observation
import Testing
import CraCore

@Suite struct SidebarPlayerCardsTests {
    @MainActor @Test func compactReadsFollowVisibilityAndIgnoreUnchangedOrLateReplies() throws {
        let artwork = CompactPlayerArtwork()
        let front = UUID(), back = UUID()
        #expect(artwork.beginRead(front) == nil)
        #expect(artwork.show([front, back]) == [front, back])
        let old = try #require(artwork.beginRead(front))
        let latest = try #require(artwork.beginRead(front))
        #expect(artwork.receive("cover", for: front, request: latest))
        #expect(!artwork.receive("old", for: front, request: old))
        final class Change: @unchecked Sendable { var fired = false }
        let change = Change()
        _ = withObservationTracking { artwork.urls[front] } onChange: { change.fired = true }
        let poll = try #require(artwork.beginRead(front))
        #expect(artwork.receive("cover", for: front, request: poll))
        #expect(!change.fired)
        #expect(artwork.urls[front] == "cover")
        let pending = try #require(artwork.beginRead(back))
        #expect(artwork.show([front]).isEmpty)
        #expect(artwork.beginRead(back) == nil)
        #expect(artwork.show([front, back]) == [back])
        #expect(!artwork.receive("late", for: back, request: pending))
        let noArt = try #require(artwork.beginRead(front))
        #expect(artwork.receive(nil, for: front, request: noArt))
        #expect(change.fired)
        #expect(artwork.urls.isEmpty)
        _ = artwork.show([])
        #expect(artwork.beginRead(front) == nil)
    }

    /// On, as Arc's: tabs in the window's panes and in Picture in Picture have no card, the rest keep their order.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1317"))
    func onShowsTabsOutOfSight() {
        #expect(SidebarPlayerCards.shown([1, 2, 3, 4], onScreen: [2], pictureInPicture: [4], playerOn: true) == [1, 3])
    }

    /// Off: no card at all, a paused video left behind or a tab in Picture in Picture alike.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1317"))
    func offShowsNone() {
        #expect(SidebarPlayerCards.shown([1, 2, 3], onScreen: [], pictureInPicture: [3], playerOn: false).isEmpty)
    }

    /// #1818, Arc: a tab gets its card as it leaves the window's panes while playing, or when it starts playing out of
    /// sight. One left while paused gets none. A card it has stays while paused (paused from the card, or by ✕ on its
    /// Picture in Picture), until the tab is on screen again; leaving it then asks again.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1818"))
    func aTabLeftPausedGetsNoCard() {
        // 1 plays and 2 is paused, both on screen: no cards.
        var carded = SidebarPlayerCards.carded(Set<Int>(), listed: [1, 2], playing: [1], onScreen: [1, 2])
        #expect(carded.isEmpty)
        // Both leave the panes: only the one playing gets its card.
        carded = SidebarPlayerCards.carded(carded, listed: [1, 2], playing: [1], onScreen: [])
        #expect(carded == [1])
        #expect(SidebarPlayerCards.shown([1, 2], onScreen: [], pictureInPicture: [], playerOn: true, carded: carded) == [1])
        // Paused from its card, it keeps it.
        carded = SidebarPlayerCards.carded(carded, listed: [1, 2], playing: [], onScreen: [])
        #expect(carded == [1])
        // 2 starts playing out of sight (a playlist's next track): its card comes.
        carded = SidebarPlayerCards.carded(carded, listed: [1, 2], playing: [2], onScreen: [])
        #expect(carded == [1, 2])
        // 1 back on screen, then left paused: no card again.
        carded = SidebarPlayerCards.carded(carded, listed: [1, 2], playing: [2], onScreen: [1])
        #expect(carded == [2])
        carded = SidebarPlayerCards.carded(carded, listed: [1, 2], playing: [2], onScreen: [])
        #expect(carded == [2])
        // A tab no longer listed (dismissed, closed) has none.
        #expect(SidebarPlayerCards.carded(carded, listed: [1], playing: [], onScreen: []).isEmpty)
    }

    /// #1818: a video left while playing goes to Picture in Picture, which shows no card; closed with ✕ (which pauses it)
    /// or the minimize button, its card shows, paused or playing.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1818"))
    func aVideoFromPictureInPictureKeepsItsCard() {
        var carded = SidebarPlayerCards.carded(Set<Int>(), listed: [1], playing: [1], onScreen: [1])
        carded = SidebarPlayerCards.carded(carded, listed: [1], playing: [1], onScreen: [])
        #expect(SidebarPlayerCards.shown([1], onScreen: [], pictureInPicture: [1], playerOn: true, carded: carded).isEmpty)
        carded = SidebarPlayerCards.carded(carded, listed: [1], playing: [], onScreen: [])
        #expect(SidebarPlayerCards.shown([1], onScreen: [], pictureInPicture: [], playerOn: true, carded: carded) == [1])
    }

    /// The setting is on for settings saved before it, and an off switch comes back off.
    /// #1818 (giladgd, 18 Dec 2026): a tab left playing whose automatic Picture in Picture was asked for waits for it,
    /// with no card, as it would have none once its video is out. Its card flashed for about a second before the window
    /// opened. A page that opens nothing (sound without a video) gets its card when it says so, and no page holds it
    /// back longer than the wait.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1818"))
    func aTabWaitingForItsPictureInPictureHasNoCard() {
        #expect(SidebarPlayerCards.shown([1, 2], onScreen: [], pictureInPicture: [], playerOn: true, awaitingPictureInPicture: [1]) == [2])
        #expect(SidebarPlayerCards.shown([1, 2], onScreen: [], pictureInPicture: [], playerOn: true, awaitingPictureInPicture: []) == [1, 2])
        #expect(SidebarPlayerCards.pictureInPictureWait > 1 && SidebarPlayerCards.pictureInPictureWait <= 3)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1317"))
    func settingDefaultsOnAndRoundTrips() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"nowPlayingStyle": "island"}"#.utf8))
        #expect(old.sidebarPlayer)
        var s = AppSettings()
        #expect(s.sidebarPlayer)
        s.sidebarPlayer = false
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(!back.sidebarPlayer)
    }
}
