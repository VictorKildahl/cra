import Foundation
import JavaScriptCore
import Testing
@testable import CraCore

/// Discussion #761: the island player (after Yab's), an option next to Arc's cards.
@Suite struct NowPlayingIslandTests {
    // MARK: The setting

    /// Arc's cards by default; an older settings.json loads Arc's, and the choice isn't reported.
    @Test func arcByDefault() throws {
        #expect(AppSettings().nowPlayingStyle == .arc)
        let s = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(s.nowPlayingStyle == .arc)
        #expect(UsageStats.reportedSettings.contains("nowPlayingStyle"))
    }

    /// Saved and read back; a style from a newer Cra loads Arc's instead of failing the file.
    @Test func savedAndReadBack() throws {
        var s = AppSettings()
        s.nowPlayingStyle = .island
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.nowPlayingStyle == .island)
        let unknown = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"nowPlayingStyle":"bubble","nowPlayingTint":"theme"}"#.utf8))
        #expect(unknown.nowPlayingStyle == .arc)
        #expect(unknown.nowPlayingTint == .theme)
    }

    // MARK: What the page says

    @Test func compactArtworkReadsOnlyTheCover() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
        var navigator = { mediaSession: { metadata: { title: 'Title', artwork: [{src:'cover.png', sizes:'112x112'}] } } };
        var document = { querySelector: () => null };
        """)
        let json = try #require(context.evaluateScript(NowPlayingMedia.artworkScript)?.toString())
        let read = try #require(NowPlayingMedia.parse(json))
        #expect(read == NowPlayingMedia(artwork: [.init(src: "cover.png", sizes: "112x112")]))
    }

    @Test func compactArtworkBoundsTheReplyBeforeItLeavesThePage() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
        var location = {href: 'https://example.org/'};
        function URL(src) { this.href = src; }
        var large = 'data:image/png;base64,' + 'A'.repeat(1024 * 1024);
        var art = [{src: large}, {src: 'cover.png', sizes: '112x112 ' + '1'.repeat(65536)}];
        var navigator = {mediaSession: {metadata: {artwork: art}}};
        var document = {querySelector: () => ({content: large})};
        """)
        func read() throws -> NowPlayingMedia {
            let json = try #require(context.evaluateScript(NowPlayingMedia.artworkScript)?.toString())
            let bytes = json.utf8.count
            #expect(bytes < 1024)
            return try #require(NowPlayingMedia.parse(json))
        }
        #expect(try read().artworkURL(forPixels: 112) == "cover.png")
        context.evaluateScript("art.length = 0")
        #expect(try read().artwork.isEmpty)
        context.evaluateScript("document.querySelector = () => ({content: 'https://example.org/cover.png'})")
        #expect(try read().artworkURL(forPixels: 112) == "https://example.org/cover.png")
    }

    @Test func readsTheMediaSessionAndTheElement() throws {
        let json = #"{"title":"  Slow Tides ","artist":"Harbour Lights","album":"Low Season","artwork":[{"src":"https://x.test/a96.png","sizes":"96x96"},{"src":"https://x.test/a512.png","sizes":"512x512"}],"position":72.5,"duration":234,"rate":1,"paused":false}"#
        let m = try #require(NowPlayingMedia.parse(json))
        #expect(m.title == "Slow Tides")
        #expect(m.artist == "Harbour Lights")
        #expect(m.album == "Low Season")
        #expect(m.artwork.count == 2)
        #expect(m.position == 72.5)
        #expect(m.duration == 234)
        #expect(!m.paused)
    }

    /// A live stream says -1 (Infinity has no JSON); an element with no length yet says null; a page with
    /// neither metadata nor an element says "" and has nothing to show.
    @Test func liveStreamsAndUnknownLengths() throws {
        #expect(try #require(NowPlayingMedia.parse(#"{"position":12,"duration":-1}"#)).duration == .infinity)
        #expect(try #require(NowPlayingMedia.parse(#"{"position":0,"duration":null}"#)).duration == nil)
        #expect(NowPlayingMedia.parse("") == nil)
        #expect(NowPlayingMedia.parse("not json") == nil)
    }

    /// Artwork with an empty or absurdly long address is left out.
    @Test func dropsUnusableArtwork() throws {
        let long = String(repeating: "a", count: 5000)
        let m = try #require(NowPlayingMedia.parse(#"{"artwork":[{"src":""},{"src":"\#(long)"},{"src":"https://x.test/ok.png"}]}"#))
        #expect(m.artwork.map(\.src) == ["https://x.test/ok.png"])
    }

    /// The smallest picture wide enough for the pixels wanted, else the widest; an unsized one counts as wide
    /// enough only after the sized ones.
    @Test func choosesTheArtworkThatFits() {
        let m = NowPlayingMedia(artwork: [.init(src: "s96", sizes: "96x96"), .init(src: "s512", sizes: "512x512"),
                                          .init(src: "s256", sizes: "256x256")])
        #expect(m.artworkURL(forPixels: 112) == "s256")
        #expect(m.artworkURL(forPixels: 64) == "s96")
        #expect(m.artworkURL(forPixels: 1024) == "s512")
        let unsized = NowPlayingMedia(artwork: [.init(src: "s96", sizes: "96x96"), .init(src: "any", sizes: "any")])
        #expect(unsized.artworkURL(forPixels: 112) == "any")
        #expect(unsized.artworkURL(forPixels: 64) == "s96")
        #expect(NowPlayingMedia().artworkURL(forPixels: 112) == nil)
        #expect(NowPlayingMedia(artwork: [.init(src: "a", sizes: "48x48 192x192")]).artwork[0].width == 192)
    }

    /// SoundCloud lists its covers as "t500x500" … "t80x80": read as sizes, so the island loads the 120 px one,
    /// not the first.
    @Test func readsSoundCloudsSizes() {
        let sc = NowPlayingMedia(artwork: ["t500x500", "t300x300", "t250x250", "t120x120", "t80x80"].map { .init(src: $0, sizes: $0) })
        #expect(sc.artwork.map(\.width) == [500, 300, 250, 120, 80])
        #expect(sc.artworkURL(forPixels: 112) == "t120x120")
    }

    // MARK: The clock

    /// Between reads the position moves on at the media's rate while it plays, stays put while paused, and
    /// stops at the end.
    @Test func positionMovesOnBetweenReads() {
        let playing = NowPlayingClock(position: 10, duration: 60, rate: 1, playing: true, readAt: 100)
        #expect(playing.position(at: 102.5) == 12.5)
        #expect(playing.position(at: 99) == 10)
        #expect(playing.position(at: 500) == 60)
        #expect(playing.fraction(at: 100) == 10.0 / 60)
        let fast = NowPlayingClock(position: 10, duration: nil, rate: 2, playing: true, readAt: 0)
        #expect(fast.position(at: 3) == 16)
        #expect(fast.fraction(at: 3) == nil)
        let paused = NowPlayingClock(position: 10, duration: 60, rate: 1, playing: false, readAt: 0)
        #expect(paused.position(at: 30) == 10)
    }

    /// The open cards' times move on only while one runs in sight. Before, an open island ticked four times a second
    /// whatever it showed: 240 a minute for a paused card, a live one, a call or a covered window.
    @Test func ticksOnlyWhileATimeRunsInSight() {
        /// The ticks in a minute from `start`, asking after each as the tray does.
        func ticks(open: Bool = true, visible: Bool = true, _ clocks: NowPlayingClock?..., from start: TimeInterval = 0) -> Int {
            var now = start, count = 0
            while let interval = NowPlayingIsland.tickInterval(open: open, visible: visible, clocks: clocks, at: now), count < 240 {
                now += interval
                count += 1
            }
            return count
        }
        func clock(at position: Double = 0, of duration: Double? = 120, rate: Double = 1, playing: Bool = true) -> NowPlayingClock {
            NowPlayingClock(position: position, duration: duration, rate: rate, playing: playing, readAt: 0)
        }
        #expect(ticks(clock()) == 240)
        #expect(ticks(open: false, clock()) == 0)
        #expect(ticks(visible: false, clock()) == 0)
        #expect(ticks(clock(playing: false)) == 0)
        #expect(ticks(clock(rate: 0)) == 0)
        #expect(ticks(clock(of: .infinity)) == 0)
        #expect(ticks(clock(of: nil)) == 0)
        // A call or an agent's card has no times.
        #expect(ticks(nil) == 0)
        #expect(ticks() == 0)
        // One running card in the stack is enough.
        #expect(ticks(nil, clock(playing: false), clock()) == 240)
        // Two seconds from the end: the last tick is the one that shows the end.
        #expect(ticks(clock(at: 118)) == 8)
        #expect(ticks(clock(at: 118), from: 5) == 0)
    }

    /// A card's model as the app's holds it: the words, the artwork and the play state beside the read.
    private struct Card: NowPlayingIslandModel {
        var title = "Slow Tides"
        var artwork = "https://x.test/a.png"
        var playing = true
        var media: NowPlayingMedia?
        var clock: NowPlayingClock?

        /// Read at `readAt` with the media at `position`, as BrowserManager's poll makes it (NowPlaying.Entry.clock).
        static func read(at readAt: TimeInterval, position: Double? = 72, duration: Double? = 234, rate: Double = 1,
                         paused: Bool = false, playing: Bool = true) -> Card {
            let media = NowPlayingMedia(title: "Slow Tides", artist: "Harbour Lights", position: position, duration: duration,
                                        rate: rate, paused: paused)
            return Card(playing: playing, media: media, clock: position.map {
                NowPlayingClock(position: $0, duration: duration, rate: rate, playing: playing && !paused, readAt: readAt)
            })
        }
    }

    /// The poll reads every card again every 2 s, and each read has a new time, a paused card's too. A read that moved
    /// only the time moves only the progress row; anything the card shows or is laid out by takes the whole card. Before,
    /// every model that differed was taken whole: the card's colours were set and the main window laid out every 2 s.
    @Test func aReadThatMovesOnlyTheTimeChangesOnlyTheClock() {
        let now = Card.read(at: 100)
        var retitled = Card.read(at: 102, position: 74), newArtwork = Card.read(at: 102, position: 74)
        retitled.title = "Low Season"
        newArtwork.artwork = "https://x.test/b.png"
        let table: [(String, Card?, Card, NowPlayingIsland.Change)] = [
            ("the same read", now, now, .none),
            ("a paused card read again", Card.read(at: 100, paused: true), Card.read(at: 102, paused: true), .clockOnly),
            ("a playing card read again", now, Card.read(at: 102, position: 74), .clockOnly),
            ("a seek on the page", now, Card.read(at: 102, position: 150), .clockOnly),
            ("a new card", nil, now, .all),
            ("a new title", now, retitled, .all),
            ("new artwork", now, newArtwork, .all),
            ("the tab went quiet", now, Card.read(at: 102, position: 74, playing: false), .all),
            ("the page paused", now, Card.read(at: 102, position: 74, paused: true), .all),
            ("a new length", now, Card.read(at: 102, position: 74, duration: 240), .all),
            ("a live stream now", now, Card.read(at: 102, position: 74, duration: .infinity), .all),
            ("no position any more", now, Card.read(at: 102, position: nil), .all),
            ("a new rate", now, Card.read(at: 102, position: 74, rate: 2), .all),
        ]
        for (row, old, new, change) in table {
            #expect(NowPlayingIsland.change(from: old, to: new) == change, "\(row)")
        }
    }

    // MARK: The open card

    @Test func progressRow() {
        let clock = NowPlayingClock(position: 83, duration: 208, playing: false, readAt: 0)
        #expect(NowPlayingIsland.progress(clock, at: 0) == .times(elapsed: "1:23", remaining: "-2:05", fraction: 83.0 / 208))
        let live = NowPlayingClock(position: 83, duration: .infinity, playing: true, readAt: 0)
        #expect(NowPlayingIsland.progress(live, at: 0) == .live)
        let unknown = NowPlayingClock(position: 83, duration: nil, playing: true, readAt: 0)
        #expect(NowPlayingIsland.progress(unknown, at: 0) == .hidden)
        #expect(NowPlayingIsland.progress(nil, at: 0) == .hidden)
    }

    @Test func timeLabels() {
        #expect(NowPlayingIsland.timeLabel(7.9) == "0:07")
        #expect(NowPlayingIsland.timeLabel(754) == "12:34")
        #expect(NowPlayingIsland.timeLabel(3723) == "1:02:03")
        #expect(NowPlayingIsland.timeLabel(-4) == "0:00")
        #expect(NowPlayingIsland.timeLabel(.nan) == "0:00")
    }

    /// A playlist's own previous/next win; without them a seekable track gets 15-second skips; with neither
    /// the track buttons stay, dimmed.
    @Test func transportButtons() {
        typealias T = NowPlayingIsland.Transport
        #expect(NowPlayingIsland.transport(hasPrevious: true, hasNext: true, canSeek: true) == (T.previousTrack, T.nextTrack))
        #expect(NowPlayingIsland.transport(hasPrevious: false, hasNext: true, canSeek: true) == (T.skipBack, T.nextTrack))
        #expect(NowPlayingIsland.transport(hasPrevious: false, hasNext: false, canSeek: true) == (T.skipBack, T.skipAhead))
        #expect(NowPlayingIsland.transport(hasPrevious: false, hasNext: false, canSeek: false) == (T.previousTrack, T.nextTrack))
        #expect(NowPlayingIsland.skipSeconds == 15)
    }

    @Test func seekingNeedsAPositionAndAFiniteLength() {
        #expect(NowPlayingIsland.canSeek(NowPlayingMedia(position: 3, duration: 60)))
        #expect(!NowPlayingIsland.canSeek(NowPlayingMedia(position: 3, duration: .infinity)))
        #expect(!NowPlayingIsland.canSeek(NowPlayingMedia(position: nil, duration: 60)))
        #expect(!NowPlayingIsland.canSeek(nil))
        #expect(NowPlayingIsland.seekTarget(fraction: 0.25, duration: 200) == 50)
        #expect(NowPlayingIsland.seekTarget(fraction: 1.4, duration: 200) == 200)
        #expect(NowPlayingIsland.seekTarget(fraction: 0.5, duration: .infinity) == 0)
    }

    /// Wide enough, the open card is as designed; narrower, it stacks and its buttons row gives way in order,
    /// and the three buttons never reach the side buttons or the card's edges.
    @Test func openCardFitsItsWidth() {
        let wide = NowPlayingIsland.openLayout(width: 252)
        #expect(!wide.stacked && wide.height == 144 && wide.cover == 48)
        #expect(wide.button == 36 && wide.pitch == 48 && wide.showsBack && wide.showsVolume)
        #expect(wide.transportCentre == 126)
        #expect(wide.textLeading == 72 && !wide.pipUnderClose && wide.scrubberTop == 66)
        let medium = NowPlayingIsland.openLayout(width: 205)
        #expect(!medium.stacked && medium.cover == 40 && medium.height == 138)
        #expect(medium.button == 32 && medium.showsBack && medium.showsVolume)
        let narrow = NowPlayingIsland.openLayout(width: 147)
        #expect(narrow.stacked && narrow.height > 144 && !narrow.showsBack && !narrow.showsVolume)
        let tiny = NowPlayingIsland.openLayout(width: 100)
        #expect(tiny.button == 28)
        for w in stride(from: 100.0, through: 400, by: 1) {
            let l = NowPlayingIsland.openLayout(width: w)
            let first = l.transportCentre - l.pitch - l.button / 2, last = l.transportCentre + l.pitch + l.button / 2
            let left = l.showsBack ? 10 + 28 + 6 : 10.0, right = w - (l.showsVolume ? 10 + 28 + 6 : 10)
            if w >= 118 { #expect(first >= left - 0.001 && last <= right + 0.001, "width \(w)") }
            #expect(l.stacked == (w < 160))
        }
    }

    /// GitHub #1666: a page whose length the island can't read (its track plays from an element it never adds, as
    /// some music sites' do) gets no progress row, and the open card left the row's room empty between the title and
    /// the buttons. Without the row the card is that much shorter at every width, the buttons keep their place from
    /// the bottom, and they still clear the artwork and the title. With the row nothing changes.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1666")) func openCardWithoutProgressHasNoGap() {
        #expect(NowPlayingIsland.openLayout(width: 252, progressRow: false).height == 110)
        for w in stride(from: 100.0, through: 400, by: 1) {
            let with = NowPlayingIsland.openLayout(width: w), without = NowPlayingIsland.openLayout(width: w, progressRow: false)
            #expect(NowPlayingIsland.openLayout(width: w, progressRow: true) == with)
            #expect(without.height == with.height - NowPlayingIsland.progressRowHeight, "width \(w)")
            let buttonsTop = without.height - 26 - without.button / 2
            // Beside, the title is two lines from 15 pt (about 33 pt); stacked, it follows the artwork 7 pt down.
            let above = without.stacked ? 12 + without.cover + 7 + 33 : max(12 + without.cover, 15 + 33)
            #expect(buttonsTop >= above + 4, "width \(w)")
            #expect(buttonsTop <= above + 12, "width \(w): a gap again")
        }
    }

    /// Ady on Discord, 30 Nov 2026: at a sidebar showing three favorites a row (a card 157–211 pt wide) the open
    /// card put the artwork above the title. Down to 160 pt it stays on the left with the title beside it, and the
    /// title keeps at least 60 pt: Picture in Picture goes under close, which ends 8 pt from the right.
    @Test func artworkStaysBesideTheTitleAtThreeFavoritesARow() {
        for w in stride(from: 160.0, through: 219, by: 1) {
            let l = NowPlayingIsland.openLayout(width: w)
            #expect(!l.stacked && l.cover == 40 && l.pipUnderClose, "width \(w)")
            #expect(l.textLeading == 12 + 40 + 10)
            let titleRoom = (w - 8 - 24 - 4) - l.textLeading
            #expect(titleRoom >= 60, "width \(w)")
            // The artwork's bottom stays above the progress bar.
            #expect(12 + l.cover < l.scrubberTop)
            #expect(l.height - 26 - l.button / 2 > l.scrubberTop + 20 + 12)
        }
        #expect(NowPlayingIsland.openLayout(width: 159).stacked)
    }

    @Test func titleFallsBackToTheTab() {
        #expect(NowPlayingIsland.title(NowPlayingMedia(title: "Slow Tides"), tabTitle: "Music") == "Slow Tides")
        #expect(NowPlayingIsland.title(NowPlayingMedia(), tabTitle: "Music") == "Music")
        #expect(NowPlayingIsland.title(nil, tabTitle: "Music") == "Music")
    }

    /// Bandcamp's tab says "▶︎ Minecraft - Volume Alpha | C418" while it plays and sets no media session: the
    /// island's line leaves the mark out. Only at the start; a title that is nothing but the mark keeps it.
    @Test func titleLeavesOutASitesPlayingMark() {
        #expect(NowPlayingIsland.title(nil, tabTitle: "▶\u{FE0E} Minecraft - Volume Alpha | C418") == "Minecraft - Volume Alpha | C418")
        #expect(NowPlayingIsland.title(nil, tabTitle: "▶️ Song") == "Song")
        #expect(NowPlayingIsland.title(nil, tabTitle: "🔊 Radio") == "Radio")
        #expect(NowPlayingIsland.title(nil, tabTitle: "♫\u{A0}Mix") == "Mix")
        #expect(NowPlayingIsland.title(nil, tabTitle: "Side A ▶ Side B") == "Side A ▶ Side B")
        #expect(NowPlayingIsland.title(nil, tabTitle: "▶") == "▶")
        #expect(NowPlayingIsland.title(NowPlayingMedia(title: "▶ Intro"), tabTitle: "x") == "▶ Intro")
    }

    // MARK: Clicks (#1657)

    /// A click on the open island's artist went past it and selected the tab row behind the island; the title beside it
    /// went back to the playing tab. The artist goes back to the tab as the title does, and so does the resting line
    /// that holds both. A click on anything else of the card stays on it and does nothing; only a control takes its own.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1657"))
    func everyClickOnTheIslandStaysOnIt() {
        #expect(NowPlayingIsland.click(on: .artist) == .backToTab)
        #expect(NowPlayingIsland.click(on: .title) == .backToTab)
        #expect(NowPlayingIsland.click(on: .line) == .backToTab)
        #expect(NowPlayingIsland.click(on: .control) == .control)
        #expect(NowPlayingIsland.click(on: .background) == .nothing)
        let words = NowPlayingIsland.Part.allCases.filter { NowPlayingIsland.click(on: $0) == .backToTab }
        #expect(words == [.title, .artist, .line], "the words go back to the tab, all of them")
    }

    // MARK: A call (#1054)

    /// Open, the microphone and camera stand where the transport stood, half a pitch either side of its middle
    /// and inside the room between the tab's icon and the card's right edge at every width.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1054"))
    func callButtonsTakeTheTransportsPlace() {
        let wide = NowPlayingIsland.openLayout(width: 252)
        let c = NowPlayingIsland.callCentres(wide)
        #expect(c.microphone == 102)
        #expect(c.camera == 150)
        for w in stride(from: 120.0, through: 400, by: 10) {
            let l = NowPlayingIsland.openLayout(width: w)
            let c = NowPlayingIsland.callCentres(l)
            #expect(c.camera - c.microphone == l.pitch)
            #expect((c.microphone + c.camera) / 2 == l.transportCentre)
            let left: Double = 10 + (l.showsBack ? 28 + 6 : 0)
            #expect(c.microphone - l.button / 2 >= left)
            #expect(c.camera + l.button / 2 <= w - 10)
        }
    }

    /// At rest the camera takes the play button's place 6 pt in from the right, the microphone 24 pt left of it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1054"))
    func restingCallButtonsTakeTheEndsPlace() {
        let c = NowPlayingIsland.restCallCentres(width: 236)
        #expect(c.camera == 236 - 17)
        #expect(c.microphone == 236 - 41)
        #expect(c.camera - c.microphone >= NowPlayingIsland.restCallButton)
    }

    // MARK: Which element plays

    /// `NowPlayingMedia.choose` run on `list`, as the page's scripts run it.
    private func chosen(_ list: [[String: Any]]) throws -> Int {
        let context = try #require(JSContext())
        context.exceptionHandler = { _, error in Issue.record("script threw: \(error?.toString() ?? "?")") }
        let json = try #require(String(data: JSONSerialization.data(withJSONObject: list), encoding: .utf8))
        return Int(try #require(context.evaluateScript("(\(NowPlayingMedia.choose))(\(json))")).toInt32())
    }

    private func element(paused: Bool = false, ended: Bool = false, muted: Bool = false, volume: Double = 1,
                         at time: Double = 0) -> [String: Any] {
        ["paused": paused || ended, "ended": ended, "muted": muted, "volume": volume, "currentTime": time]
    }

    /// Spotify in Safari's engine: the page holds a muted 7 s clip that loops and plays, and the track plays from an
    /// element never added to the page. The player reads the one you hear, not the clip, whose clock went 0 to 7 s
    /// over and over (seen in Web Inspector on Cra 0.1.69).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1448"))
    func theElementYouHearComesBeforeAMutedOneThatPlays() throws {
        let clip = element(muted: true, at: 3), track = element(at: 61)
        #expect(try chosen([clip, track]) == 1)
        #expect(try chosen([element(volume: 0, at: 3), track]) == 1, "a volume of 0 is as silent as muted")
    }

    /// Paused from the card, Spotify's track stays the one read. Its muted clip has played too: in sight it loops on,
    /// out of sight WebKit pauses it, and it comes first in the list. Either way the card showed the clip's 7 s clock
    /// again, and its bar moved the clip.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1448"))
    func aPausedTrackYouHeardComesBeforeAMutedClip() throws {
        let track = element(paused: true, at: 61)
        #expect(try chosen([element(muted: true, at: 3), track]) == 1, "the clip loops on in sight")
        #expect(try chosen([element(paused: true, muted: true, at: 3), track]) == 1, "WebKit paused the clip out of sight")
        #expect(try chosen([element(muted: true, at: 3), element(paused: true)]) == 0, "a track never played is no track heard")
    }

    /// One video ended and another plays, muted: the one that plays is read, as before, not the ended one, whose
    /// clock is over and whose seeks would move it (Greptile, on #1450).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1448"))
    func anEndedElementYouHeardIsNotATrackHeard() throws {
        #expect(try chosen([element(ended: true, at: 120), element(muted: true, at: 4)]) == 1)
        #expect(try chosen([element(ended: true, at: 120), element(paused: true, at: 61)]) == 1, "a paused one still comes first")
    }

    /// With nothing to hear, the first that plays, else the first that played, else the first: as before.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1448"))
    func withNothingToHearTheRuleIsAsBefore() throws {
        #expect(try chosen([element(paused: true), element(muted: true), element(muted: true)]) == 1)
        #expect(try chosen([element(paused: true), element(paused: true, at: 12)]) == 1)
        #expect(try chosen([element(paused: true), element(paused: true)]) == 0)
        #expect(try chosen([]) == -1)
    }

    /// The whole script on a page like Spotify's in Safari's engine: the muted looping clip in the document, the track
    /// outside it as `window.__cra.outside()` gives it. The player reads the track's time and length, not the clip's.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1448"))
    func theScriptReadsTheTrackPlayingOutsideTheDocument() throws {
        let context = try #require(JSContext())
        context.exceptionHandler = { _, error in Issue.record("script threw: \(error?.toString() ?? "?")") }
        context.evaluateScript("""
        var window = this;
        var navigator = { mediaSession: { metadata: { title: 'Dirty Harry', artist: 'Gorillaz', album: '', artwork: [] } } };
        var clip = { paused: false, ended: false, muted: true, volume: 1, currentTime: 3.2, duration: 7.05, playbackRate: 1 };
        var document = { querySelectorAll: () => [clip], querySelector: () => null };
        var track = { paused: false, ended: false, muted: false, volume: 1, currentTime: 61, duration: 166.5, playbackRate: 1 };
        window.__cra = { outside: () => [track] };
        """)
        let json = try #require(context.evaluateScript(NowPlayingMedia.script)?.toString())
        let m = try #require(NowPlayingMedia.parse(json))
        #expect(m.title == "Dirty Harry")
        #expect(m.position == 61)
        #expect(m.duration == 166.5)
        #expect(!m.paused)

        // Paused from the card, with the tab out of sight, where WebKit has paused the clip as well.
        context.evaluateScript("track.paused = true; clip.paused = true;")
        let pausedJSON = try #require(context.evaluateScript(NowPlayingMedia.script)?.toString())
        let paused = try #require(NowPlayingMedia.parse(pausedJSON))
        #expect(paused.position == 61 && paused.duration == 166.5 && paused.paused, "the track, not the clip, once paused")
    }
}
