import Foundation

/// The big keys over a shortcut's name in Settings ▸ Shortcuts, in the Mac's accent colour as Arc's are (#2156,
/// giladgd's recordings of Arc with a red accent: red rims and glyphs on pale red caps). Cra's were a fixed blue.
/// The rim and the glyph are the accent; the cap runs from the accent 85 % of the way to white at its top to 67 % at
/// its bottom, which with the blue accent is the pale blue cap Cra drew before.
public struct ShortcutKeyCapColors: Equatable, Sendable {
    public let rim: RGB
    public let glyph: RGB
    public let capTop: RGB
    public let capBottom: RGB

    public init(accent: RGB) {
        rim = accent
        glyph = accent
        capTop = accent.mixed(with: .white, 0.85)
        capBottom = accent.mixed(with: .white, 0.67)
    }
}

/// The small key chip beside each shortcut in Settings ▸ Shortcuts' list. Dark, Arc's is a dark chip (8 % white over the
/// list, #2D2D2D on Arc's #1B1B1B, with an edge a little lighter and light keys: giladgd's recording, #2156); Cra's
/// was white in both appearances. Light, it stays a white chip with grey keys. Colours are a white level and an alpha.
public struct ShortcutChipStyle: Equatable, Sendable {
    public struct Tone: Equatable, Sendable {
        public let white: Double
        public let alpha: Double
        public init(_ white: Double, _ alpha: Double) { (self.white, self.alpha) = (white, alpha) }
        /// This tone over an opaque grey `under` (0...1).
        public func over(_ under: Double) -> Double { under + (white - under) * alpha }
    }
    public let fill: Tone
    public let edge: Tone
    public let keys: Tone

    public static func style(dark: Bool) -> ShortcutChipStyle {
        dark ? ShortcutChipStyle(fill: Tone(1, 0.08), edge: Tone(1, 0.035), keys: Tone(1, 0.85))
             : ShortcutChipStyle(fill: Tone(1, 1), edge: Tone(0, 0), keys: Tone(0, 0.6))
    }

    /// The keys' size and the chip's corner.
    public static let keysSize: CGFloat = 12
    public static let corner: CGFloat = 5.5

    /// The chip that records: light in both appearances, under keys in the accent colour (#D2 on Arc's #1B).
    public static let recordingFill = Tone(1, 0.8)
    /// How long its colours take, in and out.
    public static let recordingFade: TimeInterval = 0.15
    /// How much of the accent colour is on the chip's edge: some under the pointer, all while it records.
    public static func accentEdge(hovering: Bool, recording: Bool) -> Double { recording ? 1 : hovering ? 0.4 : 0 }
    /// How much of it is behind the chosen row, more when its keys are another action's too.
    public static func rowTint(conflict: Bool) -> Double { conflict ? 0.175 : 0.09 }
}
