import Foundation

// When a tab left alone goes to the Archive, one set of rules for the Mac and the iPhone. A file of its own that needs
// only Foundation: scripts/test-mobile-popup.sh compiles it beside MobileTabs.swift.

/// Arc offers 12 hours to 30 days; 90 and 180 days are Cra's (#278).
public enum AutoArchiveThreshold: String, Codable, CaseIterable, Identifiable, Sendable {
    case twelveHours, twentyFourHours, sevenDays, thirtyDays, ninetyDays, oneHundredEightyDays
    public var id: String { rawValue }
    public var seconds: TimeInterval {
        switch self {
        case .twelveHours: return 12 * 3600
        case .twentyFourHours: return 24 * 3600
        case .sevenDays: return 7 * 86400
        case .thirtyDays: return 30 * 86400
        case .ninetyDays: return 90 * 86400
        case .oneHundredEightyDays: return 180 * 86400
        }
    }
    public var label: String {
        switch self {
        case .twelveHours: return L10n.tr("12 hours")
        case .twentyFourHours: return L10n.tr("24 hours")
        case .sevenDays: return L10n.tr("7 days")
        case .thirtyDays: return L10n.tr("30 days")
        case .ninetyDays: return L10n.tr("90 days")
        case .oneHundredEightyDays: return L10n.tr("180 days")
        }
    }

    /// Cra 0.1.36 and older know Arc's four and set the whole settings.json aside as corrupt on
    /// any other value, so a longer one is saved as 30 days with `AppSettings.autoArchiveDays`
    /// beside it, which they ignore. A value from a newer Cra loads as the longest one this Cra
    /// knows: a threshold only ever archives later than asked, never sooner.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? Self.allCases.last!
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(longerThanArc ? Self.thirtyDays.rawValue : rawValue)
    }

    var longerThanArc: Bool { seconds > Self.thirtyDays.seconds }
    var days: Int { Int(seconds / 86400) }

    /// The shortest threshold that archives no sooner than `days`.
    init(days: Int) {
        self = Self.allCases.first { $0.seconds >= TimeInterval(days) * 86400 } ?? Self.allCases.last!
    }
}

/// A profile's "Archive tabs after" (Settings ▸ Profiles) and the iPhone's Archive Inactive Tabs: a timer, or never.
public enum AutoArchiveChoice: Equatable, Hashable, Sendable, Codable {
    case after(AutoArchiveThreshold)
    case never

    /// As AppSettings.profileAutoArchive holds it: "never" or the threshold's name.
    var stored: String {
        switch self {
        case .never: "never"
        case .after(let t): t.rawValue
        }
    }

    /// A name from a newer Cra is the longest timer this one knows: never sooner than asked.
    init(stored: String) {
        self = stored == "never" ? .never : .after(AutoArchiveThreshold(rawValue: stored) ?? AutoArchiveThreshold.allCases.last!)
    }

    /// Every choice, in the menus' order.
    public static let all: [AutoArchiveChoice] = AutoArchiveThreshold.allCases.map { .after($0) } + [.never]

    public init(from decoder: Decoder) throws {
        self.init(stored: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(stored)
    }
}

/// Which Today tabs the archive clock takes (Arc: ArchiveState+AutoArchive, autoArchiveTimeThreshold),
/// each space by its profile's timer (#693), and which of the iPhone's (`MobileTabsDocument.archiveStale`).
public enum AutoArchive {
    public struct Tab: Equatable, Sendable {
        public var id: UUID
        /// When it was last shown, or made if never.
        public var lastActive: Date

        public init(id: UUID, lastActive: Date) {
            self.id = id
            self.lastActive = lastActive
        }
    }

    /// The tabs idle longer than `choice`'s timer, in order; a tab selected in a window stays.
    public static func due(_ tabs: [Tab], selected: Set<UUID>, choice: AutoArchiveChoice, now: Date) -> [UUID] {
        guard case .after(let threshold) = choice else { return [] }
        let cutoff = now.addingTimeInterval(-threshold.seconds)
        return tabs.filter { !selected.contains($0.id) && $0.lastActive < cutoff }.map(\.id)
    }
}
