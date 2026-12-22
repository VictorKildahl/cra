import Foundation
import CoreGraphics

/// What the home page can show besides its search and the mark, each switched on or off by right-clicking the page
/// (HomePageChoices). Victor, 10 Dec 2026: the Default Browser bar and the shortcut tip are always on, not switches, and
/// From Your iPhone is gone.
public enum HomeExtra: String, CaseIterable, Sendable {
    /// "Good afternoon" and the space's name over the mark.
    case greeting
    /// The row of site cards under the search: × on hover hides one, a card can be pinned and dragged into place.
    case sites
    /// After an update, what the release brought, until dismissed.
    case whatsNew

    public var title: String {
        switch self {
        case .greeting: L10n.tr("Greeting")
        case .sites: L10n.tr("Sites")
        case .whatsNew: L10n.tr("What's New")
        }
    }
}

/// The Default Browser bar at the page's foot (after Dia's "Dia works best as your default browser" bar, which Victor
/// picked, 10 Dec 2026): it asks while another browser opens the Mac's links, offers a week's try, and when the week is
/// up asks whether to keep Cra or go back.
public enum HomeDefaultBrowser {
    public static let trialDays = 7

    public enum Bar: Equatable, Sendable {
        case none
        /// Another browser has the links: "Cra works best as your default browser", Try It for a Week, Set Cra as Default.
        case ask
        /// A week's try is up with Cra still the default: keep it, or switch back to `previous` (its name, if known).
        case trialEnded(previous: String?)
    }

    /// Its × (and Switch Back) puts it away for this long; it can't be switched off (Victor, 10 Dec 2026).
    public static let snoozeDays = 7

    /// - Parameter snoozedUntil: when its × (or Switch Back) stops keeping it away.
    public static func bar(isDefault: Bool, snoozedUntil: Date?, trial: DefaultBrowserTrial?, previousName: String?, now: Date) -> Bar {
        if let trial, isDefault {
            let ends = trial.started.addingTimeInterval(TimeInterval(trialDays) * 24 * 60 * 60)
            return now.isAtOrAfter(ends) ? .trialEnded(previous: previousName) : .none
        }
        if isDefault { return .none }
        if let snoozedUntil, !now.isAtOrAfter(snoozedUntil) { return .none }
        return .ask
    }

    /// When a × pressed at `now` lets it ask again.
    public static func snooze(from now: Date) -> Date { now.addingTimeInterval(TimeInterval(snoozeDays) * 24 * 60 * 60) }

    public static let askText = L10n.tr("Cra works best as your default browser")
    public static let tryLabel = L10n.tr("Try It for a Week")
    public static let setLabel = L10n.tr("Set Cra as Default")

    public static func endedText(previous: String?) -> String { L10n.tr("You've had Cra as your default browser for a week") }

    /// The button that goes back to the other browser, by its short name ("Google Chrome" is "Chrome").
    public static func switchBackLabel(previous: String?) -> String {
        var name = previous?.trimmingCharacters(in: .whitespaces) ?? ""
        for maker in ["Google ", L10n.tr("Microsoft ")] where name.hasPrefix(maker) && name.count > maker.count { name.removeFirst(maker.count) }
        if name.hasSuffix(" Browser") && name.count > 8 { name.removeLast(8) }
        return name.isEmpty ? L10n.tr("Switch Back") : L10n.tr("Switch Back to \(name)")
    }

    public static let keepLabel = L10n.tr("Keep Cra")
}

/// The greeting over the mark.
public enum HomeGreeting {
    /// By the hour on the Mac's clock: morning from 5, afternoon from 12, evening from 18, night from 23.
    public static func text(hour: Int) -> String {
        switch hour {
        case 5..<12: L10n.tr("Good morning")
        case 12..<18: L10n.tr("Good afternoon")
        case 18..<23: L10n.tr("Good evening")
        default: L10n.tr("Good night")
        }
    }
}

extension RiseLayout {
    /// Room kept at the page's foot for the space dots and the tip.
    public static let footHeight: CGFloat = 64
    /// Between the extras under the sites.
    public static let extrasGap: CGFloat = 12

    /// Where each extra under the sites goes (its top), one under another from `top`, centred by the caller; nil for
    /// one with no room above `bottom`, and for every one after it, so nothing shows out of order.
    /// The bar's row of buttons: the chip on the left, then the search scopes; the mic and Go on the right.
    public struct ButtonRow: Equatable, Sendable {
        /// How many of the scopes show, from the first.
        public var scopes: Int
        /// The chip as its arrow alone, a round button.
        public var chipCompact: Bool
        public var mic: Bool
        public var goWidth: CGFloat
    }
    public static let buttonInsets: (left: CGFloat, right: CGFloat) = (13.5, 15.5)
    public static let buttonGap: CGFloat = 8
    public static let goMinimum: CGFloat = 99
    public static let compactChip: CGFloat = 32

    /// What fits a bar `barWidth` wide, each button at its own width: everything while there's room; on a narrower bar
    /// the scopes go first (the last first), then Go narrows to its words, then the chip keeps only its arrow, then the
    /// mic goes. Nothing ever overlaps unless even the arrow and Go don't fit.
    /// `goMinimum` and `compactChip` are the defaults' unless the buttons say otherwise (the search bar's DialogButtons: Go
    /// at its own width, the arrow-only chip at its).
    public static func buttonRow(barWidth: CGFloat, chip: CGFloat, scopes: [CGFloat], mic: CGFloat, go: CGFloat,
                                 goMinimum: CGFloat = Self.goMinimum, compactChip: CGFloat = Self.compactChip) -> ButtonRow {
        var row = ButtonRow(scopes: scopes.count, chipCompact: false, mic: true, goWidth: max(goMinimum, go))
        func width(_ r: ButtonRow) -> CGFloat {
            var w = (r.chipCompact ? compactChip : chip) + buttonGap + r.goWidth
            w += scopes.prefix(r.scopes).reduce(0) { $0 + buttonGap + $1 }
            if r.mic { w += mic + buttonGap }
            return w
        }
        let room = barWidth - buttonInsets.left - buttonInsets.right
        while width(row) > room {
            if row.scopes > 0 { row.scopes -= 1 }
            else if row.goWidth > go { row.goWidth = go }
            else if !row.chipCompact { row.chipCompact = true }
            else if row.mic { row.mic = false }
            else { break }
        }
        return row
    }

    public static func stack(heights: [CGFloat], top: CGFloat, bottom: CGFloat, gap: CGFloat = extrasGap) -> [CGFloat?] {
        var y = top
        var full = false
        return heights.map { h in
            guard !full, y + h <= bottom else { full = true; return nil }
            defer { y += h + gap }
            return y
        }
    }
}

/// The shortcut tip at the page's foot.
public enum HomeTips {
    /// Shortcuts worth learning early, as action ids (KeyBindings) and what they do, said after the keys.
    public static let all: [(action: String, text: String)] = [
        // Victor's pick, 10 Dec 2026: the sidebar first; split view, recent tab, capture and meetings left out.
        ("toggleSidebar", L10n.key("hides the sidebar")),
        ("newLittleWindow", L10n.key("opens a Little Window")),
        ("reopenClosedTab", L10n.key("brings back the tab you closed")),
        ("copyURL", L10n.key("copies the page's link")),
        ("nextSpace", L10n.key("goes to the next space")),
        ("pinTab", L10n.key("pins a tab")),
        ("pasteAndGo", L10n.key("opens the link you copied")),
        ("pictureInPicture", L10n.key("floats the video over every window")),
    ]

    /// The tip for the `count`th time the page showed, among those whose action has a shortcut (`keys` gives it).
    /// `keys` gives an action's shortcut in whatever form the page shows it (its key caps), nil for one without.
    public static func tip<Keys>(_ count: Int, catalog: L10nCatalog = L10n.catalog, keys: (String) -> Keys?) -> (keys: Keys, text: String)? {
        let usable = all.compactMap { t in keys(t.action).map { (keys: $0, text: t.text) } }
        guard !usable.isEmpty else { return nil }
        let selected = usable[((count % usable.count) + usable.count) % usable.count]
        return (selected.keys, catalog.lookup(selected.text))
    }
}

/// The site cards with some pinned.
public enum HomeSites {
    /// The pinned sites first, in the order they were pinned, then the most visited not already there or hidden, to
    /// `limit` in all.
    /// `order` is the row as it was last dragged into place (hosts): those cards keep their places, in that order, ahead
    /// of the rest, which follow as above; a host in it that's no longer a candidate is passed over.
    public static func arrange(top: [FrequentSites.Site], pinned: [FrequentSites.Site], hidden: [String],
                               order: [String] = [], limit: Int = FrequentSites.limit) -> [FrequentSites.Site] {
        let shownPins = pinned.filter { !hidden.contains($0.host) }
        let pinnedHosts = Set(shownPins.map(\.host))
        let candidates = shownPins + top.filter { !pinnedHosts.contains($0.host) && !hidden.contains($0.host) }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let sorted = candidates.enumerated().sorted {
            (rank[$0.element.host] ?? Int.max, $0.offset) < (rank[$1.element.host] ?? Int.max, $1.offset)
        }
        return Array(sorted.map(\.element).prefix(limit))
    }

    /// The row the page shows (Victor, 11 Dec 2026): only the sites added (Add Website…, a card's Edit…), never filled up
    /// from the most visited, so nothing shows until one is added. Those dragged into place (`order`) keep their places;
    /// RiseLayout.siteFrames centres however many there are.
    public static func row(added: [FrequentSites.Site], order: [String] = [], limit: Int = FrequentSites.limit) -> [FrequentSites.Site] {
        arrange(top: [], pinned: added, hidden: [], order: order, limit: limit)
    }

    /// A card's Edit…: `old` becomes `new` where it was in `row` (the hosts on screen, left to right), pinned in
    /// `old`'s place among the pins (or added to them). When the host changed, `old`'s host is hidden so its visits
    /// don't bring it back, and `new`'s is shown again if it was hidden.
    public static func edit(_ old: FrequentSites.Site, to new: FrequentSites.Site, row: [String], pinned: [FrequentSites.Site],
                            hidden: [String]) -> (pinned: [FrequentSites.Site], order: [String], hidden: [String]) {
        var pins = pinned.filter { $0.host != new.host || $0.host == old.host }
        if let i = pins.firstIndex(where: { $0.host == old.host }) { pins[i] = new } else { pins.append(new) }
        var order: [String] = []
        for h in row.map({ $0 == old.host ? new.host : $0 }) where !order.contains(h) { order.append(h) }
        var hide = hidden.filter { $0 != new.host }
        if old.host != new.host, !hide.contains(old.host) { hide.append(old.host) }
        return (pins, order, hide)
    }

    /// A card's Remove: unpinned and hidden, so neither the pin nor its visits bring it back (Show Removed Sites does).
    public static func remove(_ site: FrequentSites.Site, pinned: [FrequentSites.Site], hidden: [String])
        -> (pinned: [FrequentSites.Site], hidden: [String]) {
        (pinned.filter { $0.host != site.host }, hidden.contains(site.host) ? hidden : hidden + [site.host])
    }

    /// Move Left (-1) and Move Right (+1): the row's hosts with `host` a place over; nil at the row's end.
    public static func move(_ host: String, by step: Int, in row: [String]) -> [String]? {
        guard let i = row.firstIndex(of: host), row.indices.contains(i + step) else { return nil }
        return moving(row, from: i, to: i + step)
    }

    /// The row with the card at `from` moved to `to` (both clamped into the row).
    public static func moving<T>(_ row: [T], from: Int, to: Int) -> [T] {
        guard row.indices.contains(from) else { return row }
        var r = row
        let item = r.remove(at: from)
        r.insert(item, at: min(max(0, to), r.count))
        return r
    }

    /// Where a card dragged with its middle at `x` lands: the slot (of `slots`, the row's frames left to right) whose
    /// middle is nearest.
    public static func dropIndex(x: CGFloat, slots: [CGRect]) -> Int {
        guard !slots.isEmpty else { return 0 }
        return slots.indices.min { abs(slots[$0].midX - x) < abs(slots[$1].midX - x) } ?? 0
    }
}

/// What's New on the home page after an update (Victor, 10 Dec 2026, his pick of five): one quiet line under the search
/// (or the sites), the version, then See What's New in the space's colour, and a ×.
public enum HomeWhatsNew {
    /// What the line says for `version`.
    public static func text(version: String) -> String { L10n.tr("Cra \(version) is here") }

    /// The link that opens the release notes.
    public static let seeLabel = L10n.tr("See What's New")

    /// The version whose line shows: the one Cra just updated to, else the last one noted (HomePageChoices.noteUpdate),
    /// until it's dismissed; nil for none.
    public static func version(updatedTo: String?, choices: HomePageChoices) -> String? {
        guard let v = [updatedTo, choices.whatsNewVersion].compactMap({ $0 }).first(where: { !$0.isEmpty }),
              v != choices.whatsNewDismissed else { return nil }
        return v
    }
}
