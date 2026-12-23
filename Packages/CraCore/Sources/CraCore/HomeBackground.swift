import Foundation

/// A picture behind the home page, one per space (#1684, samuelawini's design; not in Arc). Off until chosen from the page's
/// corner button: Cra's own pictures (drawn by the app, no image files), the desktop wallpaper, or a picture of the person's
/// own, copied into the data folder so moving or deleting the original changes nothing. Saved in sidebar.json on the space
/// (`Space.homeBackground`); a missing field is no picture, as before.
public struct HomeBackground: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case none, sand, ribbons, dusk, spaceColors, wallpaper, picture

        /// The Background menu's title for it.
        public var title: String {
            switch self {
            case .none: L10n.tr("None")
            case .sand: L10n.tr("Sand")
            case .ribbons: L10n.tr("Ribbons")
            case .dusk: L10n.tr("Dusk")
            case .spaceColors: L10n.tr("Space Colors")
            case .wallpaper: L10n.tr("Desktop Wallpaper")
            case .picture: L10n.tr("Your Picture")
            }
        }

        /// Cra's own pictures, drawn in code: nothing to copy, nothing to lose.
        public var isDrawn: Bool { self == .sand || self == .ribbons || self == .dusk || self == .spaceColors }
    }

    /// The Background menu, in order: None, Cra's pictures, the wallpaper. Your Picture follows when the space has one, then
    /// Choose a Picture….
    public static let menuKinds: [Kind] = [.none, .sand, .ribbons, .dusk, .spaceColors, .wallpaper]

    /// As saved. A kind this Cra doesn't know (a later Cra's) is kept, so saving the sidebar doesn't lose it, and shows nothing.
    public var kind: String
    /// The person's picture: its file's name in the data folder's `folder`. Kept while another kind is chosen, so Your
    /// Picture stays in the menu to go back to; replaced by Choose a Picture….
    public var file: String?

    public init(_ kind: Kind, file: String? = nil) {
        self.kind = kind.rawValue
        self.file = file
    }

    /// As a file holds it, a kind this Cra may not know included.
    public init(kind: String, file: String? = nil) {
        self.kind = kind
        self.file = file
    }

    /// What the page draws: nil for none, a kind this Cra doesn't know, or Your Picture without a file of Cra's naming (a
    /// hand-edited path is never followed out of the folder).
    public var shown: Kind? {
        guard let k = Kind(rawValue: kind), k != .none else { return nil }
        if k == .picture, !Self.isStoredName(file) { return nil }
        return k
    }

    /// The menu's tick: the kind shown, None for anything not shown.
    public var ticked: Kind { shown ?? .none }

    /// Whether the menu offers Your Picture: a picture of the person's own is kept for the space.
    public var hasPicture: Bool { Self.isStoredName(file) }

    /// `kind` chosen from the menu, the space's own picture kept for later.
    public static func choosing(_ kind: Kind, over current: HomeBackground?) -> HomeBackground? {
        let file = current?.file.flatMap { isStoredName($0) ? $0 : nil }
        if kind == .none, file == nil { return nil }
        if kind == .picture, file == nil { return current }
        return HomeBackground(kind, file: file)
    }

    /// Choose a Picture…: the new copy's name shown, and the old file to delete once no space uses it.
    public static func choosingPicture(_ file: String, over current: HomeBackground?) -> (background: HomeBackground, replaced: String?) {
        let old = current?.file.flatMap { isStoredName($0) && $0 != file ? $0 : nil }
        return (HomeBackground(.picture, file: file), old)
    }

    // MARK: The person's pictures in the data folder

    /// The data folder's folder for them.
    public static let folder = "HomeBackgrounds"
    /// The longest side a copy keeps: a 6K display's width. A larger picture is scaled down, a smaller one kept as it is.
    public static let longestSide: Double = 6016

    /// A new copy's name: a fresh UUID, always JPEG (the app writes it as one).
    public static func newFileName(_ id: UUID = UUID()) -> String { "\(id.uuidString).jpg" }

    /// Only names Cra made: a UUID and .jpg, no folder.
    public static func isStoredName(_ name: String?) -> Bool {
        guard let name, name.hasSuffix(".jpg") else { return false }
        return UUID(uuidString: String(name.dropLast(4))) != nil
    }

    /// The size a copy is written at: `longestSide` at most, the shape kept, never enlarged.
    public static func storedSize(width: Double, height: Double) -> (width: Double, height: Double) {
        guard width > 0, height > 0 else { return (1, 1) }
        let s = min(1, longestSide / max(width, height))
        return (max(1, (width * s).rounded()), max(1, (height * s).rounded()))
    }

    /// The folder's pictures that no space keeps (its kind may be another one now): deleted after Choose a Picture… replaces
    /// one and at launch. Other files in the folder are left alone.
    public static func unusedFiles(_ names: [String], spaces: [Space]) -> [String] {
        let kept = Set(spaces.compactMap { $0.homeBackground?.file })
        return names.filter { isStoredName($0) && !kept.contains($0) }.sorted()
    }

    // MARK: Reading on the picture

    /// How the page reads on a picture: light (dark text) or dark, and the veil over the picture that makes its text read.
    public struct Look: Equatable, Sendable {
        public var light: Bool
        /// The veil: white on a light picture, black on a dark one, at `veilAlpha`.
        public var veilWhite: Bool
        public var veilAlpha: Double
        /// The picture's mean under the veil: what the space's colour as text has to read on (HomePage.readableAccent).
        public var ground: AskOnPageTone.RGB

        public static func == (a: Look, b: Look) -> Bool {
            a.light == b.light && a.veilWhite == b.veilWhite && a.veilAlpha == b.veilAlpha
                && a.ground.r == b.ground.r && a.ground.g == b.ground.g && a.ground.b == b.ground.b
        }
    }

    /// The faintest veil: even a picture its text reads on is calmed a little, so the bar and the cards stand out.
    public static let minimumVeil = 0.15
    /// The strongest: past it the picture is hardly there.
    public static let maximumVeil = 0.7
    /// What the text needs on the picture's mean: WCAG's 7:1, not 4.5:1. Black or white always reaches 4.5:1 on one colour,
    /// but a photo's bright and dark spots stray from its mean, and the text has to read over them too.
    public static let meanContrast = 7.0

    /// The look on a picture whose mean colour is `mean`: dark text where black reads better on it than white (as
    /// HomePage.drawsLight decides for a theme), and the faintest veil from `minimumVeil` up, in steps of 0.01, under which
    /// that text reaches `meanContrast` on the mean, `maximumVeil` at most.
    public static func look(mean: AskOnPageTone.RGB) -> Look {
        let light = AskOnPageTone.contrast(mean, (0, 0, 0)) >= AskOnPageTone.contrast(mean, (1, 1, 1))
        let ink: Double = light ? 1 : 0, text: AskOnPageTone.RGB = light ? (0, 0, 0) : (1, 1, 1)
        func under(_ a: Double) -> AskOnPageTone.RGB {
            (mean.r * (1 - a) + ink * a, mean.g * (1 - a) + ink * a, mean.b * (1 - a) + ink * a)
        }
        var step = Int((minimumVeil * 100).rounded())
        while Double(step) / 100 < maximumVeil, AskOnPageTone.contrast(under(Double(step) / 100), text) < meanContrast { step += 1 }
        let a = Double(step) / 100
        return Look(light: light, veilWhite: light, veilAlpha: a, ground: under(a))
    }
}
