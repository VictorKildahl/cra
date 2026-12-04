import Foundation

/// The sidebar player's play/pause button: whether a press pauses the page or plays it.
///
/// The button shows the card's state, which follows the tab's sound (the media session on Chrome's
/// framework). The page can change under it (paused on the page while the engine still holds the
/// tab audible), so the page is read first: its media session's `playbackState` when it sets one,
/// then its media elements while one of them plays. Otherwise the card decides. Spotify and
/// SoundCloud play from an element they never add to the document, so their pages have no
/// element that plays (Spotify's holds a short clip that stays paused). Before, such a page read as
/// paused, and Pause played it again (#1188).
public enum PlayerToggle {
    public enum Op: String, Equatable, Sendable { case play, pause }

    /// Run in the page's isolated world (DOM objects are shared between worlds): the media
    /// session's playbackState ("none" when the page sets none), then "playing", "paused" or
    /// "none" for the document's media elements. For example "none paused". Called with "state",
    /// as the player's element script is for its reads.
    public static let script = """
    ((read) => {
      if (read !== 'state') return '';
      const s = navigator.mediaSession ? String(navigator.mediaSession.playbackState || 'none') : 'none';
      const media = [...document.querySelectorAll('video,audio')];
      return s + ' ' + (media.some(m => !m.paused && !m.ended) ? 'playing' : media.length ? 'paused' : 'none');
    })("state")
    """

    /// What a press does, from the script's answer (nil when the page couldn't be read) and the
    /// card's state.
    public static func op(page: String?, cardPlaying: Bool) -> Op {
        let parts = (page ?? "").split(separator: " ").map(String.init)
        let session = parts.first, elements = parts.count > 1 ? parts[1] : nil
        if session == "playing" { return .pause }
        if session == "paused" { return .play }
        if elements == "playing" { return .pause }
        return cardPlaying ? .pause : .play
    }
}

extension NowPlayingMedia {
    /// What a card shows of the media read from its page, and whether its page plays outside the
    /// document. A card that plays while the element read is paused plays something else (Spotify,
    /// SoundCloud), so the element's time isn't the track's: Spotify's paused 7 s clip stood at
    /// 0:04 (#1188). The card keeps knowing it once paused, until an element of the page plays.
    public func shown(cardPlaying: Bool, outside wasOutside: Bool) -> (media: NowPlayingMedia, outside: Bool) {
        let outside = !paused ? false : wasOutside || (cardPlaying && position != nil && duration?.isInfinite != true)
        guard outside else { return (self, false) }
        var m = self
        m.position = nil
        m.duration = nil
        return (m, true)
    }
}
