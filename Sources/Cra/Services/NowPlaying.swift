import Foundation
import Observation

/// Arc's "now playing" player at the bottom of the sidebar (issue #33): every tab of the
/// window that played sound since it loaded, oldest first. Only sound Chromium's media session
/// can control counts, as Arc's player follows that session: a notification ding (under 5 s)
/// or Web Audio alone makes no card (#411). A tab stays listed while paused
/// and leaves when it is dismissed, closes, sleeps, or navigates while quiet. The sidebar
/// shows the ones that aren't on screen and earned a card: left while playing, or playing out of
/// sight (`carded`, #1818). Fed by BrowserManager.
@MainActor @Observable
final class NowPlaying {
    struct Entry: Equatable, Identifiable {
        let id: UUID
        var playing: Bool
        /// The page registered media session handlers for these (else the buttons are dimmed).
        var hasPrevious = false
        var hasNext = false
        /// A video plays: the card offers Picture in Picture.
        var hasVideo = false
        /// The tab's media volume (Arc's volume drawer), 0...1.
        var volume = 1.0
        /// What the page's media session and media element said at the last read (the island player,
        /// Discussion #761), and when on the app's clock. Only read while that player is chosen.
        var media: NowPlayingMedia?
        var mediaReadAt: TimeInterval = 0
        /// The page plays outside the document (Spotify, SoundCloud): its elements' time isn't the track's (#1188).
        var playsOutsideDocument = false
        /// The tab is in a call (#1054): the card shows the call's buttons (microphone, camera, hang up).
        var call: PlayerCall?

        /// Where the media is, moved on since the read while it plays.
        var clock: NowPlayingClock? {
            guard let m = media, let p = m.position else { return nil }
            return NowPlayingClock(position: p, duration: m.duration, rate: m.rate, playing: playing && !m.paused, readAt: mediaReadAt)
        }
    }

    /// `skip` moves the media by seconds (negative: back), `seek` puts it at seconds from the start, and
    /// `refreshMedia` reads the page's media session again (the island player).
    /// `call` runs one of the call's buttons through the page's media session handler (#1054).
    enum Action { case togglePlayback, previous, next, toggleMute, dismiss, show, pictureInPicture, setVolume(Double), skip(Double), seek(Double), refreshMedia, call(PlayerCall.Button) }

    var entries: [Entry] = [] { didSet { settleCards() } }
    /// Tabs in the window's panes, and tabs whose video is in Picture in Picture: no card.
    var onScreen: Set<UUID> = [] { didSet { settleCards() } }
    /// The tabs out of sight that earned a card (SidebarPlayerCards.carded, #1818): left while playing, or playing
    /// since. A tab left paused has none, as in Arc.
    private(set) var carded: Set<UUID> = []
    var pictureInPicture: Set<UUID> = []
    /// Tabs of a locked space (#929): no card.
    var locked: Set<UUID> = []
    /// Tabs left playing whose automatic Picture in Picture was asked for and hasn't opened or been turned down yet: no
    /// card meanwhile, so it doesn't flash up before the window opens (SidebarPlayerCards, #1818).
    var awaitingPictureInPicture: Set<UUID> = []
    /// Settings ▸ Tabs ▸ "Sidebar player" (#1317, not in Arc). Off, no card shows; the entries are still kept, so
    /// the tabs' speakers and Picture in Picture work as before and the cards are back when it's on again.
    var playerOn = true
    /// Compact cards need media metadata only while showing the optional artwork gradient.
    let compactArtwork = CompactPlayerArtwork()
    @ObservationIgnored var perform: (UUID, Action) -> Void = { _, _ in }

    /// Oldest first, as Arc stacks them (the newest is the front card).
    var shown: [Entry] {
        let ids = Set(SidebarPlayerCards.shown(entries.map(\.id), onScreen: onScreen, pictureInPicture: pictureInPicture, playerOn: playerOn,
                                               carded: carded, awaitingPictureInPicture: awaitingPictureInPicture))
        return entries.filter { ids.contains($0.id) && !locked.contains($0.id) }
    }

    /// Minimize on a Picture in Picture video (#434, #475): the video goes to the sidebar player whatever its sound
    /// says, as Arc's Minimize does; a muted one would otherwise have no card and no way back but its tab.
    func earnCard(_ id: UUID) {
        guard entries.contains(where: { $0.id == id }), !onScreen.contains(id) else { return }
        carded.insert(id)
    }

    private func settleCards() {
        let next = SidebarPlayerCards.carded(carded, listed: entries.map(\.id), playing: Set(entries.filter(\.playing).map(\.id)),
                                             onScreen: onScreen)
        if next != carded { carded = next }
    }

    func update(_ id: UUID, _ change: (inout Entry) -> Void) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        var e = entries[i]
        change(&e)
        if e != entries[i] { entries[i] = e }
    }

    func remove(_ id: UUID) {
        if entries.contains(where: { $0.id == id }) { entries.removeAll { $0.id == id } }
    }
}
