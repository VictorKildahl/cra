import CraCore
import Foundation
import Testing

/// The sidebar's card for old tabs, after Dia's "24 tabs haven't been touched in a while": when it shows in a Space, what
/// its answers keep, and Settings ▸ Profiles ▸ "Ask to clean up tabs".
struct OldTabsCardTests {
    static let space = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
    static let other = UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!
    static let work = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    static let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    static let day: TimeInterval = 86400

    /// `count` Today tabs, each last looked at `idle` seconds ago.
    static func tabs(_ count: Int, idle: TimeInterval) -> [AutoArchive.Tab] {
        (0..<count).map { _ in AutoArchive.Tab(id: UUID(), lastActive: now.addingTimeInterval(-idle)) }
    }

    /// A card for a Space whose row someone turned on: a profile starts at Never (CleanUpTabsAsk.standard), so every test
    /// of what the card shows names the row it asks with.
    static func card(_ today: [AutoArchive.Tab], empty: Set<UUID> = [], selected: Set<UUID> = [],
                     archive: AutoArchiveChoice = .after(.thirtyDays), ask: CleanUpTabsAsk = .onceAWeek,
                     answered: OldTabsCard.Answered? = nil, now: Date = now) -> OldTabsCard.Card? {
        OldTabsCard.card(spaceID: space, today: today, isEmpty: empty.contains, selected: selected, archive: archive, ask: ask,
                         answered: answered, now: now)
    }

    @Test(arguments: [
        (AutoArchiveChoice.after(.twelveHours), false), (.after(.twentyFourHours), false), (.after(.sevenDays), true),
        (.after(.thirtyDays), true), (.after(.ninetyDays), true), (.after(.oneHundredEightyDays), true), (.never, true),
    ])
    func onlyWhereTheArchiveWaitsAWeekOrLonger(archive: AutoArchiveChoice, shows: Bool) {
        // At 12 or 24 hours the archive takes a day-old tab itself, so the card would do its work twice.
        #expect(OldTabsCard.applies(to: archive) == shows)
        #expect((Self.card(Self.tabs(12, idle: 2 * Self.day), archive: archive) != nil) == shows)
    }

    @Test func tenTabsNotLookedAtForADay() throws {
        #expect(Self.card(Self.tabs(9, idle: 2 * Self.day)) == nil, "nine old tabs are not enough")
        let ten = Self.tabs(10, idle: Self.day + 1)
        let card = try #require(Self.card(ten))
        #expect(card.tabs == ten.map(\.id), "it counts them in the sidebar's order")
        #expect(card.title == "10 tabs haven’t been touched in a while")
        #expect(!card.offersDontAskAgain, "a first card has no Don't Ask Again")
        // A tab looked at less than a day ago is not old, and one selected in a window is being looked at.
        let fresh = Self.tabs(10, idle: Self.day - 60)
        #expect(Self.card(Self.tabs(9, idle: 2 * Self.day) + fresh) == nil)
        #expect(Self.card(ten, selected: [ten[0].id]) == nil, "the tab a window shows does not count")
    }

    /// An empty tab leaves no Archive entry, so the card does not count it, but Clean Up archives it with the rest, as the
    /// archive pass does.
    @Test func anEmptyTabDoesNotCountButCleanUpTakesIt() throws {
        let old = Self.tabs(10, idle: 2 * Self.day)
        let empty = Self.tabs(3, idle: 2 * Self.day)
        let blank = Set(empty.map(\.id))
        #expect(Self.card(Array(old.prefix(9)) + empty, empty: blank) == nil, "nine old tabs and three empty ones are not enough")
        let today = [old[0], empty[0]] + old[1...] + empty[1...]
        let card = try #require(Self.card(today, empty: blank))
        #expect(card.tabs == old.map(\.id), "it counts the ten that are not empty, in the sidebar's order")
        #expect(card.title == "10 tabs haven’t been touched in a while")
        #expect(card.due == today.map(\.id), "Clean Up archives the empty ones too, in the sidebar's order")
    }

    @Test func neverAsksNever() {
        #expect(Self.card(Self.tabs(30, idle: 30 * Self.day), ask: .never) == nil)
        #expect(Self.card(Self.tabs(30, idle: 30 * Self.day), archive: .never, ask: .never) == nil)
    }

    @Test func skipsTodayAndSelectedWhenCardCannotShow() {
        var todayReads = 0
        var selectedReads = 0
        let readToday = { () -> [AutoArchive.Tab] in
            todayReads += 1
            return Self.tabs(12, idle: 2 * Self.day)
        }
        let readSelected = { () -> Set<UUID> in
            selectedReads += 1
            return []
        }
        let recent = OldTabsCard.Answered(at: Self.now.addingTimeInterval(-60), declined: false)
        // Ask is Never.
        #expect(OldTabsCard.card(spaceID: Self.space, today: readToday(), isEmpty: { _ in false },
                                 selected: readSelected(), archive: .never, ask: .never, answered: nil, now: Self.now) == nil)
        // Archive waits less than 7 days.
        #expect(OldTabsCard.card(spaceID: Self.space, today: readToday(), isEmpty: { _ in false },
                                 selected: readSelected(), archive: .after(.twelveHours), ask: .onceAWeek, answered: nil, now: Self.now) == nil)
        // Still within the cooldown after an answer.
        #expect(OldTabsCard.card(spaceID: Self.space, today: readToday(), isEmpty: { _ in false },
                                 selected: readSelected(), archive: .never, ask: .onceAWeek, answered: recent, now: Self.now) == nil)
        #expect(todayReads == 0 && selectedReads == 0)

        // When eligible, both are evaluated and the card returns.
        let card = OldTabsCard.card(spaceID: Self.space, today: readToday(), isEmpty: { _ in false },
                                    selected: readSelected(), archive: .never, ask: .onceAWeek, answered: nil, now: Self.now)
        #expect(card != nil && todayReads == 1 && selectedReads == 1)
    }

    @Test func asksToCleanUpAnyTabsRequiresEnabledRowAndEligibleArchive() {
        var s = AppSettings()
        #expect(!s.asksToCleanUpAnyTabs, "default settings have no enabled profile")

        s.setAskToCleanUpTabs(.never, profileID: nil)
        s.askToCleanUpTabs["bogus"] = CleanUpTabsAsk.onceAWeek.rawValue
        #expect(!s.asksToCleanUpAnyTabs, "never and invalid keys do not enable the card")

        s.setAskToCleanUpTabs(.onceAWeek, profileID: nil)
        #expect(!s.asksToCleanUpAnyTabs, "12-hour default archive cannot show the card")

        s.setAutoArchive(.never, profileID: nil, otherProfiles: [Self.work])
        #expect(s.asksToCleanUpAnyTabs, "default profile with never archive can show the card")

        s.setAskToCleanUpTabs(.never, profileID: nil)
        s.setAskToCleanUpTabs(.onceADay, profileID: Self.work)
        #expect(!s.asksToCleanUpAnyTabs, "work profile still has 12-hour archive")

        s.setAutoArchive(.after(.sevenDays), profileID: Self.work, otherProfiles: [Self.work])
        #expect(s.asksToCleanUpAnyTabs, "work profile with 7-day archive can show the card")
    }

    /// A new profile asks Never (CleanUpTabsAsk.standard), so somebody who keeps their tabs gets no card about them until
    /// they turn the row on: 12 tabs weeks old, with the archive at Never, show none (#2362).
    @Test func aNewProfileShowsNoCardUntilItsRowIsTurnedOn() {
        var s = AppSettings()
        s.setAutoArchive(.never, profileID: Self.work, otherProfiles: [Self.work])
        #expect(CleanUpTabsAsk.standard == .never && s.askToCleanUpTabs(profileID: Self.work) == .never,
                "a profile that never set its row asks never")
        let old = Self.tabs(12, idle: 40 * Self.day)
        #expect(Self.card(old, archive: s.autoArchive(profileID: Self.work), ask: s.askToCleanUpTabs(profileID: Self.work)) == nil,
                "12 tabs nobody looked at for weeks, and no card")
        // The same 12 tabs once someone turns the row on.
        s.setAskToCleanUpTabs(.onceAWeek, profileID: Self.work)
        #expect(Self.card(old, archive: s.autoArchive(profileID: Self.work), ask: s.askToCleanUpTabs(profileID: Self.work)) != nil)
    }

    /// Not Now hides it in its Space for the time of the profile's row; the card that comes back adds Don't Ask Again.
    @Test(arguments: [(CleanUpTabsAsk.onceADay, 1.0), (.onceAWeek, 7.0)])
    func notNowHidesItForTheRowsTime(ask: CleanUpTabsAsk, days: Double) throws {
        let old = Self.tabs(12, idle: 40 * Self.day)
        var s = AppSettings()
        s.answerOldTabsCard(.notNow, spaceID: Self.space, profileID: nil, otherProfiles: [], spaces: [Self.space], now: Self.now)
        let answered = try #require(s.oldTabsCardAnswers[Self.space.uuidString])
        #expect(answered == OldTabsCard.Answered(at: Self.now, declined: true))
        let wait = days * Self.day
        #expect(Self.card(old, ask: ask, answered: answered, now: Self.now.addingTimeInterval(wait - 60)) == nil)
        let back = try #require(Self.card(old, ask: ask, answered: answered, now: Self.now.addingTimeInterval(wait)))
        #expect(back.offersDontAskAgain)
        // Another Space keeps its own card.
        #expect(Self.card(old, ask: ask, answered: s.oldTabsCardAnswers[Self.other.uuidString]) != nil)
    }

    @Test func cleanUpOnceWaitsTooAndKeepsAnEarlierNotNow() throws {
        var s = AppSettings()
        s.setAskToCleanUpTabs(.onceAWeek, profileID: nil)
        s.answerOldTabsCard(.cleanUpOnce, spaceID: Self.space, profileID: nil, otherProfiles: [], spaces: [Self.space], now: Self.now)
        #expect(s.oldTabsCardAnswers[Self.space.uuidString] == OldTabsCard.Answered(at: Self.now, declined: false))
        let later = Self.now.addingTimeInterval(Self.day)
        s.answerOldTabsCard(.notNow, spaceID: Self.space, profileID: nil, otherProfiles: [], spaces: [Self.space], now: later)
        s.answerOldTabsCard(.cleanUpOnce, spaceID: Self.space, profileID: nil, otherProfiles: [], spaces: [Self.space],
                            now: later.addingTimeInterval(8 * Self.day))
        #expect(s.oldTabsCardAnswers[Self.space.uuidString]?.declined == true, "Clean Up Once leaves the earlier Not Now")
        #expect(s.autoArchive(profileID: nil) == .after(.twelveHours) && s.askToCleanUpTabs(profileID: nil) == .onceAWeek,
                "Clean Up Once changes no setting")
    }

    @Test func cleanUpDailySetsTheArchiveTo24HoursForTheSpacesProfile() {
        var s = AppSettings()
        s.setAutoArchive(.after(.thirtyDays), profileID: Self.work, otherProfiles: [Self.work])
        s.answerOldTabsCard(.cleanUpDaily, spaceID: Self.space, profileID: Self.work, otherProfiles: [Self.work],
                            spaces: [Self.space], now: Self.now)
        #expect(s.autoArchive(profileID: Self.work) == .after(.twentyFourHours))
        #expect(s.autoArchive(profileID: nil) == .after(.twelveHours), "another profile keeps its own")
        #expect(!OldTabsCard.applies(to: s.autoArchive(profileID: Self.work)), "the card and its row go with it")
        // From Default, the profiles that followed Default keep the time they had.
        var d = AppSettings()
        d.setAutoArchive(.never, profileID: nil, otherProfiles: [])
        d.answerOldTabsCard(.cleanUpDaily, spaceID: Self.space, profileID: nil, otherProfiles: [Self.work], spaces: [Self.space], now: Self.now)
        #expect(d.autoArchive(profileID: nil) == .after(.twentyFourHours) && d.autoArchive(profileID: Self.work) == .never)
    }

    @Test func dontAskAgainTurnsTheProfilesRowToNever() {
        var s = AppSettings()
        s.setAskToCleanUpTabs(.onceAWeek, profileID: Self.work)
        s.setAskToCleanUpTabs(.onceADay, profileID: nil)
        s.answerOldTabsCard(.dontAskAgain, spaceID: Self.space, profileID: Self.work, otherProfiles: [Self.work],
                            spaces: [Self.space], now: Self.now)
        #expect(s.askToCleanUpTabs(profileID: Self.work) == .never)
        #expect(s.askToCleanUpTabs(profileID: nil) == .onceADay, "another profile keeps its own row")
    }

    @Test func anAnswerForASpaceThatWentIsDropped() {
        var s = AppSettings()
        s.answerOldTabsCard(.notNow, spaceID: Self.other, profileID: nil, otherProfiles: [], spaces: [Self.other, Self.space], now: Self.now)
        s.answerOldTabsCard(.notNow, spaceID: Self.space, profileID: nil, otherProfiles: [], spaces: [Self.space], now: Self.now)
        #expect(Set(s.oldTabsCardAnswers.keys) == [Self.space.uuidString])
    }

    @Test func theRowAndTheAnswersSurviveTheFile() throws {
        var s = AppSettings()
        s.setAskToCleanUpTabs(.onceADay, profileID: Self.work)
        s.answerOldTabsCard(.notNow, spaceID: Self.space, profileID: nil, otherProfiles: [], spaces: [Self.space], now: Self.now)
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let loaded = try d.decode(AppSettings.self, from: e.encode(s))
        #expect(loaded.askToCleanUpTabs(profileID: Self.work) == .onceADay)
        #expect(loaded.oldTabsCardAnswers == s.oldTabsCardAnswers)
        // A choice from a newer Cra asks as a profile never set does, Never; a broken entry leaves the rest of the file alone.
        let json = #"{"askToCleanUpTabs": {"\#(Self.work.uuidString)": "onceAMonth"}, "oldTabsCardAnswers": 3, "autoArchive": "sevenDays"}"#
        let newer = try d.decode(AppSettings.self, from: Data(json.utf8))
        #expect(newer.askToCleanUpTabs(profileID: Self.work) == .never)
        #expect(newer.oldTabsCardAnswers.isEmpty && newer.autoArchive == .sevenDays)
    }

    @Test func neitherSettingGoesIntoAReport() {
        #expect(UsageStats.unreportedSettings.isSuperset(of: ["askToCleanUpTabs", "oldTabsCardAnswers"]))
    }

    /// The buttons sit side by side while both titles fit half the row, the links while each fits its own width;
    /// otherwise each row stands one above the other (#2362). At the sizes the card draws them, the English titles ask
    /// for 107 pt ("Clean Up Once") and 105 ("Clean Up Daily"), and the links for 60 ("Not Now") and 101 ("Don't Ask
    /// Again"). At the snap width of 228 pt (SidebarResize.snapWidth) the card is 212 wide and the button row 192, so the
    /// buttons stack; at the narrowest 164 (SidebarWidth.minimum) the card is 148 and the links stack as well. The row a
    /// 256 pt sidebar leaves, 220, is the widest the buttons stack in; the default 328 leaves 292, where they fit.
    @Test(arguments: [
        // The two buttons, which share the row evenly: the wider title decides for both.
        ([107.0, 105.0], 192.0, 6.0, true, true), ([107.0, 105.0], 128.0, 6.0, true, true),
        ([107.0, 105.0], 220.0, 6.0, true, false), ([107.0, 105.0], 219.0, 6.0, true, true),
        // A shorter pair of titles, as a sidebar one point wider than the row they need: they fit.
        ([60.0, 60.0], 126.0, 6.0, true, false),
        // The two links, each as wide as its own text: 60 and 101 with 8 between them need 169.
        ([60.0, 101.0], 212.0, 8.0, false, false), ([60.0, 101.0], 148.0, 8.0, false, true),
        ([60.0, 101.0], 169.0, 8.0, false, false), ([60.0, 101.0], 168.0, 8.0, false, true),
        // A first card has one link and nothing to stack it with.
        ([60.0], 20.0, 8.0, false, false), ([], 20.0, 8.0, false, false),
    ])
    func aRowStacksWhenItsTextDoesNotFitSideBySide(needs: [Double], width: Double, gap: Double, even: Bool, stacks: Bool) {
        #expect(OldTabsCard.stacks(needs: needs, width: width, gap: gap, even: even) == stacks)
    }

    /// The default 328 pt sidebar (CraMetrics.sidebarDefaultWidth) leaves the card 312 pt and its button row 292, where
    /// both English titles fit their 143 pt half and the two links fit beside each other: the card's scenario reads a
    /// card with both rows side by side at that width (Tests/Scenarios/old-tabs-card.scenario).
    @Test func theDefaultSidebarFitsBothRowsSideBySide() {
        #expect(!OldTabsCard.stacks(needs: [107.0, 105.0], width: 292, gap: 6, even: true))
        #expect(!OldTabsCard.stacks(needs: [60.0, 101.0], width: 312, gap: 8, even: false))
    }

    /// The rule reads the measured text, not an English string, so a row stacks on a sidebar where the English fits
    /// once a translation of the same two titles asks for more.
    @Test func aLongerTranslationStacksWhereEnglishFits() {
        let english = [107.0, 105.0], translated = [138.0, 151.0]
        #expect(!OldTabsCard.stacks(needs: english, width: 240, gap: 6, even: true))
        #expect(OldTabsCard.stacks(needs: translated, width: 240, gap: 6, even: true))
    }

    @Test(arguments: [
        // 24 icons 21 pt apart in 254 pt: as many as leave room for "+14" after them.
        (24, 254.0, 10),
        // All of them when they fit, with no label.
        (10, 254.0, 10), (12, 247.0, 12),
        // A narrow sidebar shows fewer; no room shows none.
        (24, 120.0, 4), (24, 20.0, 0),
    ])
    func iconsFitTheRow(count: Int, width: Double, shown: Int) {
        #expect(OldTabsCard.iconsShown(of: count, width: width, step: 21, gap: 5, moreWidth: 25) == shown)
    }
}
