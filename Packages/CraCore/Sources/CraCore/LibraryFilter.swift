import Foundation

/// Arc's Filter on Library ▸ Archived Tabs and Downloads (Arc 1.172.1, 8 Nov 2026): a panel in place
/// of the search with chips. Archived Tabs: "How was the tab closed?" Auto-Closed / Manually Closed,
/// "Where was the tab?" Little Arc and each space. Downloads: "Profiles". Chips in one group widen
/// the match within it (either picked passes); groups narrow each other; nothing picked shows all.
/// "How was the tab closed?" is one choice in Arc: a reason picked takes the other's place (#2320).
public struct ArchiveFilter: Equatable, Sendable {
    public enum Closed: Hashable, Sendable { case auto, manual }
    public enum Place: Hashable, Sendable { case littleWindow, space(UUID) }

    public var closed: Set<Closed> = []
    public var places: Set<Place> = []
    public init() {}

    public var isEmpty: Bool { closed.isEmpty && places.isEmpty }

    /// A click on a "How was the tab closed?" chip: Arc's replace each other, leaving "Where was the tab?" as it was
    /// (giladgd's Arc recording, #2320); the picked one clicked again lets go of it.
    public mutating func pick(_ how: Closed) { closed = closed == [how] ? [] : [how] }

    /// A click on a "Where was the tab?" chip: on or off beside the others.
    public mutating func toggle(_ place: Place) {
        if places.contains(place) { places.remove(place) } else { places.insert(place) }
    }

    public func shows(_ e: ArchivedItem) -> Bool {
        if !closed.isEmpty {
            // Arc's Auto-Closed is the archiving timer; a Clear or a deleted space counts as by hand.
            let how: Closed = e.reason == .auto ? .auto : .manual
            guard closed.contains(how) else { return false }
        }
        if !places.isEmpty {
            let place: Place? = e.fromLittleWindow == true ? .littleWindow : e.sourceSpaceID.map { .space($0) }
            guard let place, places.contains(place) else { return false }
        }
        return true
    }
}

public struct DownloadFilter: Equatable, Sendable {
    /// Picked profile ids ("" is the default profile).
    public var profiles: Set<String> = []
    public init() {}
    public var isEmpty: Bool { profiles.isEmpty }
    public func shows(profile: String?) -> Bool { profiles.isEmpty || profiles.contains(profile ?? "") }
}

/// Keeps the English controls' widths and leaves room beside longer localized labels.
public enum LibraryFilterButton {
    case filter, done

    public func width(labelWidth: CGFloat, availableWidth: CGFloat) -> CGFloat {
        let minimum: CGFloat = self == .filter ? 73 : 59
        let insets: CGFloat = self == .filter ? 39 : 24
        let maximum = min(120, max(0, floor(availableWidth / 2)))
        return min(maximum, max(minimum, ceil(labelWidth) + insets))
    }
}
