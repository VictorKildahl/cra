import Foundation

/// Discussion #761, not in Arc: how the now-playing player at the bottom of the sidebar looks. `.arc` is Arc's
/// cards (NowPlayingMetrics, the default). `.island` is a slim bar after Yab's player (yetanotherbrowser/yab,
/// Apache-2.0) in Arc's card colours: the artwork, the title and artist on one line and level bars at rest;
/// hovering opens it to the artwork, a progress bar, times and 15-second skips. It keeps Arc's close, Picture in
/// Picture and volume drawer, and Arc's stack for several players.
public enum NowPlayingStyle: String, Codable, Sendable, CaseIterable {
    case arc
    case island
}

/// What a page's media session (`navigator.mediaSession.metadata`) and its playing media element say, as
/// PageScript's isolated world reads them (`NowPlayingMedia.script`). Everything is optional: a page without a
/// media session has only its element's clock. Audio a page made with `new Audio()` and never added is read in
/// Safari's engine, whose page world keeps the elements it was told to play (`window.__cra.outside()`); in
/// Chromium it has no element to read.
public struct NowPlayingMedia: Equatable, Sendable {
    public struct Artwork: Equatable, Sendable {
        public var src: String
        public var sizes: String
        public init(src: String, sizes: String = "") {
            self.src = src
            self.sizes = sizes
        }

        /// The widest size it lists ("96x96 192x192", SoundCloud's "t500x500"), 0 for none or "any".
        var width: Int {
            sizes.split(separator: " ").compactMap { Int(String(($0.lowercased().split(separator: "x").first ?? "").drop { !$0.isNumber })) }.max() ?? 0
        }
    }

    public var title: String
    public var artist: String
    public var album: String
    public var artwork: [Artwork]
    /// Seconds into the media; nil when no element says.
    public var position: Double?
    /// Its length in seconds: nil when unknown, `.infinity` for a live stream.
    public var duration: Double?
    public var rate: Double
    public var paused: Bool

    public init(title: String = "", artist: String = "", album: String = "", artwork: [Artwork] = [],
                position: Double? = nil, duration: Double? = nil, rate: Double = 1, paused: Bool = false) {
        self.title = title
        self.artist = artist
        self.album = album
        self.artwork = artwork
        self.position = position
        self.duration = duration
        self.rate = rate
        self.paused = paused
    }

    /// Which of a page's media elements the player reads, as a JS function: it takes candidates
    /// (`{paused, ended, muted, volume, currentTime}`) and answers the index of the one that plays and can be
    /// heard, else the one that played, hasn't ended and can be heard (paused from the card), else the one that plays, else the
    /// one that played, else the first; -1 for none. Spotify in Safari's engine plays a muted 7 s clip on a loop in
    /// the page and the track from an element it never adds: the clip played first, so the player showed its clock
    /// going 0 to 7 s over and over, and showed it again once the track was paused.
    public static let choose = """
    (list => {
      const playing = x => !x.paused && !x.ended, heard = x => !x.muted && x.volume > 0;
      let i = list.findIndex(x => playing(x) && heard(x));
      if (i < 0) i = list.findIndex(x => x.currentTime > 0 && !x.ended && heard(x));
      if (i < 0) i = list.findIndex(playing);
      if (i < 0) i = list.findIndex(x => x.currentTime > 0);
      return list.length ? Math.max(0, i) : -1;
    })
    """

    /// Compact cards only need the cover. Bound the reply here, before a large inline
    /// image crosses the browser bridge and is parsed on the main thread every two seconds.
    public static let artworkScript = """
    (() => {
      const md = navigator.mediaSession ? navigator.mediaSession.metadata : null;
      const items = md && md.artwork || [];
      const artwork = [];
      for (let i = 0; i < Math.min(items.length, 16); i++) {
        const {src, sizes} = items[i];
        if (src && src.length <= 4096) artwork.push({src, sizes: (sizes || '').slice(0, 128)});
      }
      if (!items.length) {
        const og = document.querySelector('meta[property="og:image"]');
        if (og && og.content && og.content.length <= 4096) {
          const src = new URL(og.content, location.href).href;
          if (src.length <= 4096) artwork.push({src, sizes: ''});
        }
      }
      return JSON.stringify({artwork});
    })()
    """

    /// Run in the page's isolated world: the media session's metadata (DOM objects are shared between worlds)
    /// and the element `choose` picks among the document's and, in Safari's engine, those playing outside it
    /// (`window.__cra.outside()`, PageScript: their clocks, a length of -1 for a live one). A page whose media session names no
    /// artwork (Bandcamp sets none) offers its og:image, an album's cover there. A YouTube live stream, whose
    /// element says a finite length, is reported live while YouTube's player shows its Live badge. A JSON string, or "" when there is
    /// neither metadata nor an element. `duration` is -1 for a live stream (Infinity has no JSON).
    public static let script = """
    (() => {
      const md = navigator.mediaSession ? navigator.mediaSession.metadata : null;
      const outside = window.__cra && window.__cra.outside ? window.__cra.outside() : [];
      const media = [...document.querySelectorAll('video,audio')].concat(outside);
      const m = media[\(choose)(media)];
      if (!md && !m) return '';
      let art = md && md.artwork ? [...md.artwork].map(a => ({ src: String(a.src || ''), sizes: String(a.sizes || '') })) : [];
      const og = document.querySelector('meta[property="og:image"]');
      if (!art.length && og && og.content) art = [{ src: new URL(og.content, location.href).href, sizes: '' }];
      // YouTube gives a live stream a finite length (its rewind window, hours long); its player's Live badge shows.
      const badge = document.querySelector('.ytp-live-badge');
      const d = m ? (badge && badge.getClientRects().length ? Infinity : m.duration) : NaN;
      return JSON.stringify({
        title: md ? String(md.title || '') : '', artist: md ? String(md.artist || '') : '', album: md ? String(md.album || '') : '',
        artwork: art.slice(0, 16),
        position: m && isFinite(m.currentTime) ? m.currentTime : null,
        duration: m ? (d === Infinity ? -1 : isFinite(d) && d > 0 ? d : null) : null,
        rate: m ? m.playbackRate : 1, paused: m ? m.paused : true
      });
    })()
    """

    /// The script's answer; nil for "" or anything else.
    public static func parse(_ json: String) -> NowPlayingMedia? {
        guard let data = json.data(using: .utf8),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func text(_ key: String) -> String {
            String((o[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(512))
        }
        let art = (o["artwork"] as? [[String: Any]] ?? []).compactMap { a -> Artwork? in
            guard let src = a["src"] as? String, !src.isEmpty, src.count <= 4096 else { return nil }
            return Artwork(src: src, sizes: a["sizes"] as? String ?? "")
        }
        let duration: Double? = (o["duration"] as? Double).flatMap { $0 < 0 ? .infinity : $0 > 0 ? $0 : nil }
        let position = (o["position"] as? Double).map { max(0, $0) }
        let rate = (o["rate"] as? Double).flatMap { $0.isFinite ? $0 : nil } ?? 1
        return NowPlayingMedia(title: text("title"), artist: text("artist"), album: text("album"), artwork: art,
                               position: position, duration: duration, rate: rate, paused: o["paused"] as? Bool ?? false)
    }

    /// The artwork to show `pixels` wide: the smallest at least that wide, else the widest. One with no size
    /// (or "any") counts as wide enough but comes after the sized ones, since it can be anything.
    public func artworkURL(forPixels pixels: Int) -> String? {
        guard !artwork.isEmpty else { return nil }
        let sized = artwork.filter { $0.width > 0 }
        if let fit = sized.filter({ $0.width >= pixels }).min(by: { $0.width < $1.width }) { return fit.src }
        if let any = artwork.first(where: { $0.width == 0 }) { return any.src }
        return sized.max(by: { $0.width < $1.width })?.src
    }
}

/// Where the media is between reads: the last read moved on by the time since at its rate while it plays,
/// held at its end.
public struct NowPlayingClock: Equatable, Sendable {
    public var position: Double
    public var duration: Double?
    public var rate: Double
    public var playing: Bool
    /// When it was read, on the app's clock.
    public var readAt: TimeInterval

    public init(position: Double, duration: Double?, rate: Double = 1, playing: Bool, readAt: TimeInterval) {
        self.position = position
        self.duration = duration
        self.rate = rate
        self.playing = playing
        self.readAt = readAt
    }

    public func position(at now: TimeInterval) -> Double {
        let moved = playing ? max(0, now - readAt) * max(0, rate) : 0
        let p = position + moved
        if let d = duration, d.isFinite { return min(max(0, p), d) }
        return max(0, p)
    }

    /// How far through it is, 0…1; nil without a finite length.
    public func fraction(at now: TimeInterval) -> Double? {
        guard let d = duration, d.isFinite, d > 0 else { return nil }
        return min(1, max(0, position(at: now) / d))
    }

    /// Whether its times move on after `now`: it plays, forwards, and hasn't reached a finite end.
    public func advances(at now: TimeInterval) -> Bool {
        guard let d = duration, d.isFinite else { return false }
        return playing && rate > 0 && position(at: now) < d
    }
}

/// A card's model as the island tells two of them apart (NowPlayingIsland.change). The app's model also holds the
/// tab's icon and the artwork as images, which CraCore can't name, so it conforms to this instead of moving here.
public protocol NowPlayingIslandModel: Equatable {
    var media: NowPlayingMedia? { get set }
    var clock: NowPlayingClock? { get set }
}

/// The island's decisions: what the open card's progress row and transport buttons show.
public enum NowPlayingIsland {
    /// Skips when the page has no tracks to move between, as Yab's: 15 seconds.
    public static let skipSeconds: Double = 15

    public enum Transport: Equatable, Sendable {
        case previousTrack, nextTrack, skipBack, skipAhead
    }

    /// Each side's button: the page's previous/next track where it handles them (a playlist), else a 15-second
    /// skip when there is something to skip through, else the track button, dimmed.
    public static func transport(hasPrevious: Bool, hasNext: Bool, canSeek: Bool) -> (leading: Transport, trailing: Transport) {
        (hasPrevious || !canSeek ? .previousTrack : .skipBack, hasNext || !canSeek ? .nextTrack : .skipAhead)
    }

    /// How the open card fits its width (Victor, 26 Nov 2026: a narrow sidebar squeezed the title to "Big" and
    /// ran the side buttons into the skips). From 220 pt it is laid out as designed: 48 pt artwork with the title
    /// beside it, three 36 pt buttons 48 pt apart between the tab's icon and the volume button. Narrower, the
    /// artwork stays on the left with the title beside it (Ady on Discord, 30 Nov 2026: at a sidebar showing three
    /// favorites a row the artwork jumped above the title): 40 pt, the title 10 pt after it, Picture in Picture
    /// under close so the title keeps their width, and the card 6 pt shorter. Only under 160 pt of card, where
    /// less than 60 pt would be left for the title, does it stack: 40 pt artwork with Picture in Picture and close
    /// beside it, the title and artist under it at full width. The buttons row first draws closer (32 pt, 40
    /// apart), then leaves out the tab's icon (the artwork goes back to the tab too), and at the very narrowest
    /// the volume button.
    public struct OpenLayout: Equatable, Sendable {
        public var stacked: Bool
        public var height: Double
        public var cover: Double
        /// Where the title starts, from the card's left (beside the artwork; the card's padding when stacked).
        public var textLeading: Double
        /// Picture in Picture sits under close instead of left of it.
        public var pipUnderClose: Bool
        /// The progress bar's top, from the card's top, beside the artwork (stacked, it follows the text).
        public var scrubberTop: Double
        public var button: Double
        public var pitch: Double
        public var showsBack: Bool
        public var showsVolume: Bool
        /// Where the three buttons' middle one is centred, from the card's left.
        public var transportCentre: Double
    }

    public static let wideWidth: Double = 220
    /// Narrower than this the artwork goes above the title.
    public static let besideWidth: Double = 160
    static let padding: Double = 12
    static let sideButton: Double = 28, sideMargin: Double = 10, sideGap: Double = 6

    /// The progress row's room in the open card: the bar and the times under it, down to the buttons (#1666).
    public static let progressRowHeight: Double = 34

    /// `progressRow` false: the page gives no length (`progress` is `.hidden`), so the card leaves out the row's room
    /// and the buttons come up under the artwork and the title instead of below an empty band (GitHub #1666).
    public static func openLayout(width w: Double, progressRow: Bool = true) -> OpenLayout {
        let wide = w >= wideWidth, stacked = w < besideWidth
        func needs(_ button: Double, _ pitch: Double, back: Bool, volume: Bool) -> Double {
            2 * sideMargin + (back ? sideButton + sideGap : 0) + (volume ? sideButton + sideGap : 0) + 2 * pitch + button
        }
        let options: [(Double, Double, Bool, Bool)] = [(36, 48, true, true), (32, 40, true, true), (32, 40, false, true),
                                                       (32, 40, false, false), (28, 34, false, false)]
        let pick = options.first { needs($0.0, $0.1, back: $0.2, volume: $0.3) <= w } ?? options[options.count - 1]
        let left = sideMargin + (pick.2 ? sideButton + sideGap : 0)
        let right = w - sideMargin - (pick.3 ? sideButton + sideGap : 0)
        let cover: Double = wide ? 48 : 40
        let height: Double = (wide ? 144 : stacked ? 178 : 138) - (progressRow ? 0 : progressRowHeight)
        return OpenLayout(stacked: stacked, height: height, cover: cover,
                          textLeading: stacked ? padding : padding + cover + (wide ? padding : 10),
                          pipUnderClose: !wide && !stacked, scrubberTop: wide ? 66 : 60,
                          button: pick.0, pitch: pick.1, showsBack: pick.2, showsVolume: pick.3, transportCentre: (left + right) / 2)
    }

    /// A call (#1054) swaps the transport for its microphone and camera, as Arc's call card swaps its music
    /// buttons: open, the two stand half a pitch either side of where the transport's middle button was, at
    /// its size; the volume button and Picture in Picture go, as on Arc's call card.
    public static func callCentres(_ fit: OpenLayout) -> (microphone: Double, camera: Double) {
        (fit.transportCentre - fit.pitch / 2, fit.transportCentre + fit.pitch / 2)
    }

    /// At rest the call's two buttons take the end button's place: the camera where the play button's 22 pt
    /// square sits, 6 pt in from the right, and the microphone one 24 pt step left of it.
    public static let restCallButton: Double = 22
    public static let restCallStep: Double = 24
    public static func restCallCentres(width w: Double) -> (microphone: Double, camera: Double) {
        let camera = w - 6 - restCallButton / 2
        return (camera - restCallStep, camera)
    }

    /// The parts of the island a click lands on (#1657).
    public enum Part: String, CaseIterable, Sendable {
        /// The open card's title, and the artist under it.
        case title, artist
        /// The resting island's one line: the title and the artist together.
        case line
        /// The artwork, a button, the progress bar or the volume slider: each has a click of its own.
        case control
        /// Anything else on the card: its fill, the times, the room between its parts.
        case background
    }

    public enum Click: Equatable, Sendable {
        /// The control under the pointer takes it.
        case control
        /// The card takes it and goes back to the playing tab, as the artwork does.
        case backToTab
        /// The card takes it and does nothing.
        case nothing
    }

    /// What a click on a part of the island does (#1657). The words go back to the playing tab, the artist's as the
    /// title's, and every click its controls don't take stays on the card. A click on the artist, a plain label, went
    /// on past the island and selected the tab row behind it.
    public static func click(on part: Part) -> Click {
        switch part {
        case .control: .control
        case .title, .artist, .line: .backToTab
        case .background: .nothing
        }
    }

    /// Seeking needs a position and a finite length (a live stream has neither).
    public static func canSeek(_ media: NowPlayingMedia?) -> Bool {
        guard let m = media, m.position != nil, let d = m.duration else { return false }
        return d.isFinite
    }

    public enum Progress: Equatable, Sendable {
        /// No length known: the open card shows no progress row.
        case hidden
        /// A live stream: "Live" where the times go, no bar to drag.
        case live
        /// "1:23" on the left, "-2:05" on the right, the bar filled to `fraction`.
        case times(elapsed: String, remaining: String, fraction: Double)
    }

    public static func progress(_ clock: NowPlayingClock?, at now: TimeInterval) -> Progress {
        guard let clock, let d = clock.duration else { return .hidden }
        guard d.isFinite else { return .live }
        let p = clock.position(at: now)
        return .times(elapsed: timeLabel(p), remaining: "-" + timeLabel(max(0, d - p)), fraction: clock.fraction(at: now) ?? 0)
    }

    /// How often the cards' progress rows move on by themselves, nil for not at all: only while the stack is open and in
    /// sight and one of its times runs. `clocks`: the cards', nil for one with no times to show (a call, an agent's).
    public static func tickInterval(open: Bool, visible: Bool, clocks: [NowPlayingClock?], at now: TimeInterval) -> TimeInterval? {
        open && visible && clocks.contains { $0?.advances(at: now) == true } ? 0.25 : nil
    }

    /// What a card's next model changes on it.
    public enum Change: Equatable, Sendable {
        /// Nothing: the card stays as it is.
        case none
        /// Only the read: when it was made and where the media was then. The progress row moves on; the words, the
        /// colours and the card's layout stay.
        case clockOnly
        /// Anything more: the card takes the whole model, sets its colours again and is laid out.
        case all
    }

    /// The island reads every card that shows again every 2 s, a paused one too (BrowserManager.scheduleMediaPoll),
    /// and each read is a new model because its read time is new. Taken whole, every read set the card's colours
    /// again and laid out the main window, every 2 s while a card showed. A read that differs only in its time and
    /// the position read at it is `.clockOnly`. A new length, rate or pause is `.all`: the length decides the skips
    /// and the open card's height, and the others come seldom.
    public static func change<Model: NowPlayingIslandModel>(from old: Model?, to new: Model) -> Change {
        guard let old else { return .all }
        if old == new { return .none }
        return withoutRead(old) == withoutRead(new) ? .clockOnly : .all
    }

    /// The model with its read time and the position read at it set aside. Whether a position was read stays: the
    /// skips and the progress row need one (`canSeek`, `NowPlaying.Entry.clock`).
    private static func withoutRead<Model: NowPlayingIslandModel>(_ model: Model) -> Model {
        var m = model
        if m.media?.position != nil { m.media?.position = 0 }
        m.clock?.position = 0
        m.clock?.readAt = 0
        return m
    }

    /// "0:07", "12:34", "1:02:03".
    public static func timeLabel(_ seconds: Double) -> String {
        let s = Int(max(0, seconds.isFinite ? seconds : 0).rounded(.down))
        let h = s / 3600, m = (s % 3600) / 60, r = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, r) : String(format: "%d:%02d", m, r)
    }

    /// Where a drag at `fraction` (0…1) of the bar seeks to.
    public static func seekTarget(fraction: Double, duration: Double) -> Double {
        guard duration.isFinite, duration > 0 else { return 0 }
        return min(max(0, fraction), 1) * duration
    }

    /// What the title line says: the media session's title, else the tab's own title without the mark some sites
    /// put in front of it while they play (Bandcamp's "▶︎ Minecraft - Volume Alpha | C418"): the island says that.
    public static func title(_ media: NowPlayingMedia?, tabTitle: String) -> String {
        let t = media?.title ?? ""
        return t.isEmpty ? withoutPlayingMark(tabTitle) : t
    }

    /// ▶ ► ▸ ⏵ 🔊 🔉 ♪ ♫ (with or without a variation selector) and the spaces after them, at the start only.
    static func withoutPlayingMark(_ title: String) -> String {
        let marks: Set<UInt32> = [0x25B6, 0x25BA, 0x25B8, 0x23F5, 0x1F50A, 0x1F509, 0x266A, 0x266B, 0xFE0E, 0xFE0F, 0x20, 0xA0]
        let rest = title.unicodeScalars.drop { marks.contains($0.value) }
        return rest.isEmpty ? title : String(String.UnicodeScalarView(rest))
    }
}
