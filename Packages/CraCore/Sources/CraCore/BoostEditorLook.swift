import Foundation

/// The Boost editor's colours and how its panel moves, measured on Victor's Arc 1.176 (1 Dec 2026, a 2x capture of the
/// editor at rest and with the pointer resting on each control; GitHub #1045). Cra's buttons didn't change under the
/// pointer and its panel stayed where it opened.
public enum BoostEditorLook {
    /// An sRGB colour, 0…255.
    public struct Shade: Equatable, Sendable {
        public var r, g, b: Int
        public init(_ r: Int, _ g: Int, _ b: Int) { (self.r, self.g, self.b) = (r, g, b) }
    }

    /// The panel below the header, and the header's band.
    public static let panel = Shade(253, 253, 255)
    public static let header = Shade(245, 245, 247)
    /// The grey buttons (Invert lightness, Advanced color controls, Reset, Size, Case, Zap, Code), and under the pointer.
    public static let button = Shade(235, 235, 237)
    public static let buttonHover = Shade(223, 223, 224)
    /// Done's ✕, and under the pointer.
    public static let done = Shade(171, 171, 172)
    public static let doneHover = Shade(147, 147, 148)
    /// A font cell: the picked one sits on a grey disc, the one under the pointer on a lighter one; its glyph stays grey.
    public static let fontPicked = Shade(217, 217, 217)
    public static let fontHover = Shade(236, 236, 236)

    /// A grey button's fill: the picked state's own ink wins, then the pointer.
    public static func buttonFill(hovered: Bool) -> Shade { hovered ? buttonHover : button }
    public static func fontDisc(picked: Bool, hovered: Bool) -> Shade? { picked ? fontPicked : hovered ? fontHover : nil }

    /// Arc's panel moves with a drag that starts anywhere a control isn't (its header or its background), and opens at
    /// its usual place again next time: it doesn't remember where it was moved.
    public static let movableByBackground = true
    public static let remembersPosition = false
}
