import Foundation

/// The app icon as one mark on one background (GitHub #1399): Settings ▸ Icon picks each on its own, and every mark
/// goes with every background. The pair is stored as a single icon id (the user defaults key "appIcon"), which is
/// also the name of the icon's picture and of its bundle in the app (resources/app-icons/<id>.png, <id>.prefPane),
/// so an id that shipped never changes: the five icons that came before the split keep the ids they had, and every
/// other pair is "<mark>-<background>". scripts/make-layered-app-icons.py builds the icons from the same ids.
public enum AppIconComposition {
    public struct Part: Identifiable, Equatable, Sendable {
        public let id: String
        private let englishName: String

        /// In Cra's language; the tables below hold the English.
        public var name: String { L10n.lookup(englishName) }

        init(id: String, name: String) {
            self.id = id
            englishName = name
        }
    }

    public static let marks: [Part] = [
        Part(id: "segments", name: L10n.key("Segments")),
        Part(id: "original", name: L10n.key("Original")),
        Part(id: "mono", name: L10n.key("Mono")),
        Part(id: "violet", name: L10n.key("Violet")),
    ]

    public static let backgrounds: [Part] = [
        Part(id: autoBackground, name: L10n.key("Auto")),
        Part(id: "sand", name: L10n.key("Sand")),
        Part(id: "silver", name: L10n.key("Silver")),
        Part(id: "midnight", name: L10n.key("Midnight")),
        Part(id: "blue", name: L10n.key("Blue")),
        Part(id: "violet", name: L10n.key("Violet")),
        Part(id: "forest", name: L10n.key("Forest")),
        Part(id: "amber", name: L10n.key("Amber")),
        Part(id: "coral", name: L10n.key("Coral")),
    ]

    /// The background that follows the Mac's appearance: sand while macOS is in Light and midnight in Dark. An icon on
    /// it is stored under its own id ("<mark>-auto") and has no picture or bundle of its own; it shows as one of the
    /// two icons it stands for (shown).
    public static let autoBackground = "auto"
    private static let autoLooks = (light: "sand", dark: "midnight")

    /// The icon the Dock and the preview show for a pick: the pick itself, or for one on the Auto background the same
    /// mark on sand or midnight, by the Mac's appearance.
    public static func shown(_ id: String, systemIsDark: Bool) -> String {
        guard let pair = pairs[id], pair.background == autoBackground else { return id }
        return composedID(Pair(mark: pair.mark, background: systemIsDark ? autoLooks.dark : autoLooks.light))
    }

    /// The two icons an Auto pick's tile shows half of each, light on the left; nil for any other icon.
    public static func halves(of id: String) -> (light: String, dark: String)? {
        guard pairs[id]?.background == autoBackground else { return nil }
        return (shown(id, systemIsDark: false), shown(id, systemIsDark: true))
    }

    /// The background each mark shipped on, which a mark picked from a ready-made icon lands on.
    private static let homes = ["segments": "sand", "original": "silver", "mono": "blue", "violet": "violet"]

    /// The ids icons had before they were composed from two parts, and the pair each one is. They stay what they were:
    /// the id is saved in the user's defaults and names the icon's files.
    private static let shipped = [
        "segments": Pair(mark: "segments", background: "sand"),
        "original": Pair(mark: "original", background: "silver"),
        "midnight": Pair(mark: "segments", background: "midnight"),
        "mono": Pair(mark: "mono", background: "blue"),
        "violet": Pair(mark: "violet", background: "violet"),
    ]

    private struct Pair: Hashable {
        let mark: String
        let background: String
    }

    private static let shippedIDs: [Pair: String] = Dictionary(
        uniqueKeysWithValues: shipped.map { ($0.value, $0.key) })

    private static func composedID(_ pair: Pair) -> String {
        shippedIDs[pair] ?? "\(pair.mark)-\(pair.background)"
    }

    /// Every icon id, a mark's backgrounds together, in the order Settings lists the marks and backgrounds.
    public static let ids: [String] = marks.flatMap { mark in
        backgrounds.map { composedID(Pair(mark: mark.id, background: $0.id)) }
    }

    /// Looked up rather than split at the hyphen, which "segments" and "midnight" don't have.
    private static let pairs: [String: Pair] = Dictionary(
        uniqueKeysWithValues: marks.flatMap { mark in
            backgrounds.map { (composedID(Pair(mark: mark.id, background: $0.id)), Pair(mark: mark.id, background: $0.id)) }
        })

    public static func id(mark: String, background: String) -> String? {
        guard marks.contains(where: { $0.id == mark }), backgrounds.contains(where: { $0.id == background }) else {
            return nil
        }
        return composedID(Pair(mark: mark, background: background))
    }

    /// The mark and background of a composed icon; nil for a ready-made icon (candy, fluted-glass), the user's own
    /// ("custom") or an id that is none of them.
    public static func parts(of id: String) -> (mark: String, background: String)? {
        pairs[id].map { ($0.mark, $0.background) }
    }

    public static func homeBackground(of mark: String) -> String? {
        homes[mark]
    }

    /// The icon to select when a mark is picked: on the background the icon in use has, or on the mark's own when the
    /// icon in use isn't composed, since a ready-made icon has no background to keep.
    public static func picking(mark: String, from current: String) -> String? {
        guard let home = homeBackground(of: mark) else { return nil }
        return id(mark: mark, background: parts(of: current)?.background ?? home)
    }

    /// The icon to select when a background is picked: under the mark of the icon in use, or Segments when the icon in
    /// use isn't composed, the mark Cra ships with.
    public static func picking(background: String, from current: String) -> String? {
        id(mark: parts(of: current)?.mark ?? "segments", background: background)
    }

    /// One tile of Settings ▸ Icon's mark or background row: the icon a click on it selects, which is the picture it
    /// shows, and whether its part is the one in use.
    public struct Tile: Equatable, Sendable {
        public let part: Part
        public let id: String
        public let selected: Bool
    }

    /// The mark row: each mark on the background in use, the one in use selected. With a ready-made icon or the user's
    /// own nothing is selected and each mark shows on its own background, what a click on it picks.
    public static func markTiles(current: String) -> [Tile] {
        let inUse = parts(of: current)
        return marks.compactMap { mark in
            picking(mark: mark.id, from: current).map { Tile(part: mark, id: $0, selected: inUse?.mark == mark.id) }
        }
    }

    /// The background row: the mark in use on each background, the one in use selected; Segments on each when the icon
    /// in use isn't composed.
    public static func backgroundTiles(current: String) -> [Tile] {
        let inUse = parts(of: current)
        return backgrounds.compactMap { background in
            picking(background: background.id, from: current)
                .map { Tile(part: background, id: $0, selected: inUse?.background == background.id) }
        }
    }

    /// The five icons that shipped keep their names (Midnight was always the background's name, though its mark is
    /// Segments); the rest are named by their two parts.
    public static func name(of id: String) -> String? {
        guard let pair = pairs[id],
              let mark = marks.first(where: { $0.id == pair.mark }),
              let background = backgrounds.first(where: { $0.id == pair.background }) else { return nil }
        if shipped[id] != nil { return id == "midnight" ? background.name : mark.name }
        return L10n.tr("\(mark.name) on \(background.name)")
    }
}
