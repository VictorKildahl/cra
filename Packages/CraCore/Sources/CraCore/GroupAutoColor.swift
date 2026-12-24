import Foundation

/// Settings ▸ Max ▸ "Add color to new tab groups", Cra's own, off by default. While Open folders on cards is on, a group
/// gets one of Dia's colors (`GroupColor`) once: when it first holds tabs from two or more sites and has no color of its
/// own. Its pages give the candidates: each tab's toolbar color (`TabData.themeColor`) once read off the page the tab
/// shows, or else its icon's main color (`FavoriteSelectionTint.mainColor`), mapped to the nearest of Dia's colors
/// (`swatch`). With one candidate that is the color; with more, the Mac's Apple Intelligence model picks one of them from
/// the tab titles, and an answer that names none of them, a failure or no answer in time gives the first. A color the
/// person picks replaces it, and tabs that join or leave later change nothing. A group inside a group gets none, so it
/// draws the color around it (`GroupColor.drawn`). Asking the model and saving the color are the app's
/// (GroupAutoColorService).
public enum GroupAutoColor {
    /// The colors a page can give: Dia's 8 but neutral, which is no color.
    public static let choices: [GroupColor] = GroupColor.dias.filter { $0 != .neutral }

    /// Under this OKLCH chroma a color is a grey, a near-white or a near-black: it has no hue to map. A pale pink (0.074)
    /// is rose; Bootstrap's pale alert yellow (0.051) and a blue grey (0.040) are not colors.
    static let minimumChroma = 0.06
    /// Under this OKLCH lightness a color reads as black whatever its hue: a near-black page header with a tint.
    static let minimumLightness = 0.25

    /// The one of Dia's colors an sRGB color maps to, nil for one with no hue. Nearest in OKLCH's hue and chroma with its
    /// lightness aside (Oklab's a–b plane), to the closer of each color's two swatches (a dark and a light menu's): a
    /// page's navy and its sky blue are both blue, and pure blue is blue, though its hue alone lies nearer purple's.
    public static func swatch(for color: RGB) -> GroupColor? {
        let lab = Lab(color)
        guard lab.chroma >= minimumChroma, lab.l >= minimumLightness else { return nil }
        return swatches.min { $0.lab.distance(to: lab) < $1.lab.distance(to: lab) }?.color
    }

    /// The same for a color saved as "#RRGGBB"; nil for one that isn't.
    public static func swatch(hex: String) -> GroupColor? {
        HexColor.components(hex).flatMap { swatch(for: RGB($0.r, $0.g, $0.b)) }
    }

    /// A tab's color: its toolbar's when that has a hue, else its icon's. Most pages are white at the top, and their icon
    /// still carries the site's color. The toolbar's counts only when it was read off the page the tab shows now:
    /// `load` is the load the tab's live page is on, and `toolbarLoad` the load whose reading stored that color; both
    /// are nil for a tab with no live page, which saved its color with the page it shows. A tab keeps its last page's
    /// toolbar color while the next page loads, while a page that loaded behind waits to be on screen, while the
    /// reading of its load runs and after that reading fails, so until then that color can be a site the tab has left.
    /// Its icon is kept per site (`FaviconKey.key(after:goingTo:)`), so it is the site the tab shows, or none while it
    /// has not come in.
    public static func swatch(toolbar: String?, toolbarLoad: Int?, load: Int?, icon: String?) -> GroupColor? {
        (toolbarLoad == load ? toolbar.flatMap(swatch(hex:)) : nil) ?? icon.flatMap(swatch(hex:))
    }

    /// The candidates from the group's tabs' colors in sidebar order (nil for a tab with none): each color once, the one
    /// most tabs give first, and of two that as many give, the one an earlier tab gives.
    public static func candidates(_ tabColors: [GroupColor?]) -> [GroupColor] {
        var count: [GroupColor: Int] = [:]
        var order: [GroupColor] = []
        for color in tabColors.compactMap({ $0 }) {
            if count[color] == nil { order.append(color) }
            count[color, default: 0] += 1
        }
        return order.enumerated().sorted {
            count[$0.element]! != count[$1.element]! ? count[$0.element]! > count[$1.element]! : $0.offset < $1.offset
        }.map(\.element)
    }

    /// Whether `group` can get a color from its pages: a folder at the top of its list, which is a group a person made, a
    /// ⌘-click group or a Tidy Tabs group. A live folder fills itself, and a group inside a group draws the color around it.
    public static func takes(_ group: SidebarItem, item: (UUID) -> SidebarItem?) -> Bool {
        group.isFolder && !group.isLiveFolder && group.parentID.flatMap(item)?.isFolder != true
    }

    /// Whether Cra may write a color from the pages on `group` now: on cards with the switch on, on a group that takes one
    /// and has no color of its own, so a color the person picked, before or while the model thinks, stays. A `shared`
    /// group, whose color goes to the extension that made it (EngineTabGroups), gets none: the extension would take it for
    /// the person's (#2622).
    public static func writes(_ group: SidebarItem, item: (UUID) -> SidebarItem?, cards: Bool, enabled: Bool,
                              shared: Bool = false) -> Bool {
        cards && enabled && !shared && group.groupColor == nil && takes(group, item: item)
    }

    /// The group's sites: the host of each web page in it, "www." dropped, in a split or a group inside it too. A tab with
    /// no page, or an address that is not a web page, has no site.
    public static func sites(of group: SidebarItem, item: (UUID) -> SidebarItem?) -> Set<String> {
        Set(tabs(in: group, item: item).compactMap { t -> String? in
            guard let url = t.tab?.url, ["http", "https"].contains(URL(string: url)?.scheme?.lowercased()) else { return nil }
            let host = TidyTitles.host(url)
            return host.isEmpty ? nil : host
        })
    }

    /// The tabs under `group`, depth first through its splits and the groups inside it, as the sidebar lists them.
    public static func tabs(in group: SidebarItem, item: (UUID) -> SidebarItem?) -> [SidebarItem] {
        var out: [SidebarItem] = []
        func walk(_ it: SidebarItem, depth: Int) {
            guard depth < 64 else { return }
            for id in it.children {
                guard let c = item(id) else { continue }
                if c.isTab { out.append(c) } else if c.isFolder || c.isSplit { walk(c, depth: depth + 1) }
            }
        }
        walk(group, depth: 0)
        return out
    }

    // MARK: The model

    /// At most this many titles go to the model, each cut to `titleLength` characters, well inside its context.
    public static let maximumTitles = 20
    public static let titleLength = 100

    /// One candidate is the color; the model is asked only to choose between two or more.
    public static func asksModel(_ candidates: [GroupColor]) -> Bool { candidates.count >= 2 }

    /// The model's instructions. The titles and the colors come in the prompt, one line each, so a title cannot add an
    /// instruction, and the answer's schema holds only the candidates' names.
    public static let instructions = """
    You pick a color for a group of tabs in a web browser. You get the titles of the tabs in the group and the colors \
    their pages show. Answer with the one color that best fits what the tabs have in common.
    """

    /// What the model gets: the group's tab titles in sidebar order, the name a person gave a tab first, each on one line;
    /// a tab with no page or no title yet gives none. Then the candidates' names.
    public static func prompt(titles: [String], candidates: [GroupColor]) -> String {
        (["Tab titles:"] + titles.map { "- " + $0 } + ["Colors: " + candidates.map(\.rawValue).joined(separator: ", ")])
            .joined(separator: "\n")
    }

    public static func titles(of group: SidebarItem, item: (UUID) -> SidebarItem?) -> [String] {
        let titles = tabs(in: group, item: item).compactMap { t -> String? in
            guard let tab = t.tab, !t.isEmptyTab else { return nil }
            let own = t.title.flatMap { $0.isEmpty ? nil : $0 } ?? tab.savedTitle
            let line = own.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
            return line.isEmpty ? nil : TidyTitles.clip(line, titleLength, bytes: titleLength * 4)
        }
        return Array(titles.prefix(maximumTitles))
    }

    /// The candidate the model's answer names, nil for an answer that names none of them, or no answer.
    public static func usable(_ answer: String?, in candidates: [GroupColor]) -> GroupColor? {
        guard let name = answer?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        return candidates.first { $0.rawValue == name }
    }

    /// The color the group gets: the candidate the model named, else the first, which most of its tabs give; nil with no
    /// candidate, so nothing is written.
    public static func color(answer: String?, candidates: [GroupColor]) -> GroupColor? {
        usable(answer, in: candidates) ?? candidates.first
    }

    // MARK: Once

    /// What Cra keeps in memory between looks at the sidebar: the groups that take a color (`takes`) seen holding tabs from
    /// two or more sites, so each is looked at once, when it first holds them. The first look, after a launch or once
    /// cards, the switch and Apple Intelligence are all on again, only takes note: a group that holds several sites then
    /// is not new. A group with a color of its own then is noted and left alone.
    public struct Watch: Sendable {
        /// nil while the rule cannot act.
        private var seen: Set<UUID>?

        public init() {}

        /// The groups to give a color now.
        public mutating func groupsToLook(_ groups: [SidebarItem], item: (UUID) -> SidebarItem?, cards: Bool, enabled: Bool,
                                          available: Bool) -> [UUID] {
            guard cards, enabled, available else { seen = nil; return [] }
            let first = seen == nil
            var seen = self.seen ?? []
            var look: [UUID] = []
            for group in groups where !seen.contains(group.id) && GroupAutoColor.takes(group, item: item) {
                guard GroupAutoColor.sites(of: group, item: item).count >= 2 else { continue }
                if !first, GroupAutoColor.writes(group, item: item, cards: cards, enabled: enabled) { look.append(group.id) }
                seen.insert(group.id)
            }
            self.seen = seen
            return look
        }
    }

    // MARK: Oklab

    /// A color in Oklab (Björn Ottosson's), from sRGB numbers that may leave 0...1: a Display P3 swatch moved into sRGB
    /// keeps its hue there.
    struct Lab {
        let l, a, b: Double

        init(_ c: RGB) {
            let r = SpaceTheme.linear(c.r), g = SpaceTheme.linear(c.g), bl = SpaceTheme.linear(c.b)
            let lc = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * bl)
            let mc = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * bl)
            let sc = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * bl)
            l = 0.2104542553 * lc + 0.7936177850 * mc - 0.0040720468 * sc
            a = 1.9779984951 * lc - 2.4285922050 * mc + 0.4505937099 * sc
            b = 0.0259040371 * lc + 0.7827717662 * mc - 0.8086757660 * sc
        }

        /// OKLCH's chroma.
        var chroma: Double { (a * a + b * b).squareRoot() }

        /// How far apart two colors' hue and chroma are, lightness aside.
        func distance(to o: Lab) -> Double { ((a - o.a) * (a - o.a) + (b - o.b) * (b - o.b)).squareRoot() }
    }

    /// Each choice's two swatches in Oklab. Dia's swatches are Display P3 numbers.
    static let swatches: [(color: GroupColor, lab: Lab)] = choices.flatMap { color in
        [true, false].map { (color, Lab(SpaceTheme.sRGB(fromDisplayP3: color.swatch(dark: $0)))) }
    }
}
