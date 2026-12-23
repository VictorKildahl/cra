import CoreGraphics
import Foundation

/// Settings ▸ Profiles ▸ "Ask to clean up tabs", one per profile under Archive tabs after: how long Not Now hides the
/// sidebar's card for old tabs (OldTabsCard) in a Space, or Never for no card.
public enum CleanUpTabsAsk: String, CaseIterable, Identifiable, Sendable {
    case onceADay, onceAWeek, never

    public var id: String { rawValue }

    /// What a profile asks until someone turns the row on: Never, so somebody who chose to keep their tabs gets no
    /// card about them without asking for one (#2362).
    public static let standard: CleanUpTabsAsk = .never

    public var label: String {
        switch self {
        case .onceADay: L10n.tr("Once a day")
        case .onceAWeek: L10n.tr("Once a week")
        case .never: L10n.tr("Never")
        }
    }

    /// How long Not Now hides the card in its Space; nil, no card at all.
    public var wait: TimeInterval? {
        switch self {
        case .onceADay: 86400
        case .onceAWeek: 7 * 86400
        case .never: nil
        }
    }
}

public extension AppSettings {
    /// A profile that never set its row asks never, so it shows no card; a name from a newer Cra reads as Never too.
    func askToCleanUpTabs(profileID: UUID?) -> CleanUpTabsAsk {
        askToCleanUpTabs[DownloadLocation.key(profileID: profileID)].flatMap(CleanUpTabsAsk.init(rawValue:)) ?? .standard
    }

    mutating func setAskToCleanUpTabs(_ ask: CleanUpTabsAsk, profileID: UUID?) {
        askToCleanUpTabs[DownloadLocation.key(profileID: profileID)] = ask.rawValue
    }

    /// Whether any profile can show the card for old tabs: its row is on and its archive waits a week or longer.
    var asksToCleanUpAnyTabs: Bool {
        let defaultKey = DownloadLocation.key(profileID: nil)
        return askToCleanUpTabs.contains { key, value in
            guard CleanUpTabsAsk(rawValue: value)?.wait != nil else { return false }
            let profileID = key == defaultKey ? nil : UUID(uuidString: key)
            guard profileID != nil || key == defaultKey else { return false }
            return OldTabsCard.applies(to: autoArchive(profileID: profileID))
        }
    }

    /// The card's answer in `spaceID`, a Space on `profileID`. Not Now (or the ✕) and Clean Up Once start the profile's
    /// wait in that Space, so the card asks no more often than its row says; Not Now also marks the Space, so the card that
    /// comes back offers Don't Ask Again, as Dia 1.62's does after one earlier decline. Clean Up Daily sets the profile's
    /// Archive tabs after to 24 hours, the existing setting (no new switch), where the card does not show; Don't Ask Again
    /// sets its row to Never. A Space not in `spaces` any more loses its entry.
    mutating func answerOldTabsCard(_ answer: OldTabsCard.Answer, spaceID: UUID, profileID: UUID?, otherProfiles: [UUID],
                                    spaces: Set<UUID>, now: Date) {
        let key = spaceID.uuidString
        switch answer {
        case .notNow:
            oldTabsCardAnswers[key] = OldTabsCard.Answered(at: now, declined: true)
        case .cleanUpOnce:
            oldTabsCardAnswers[key] = OldTabsCard.Answered(at: now, declined: oldTabsCardAnswers[key]?.declined ?? false)
        case .cleanUpDaily:
            setAutoArchive(.after(.twentyFourHours), profileID: profileID, otherProfiles: otherProfiles)
        case .dontAskAgain:
            setAskToCleanUpTabs(.never, profileID: profileID)
        }
        oldTabsCardAnswers = oldTabsCardAnswers.filter { UUID(uuidString: $0.key).map(spaces.contains) ?? false }
    }
}

/// The card at the bottom of the sidebar that offers to archive Today tabs nobody looked at for a day, after Dia's "24
/// tabs haven't been touched in a while". Cra already archives Today tabs by itself, after 12 hours by default, so the
/// card only shows where that archive waits a week or longer, or never: there it counts the tabs Clean Up Daily would
/// hand to the archive, all but the empty ones. It counts the Space the window shows, and only that one.
public enum OldTabsCard {
    /// The card shows from this many Today tabs not looked at for `idle`.
    public static let minimumTabs = 10
    public static let idle: AutoArchiveThreshold = .twentyFourHours

    /// Whether a profile's Archive tabs after leaves the card anything to do, and so whether its Settings row shows: 7 days
    /// or longer, or Never. At 12 or 24 hours the archive takes a day-old tab first.
    public static func applies(to archive: AutoArchiveChoice) -> Bool {
        guard case .after(let threshold) = archive else { return true }
        return threshold.seconds >= AutoArchiveThreshold.sevenDays.seconds
    }

    /// One Space's last answer, kept in settings.json by the Space's id.
    public struct Answered: Codable, Equatable, Sendable {
        /// When Not Now, the ✕ or Clean Up Once answered the card: it waits the profile's time from then.
        public var at: Date
        /// Not Now or the ✕ answered it at least once.
        public var declined: Bool

        public init(at: Date, declined: Bool) {
            self.at = at
            self.declined = declined
        }
    }

    public enum Answer: String, CaseIterable, Sendable {
        /// Not Now, and the ✕, which does the same.
        case notNow
        case cleanUpOnce
        case cleanUpDaily
        case dontAskAgain

        /// Clean Up archives the card's tabs now, into the archive Archive tabs after uses.
        public var archives: Bool { self == .cleanUpOnce || self == .cleanUpDaily }
    }

    public struct Card: Equatable, Sendable {
        public var spaceID: UUID
        /// The tabs it counts, in the sidebar's order: its title and its icons. An empty tab does not count.
        public var tabs: [UUID]
        /// What Clean Up archives, in the sidebar's order: the counted tabs and the old empty tabs, as the archive pass
        /// takes both.
        public var due: [UUID]
        /// The card came back after a Not Now in this Space.
        public var offersDontAskAgain: Bool

        public init(spaceID: UUID, tabs: [UUID], due: [UUID], offersDontAskAgain: Bool) {
            self.spaceID = spaceID
            self.tabs = tabs
            self.due = due
            self.offersDontAskAgain = offersDontAskAgain
        }

        /// It shows from 10 tabs, so the count is never one; the plural form is there for a language that counts
        /// differently (resources/l10n/en.lproj/Localizable.stringsdict).
        public var title: String { L10n.plural("%lld tabs haven’t been touched in a while", one: "%lld tab hasn’t been touched in a while", tabs.count) }
        public static var message: String { L10n.tr("Cra can archive them for you. You can always reopen them from the Archive menu.") }
    }

    /// The card for one Space, or nil. `today` and `selected` are asked for only when the card may show; a tab selected
    /// in a window is being looked at, as for the archive pass. An empty tab (`isEmpty`) leaves no Archive entry, so it
    /// does not count, as for the pass's toast; Clean Up archives it with the rest, as the pass does.
    public static func card(spaceID: UUID, today: @autoclosure () -> [AutoArchive.Tab], isEmpty: (UUID) -> Bool,
                            selected: @autoclosure () -> Set<UUID>, archive: AutoArchiveChoice, ask: CleanUpTabsAsk, answered: Answered?,
                            now: Date) -> Card? {
        guard applies(to: archive), let wait = ask.wait else { return nil }
        if let answered, now.timeIntervalSince(answered.at) < wait { return nil }
        let due = AutoArchive.due(today(), selected: selected(), choice: .after(idle), now: now)
        let old = due.filter { !isEmpty($0) }
        guard old.count >= minimumTabs else { return nil }
        return Card(spaceID: spaceID, tabs: old, due: due, offersDontAskAgain: answered?.declined == true)
    }

    /// Whether a row of the card stacks, one item under the other, instead of sitting side by side in `width` with `gap`
    /// between the items. `needs` is what each item asks for: its measured text and the room it keeps either side, never
    /// an English string, so a longer translation stacks where English fits. `even` shares the row evenly between the
    /// items, as the two buttons do, so the widest text decides for both of them; the links each take their own width.
    /// At the snap width of 228 pt (SidebarResize.snapWidth) a button's half of the row is 93 pt and "Clean Up Once" asks
    /// for 107, so the buttons stack from there down to the narrowest sidebar, 164 pt (SidebarWidth.minimum), where the
    /// two links ask for 169 of the card's 148 and stack as well. The buttons sit side by side from a 256 pt sidebar up,
    /// the default 328 pt (SidebarWidth is 164–500) among them (#2362).
    public static func stacks(needs: [Double], width: Double, gap: Double, even: Bool) -> Bool {
        guard needs.count > 1, let widest = needs.max() else { return false }
        let gaps = gap * Double(needs.count - 1)
        return (even ? widest * Double(needs.count) : needs.reduce(0, +)) + gaps > width
    }

    /// The faint fill under a plain button of the card, as a share of white on a dark Space or of the text's ink on a
    /// light one, at rest and under the pointer. Arc draws no such card, so this is Cra's approved mockup rather than a
    /// Design token (docs/design-system.md).
    public static func plainButtonFill(dark: Bool, hovering: Bool) -> CGFloat {
        switch (dark, hovering) {
        case (true, false): 0.13
        case (true, true): 0.19
        case (false, false): 0.08
        case (false, true): 0.13
        }
    }

    /// The corner of a button on the card, from the same mockup.
    public static let buttonCorner: CGFloat = 7

    /// How many of `count` icons a row of `width` shows, each `step` wide with its gap: all when they fit, otherwise as
    /// many as leave room for the "+N" label of `moreWidth` after them.
    public static func iconsShown(of count: Int, width: Double, step: Double, gap: Double, moreWidth: Double) -> Int {
        guard count > 0, step > 0 else { return 0 }
        if Double(count) * step - gap <= width { return count }
        return max(0, min(count, Int(((width - moreWidth) / step).rounded(.down))))
    }
}
