import Foundation

/// The Aa pill beside a picked text box or the title (#2243), as Arc 1.178.2 draws it (measured 21 Dec 2026 on a Dark
/// capture of Arc and a reporter's Light one): a 36 × 80 pt body with 8 pt corners and a 6 pt point at its middle toward
/// the box, 14 pt clear of the box. Its +, Aa and − are three 24 pt rows between 4 pt at the top and the bottom. It is
/// centred on a box shorter than itself and level with the top of a taller one, such as the title. Its colours follow
/// the appearance (`EaselTones.pillFill`). Cra's was a black 24 × 72 pt bar in both appearances.
extension Easel {
    public enum SizePill {
        public static let width: Double = 36, height: Double = 80, cornerRadius: Double = 8
        /// The point toward the box: how far it reaches past the body, and how tall it is where it meets it.
        public static let pointDepth: Double = 6, pointHeight: Double = 11
        /// Room between the body and the box.
        public static let gap: Double = 14
        public static let rowHeight: Double = 24, inset: Double = 4
        /// The Aa's serif and size; the + and − are glyphs this size across.
        public static let letterSize: Double = 15, stepSize: Double = 14

        public enum Button: Int, CaseIterable, Equatable, Sendable { case bigger, style, smaller }

        /// The body's frame beside `box`, y down as on the canvas; the point not included.
        public static func frame(beside box: Rect) -> Rect {
            Rect(x: box.x - gap - width, y: min(box.y, box.y + box.height / 2 - height / 2), width: width, height: height)
        }

        /// The button a press `y` points below the body's top reaches; the padding counts as its nearest row.
        public static func button(atY y: Double) -> Button {
            Button(rawValue: max(0, min(2, Int(((y - inset) / rowHeight).rounded(.down))))) ?? .bigger
        }

        /// The middle of a button's row, below the body's top.
        public static func middle(of button: Button) -> Double { inset + rowHeight * (Double(button.rawValue) + 0.5) }
    }
}
