import CoreGraphics

/// The find bar's ✕, ▼ and ▲ as Arc draws its ✕ (Arc 1.176.1, measured 9 Dec 2026 in a live Arc on example.com):
/// a 26 pt square around the glyph that takes the click and the hover, 3 pt in from the bar's trailing edge, and
/// while the pointer is in it a rounded square of white at 10 % (corner about 6 pt) behind the glyph, the glyph
/// unchanged. The cursor stays the arrow and the square comes and goes with no fade a capture could see. Before,
/// Cra's ✕ took clicks only on its 11 pt glyph, so it was easy to miss (Victor, 9 Dec 2026).
public enum FindBarButtons {
    /// The side of each button's square: what it takes clicks and hover in.
    public static let side: CGFloat = 26
    /// From the bar's trailing edge to the ✕'s square.
    public static let trailingInset: CGFloat = 3
    /// The hover square's corner (continuous).
    public static let cornerRadius: CGFloat = 6

    /// The hover square's fill, white or black by the bar's appearance: Arc's dark bar shows white at 10 %.
    public static func hoverFill(dark: Bool) -> (white: CGFloat, alpha: CGFloat) {
        dark ? (1, 0.10) : (0, 0.06)
    }

    /// The buttons' squares in a bar `size` (origin bottom left), from the trailing edge in: the ✕ first, then ▼,
    /// then ▲, side by side and centred on the bar's height.
    public static func frames(in size: CGSize, count: Int) -> [CGRect] {
        (0..<max(0, count)).map { i in
            CGRect(x: size.width - trailingInset - side * CGFloat(i + 1), y: ((size.height - side) / 2).rounded(),
                   width: side, height: side)
        }
    }

    /// Where the parts before the buttons end: the bar's width less the buttons and their inset.
    public static func leadingEdge(in size: CGSize, count: Int) -> CGFloat {
        size.width - trailingInset - side * CGFloat(max(0, count))
    }
}
