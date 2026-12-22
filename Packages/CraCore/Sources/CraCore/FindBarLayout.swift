import CoreGraphics

/// Find in page as Arc draws it (Arc's bar in giladgd's pictures on #1812, measured 17 Dec 2026, 1 pt to a pixel):
/// a 300 × 32 pt card with no border, a shadow under it, the field's text, the arrows and the ✕ all centred on its
/// height. The field says "Find in page..." while empty. With words in it Arc shows what they found at the trailing
/// end: "1/27" and ↑ ↓ arrows when the page has them, red "NOT FOUND" in place of both when it hasn't, and nothing
/// while the field is empty or the page hasn't answered yet. ↑ and ↓ on the keyboard step through the matches as the
/// arrows do and leave the caret where it is. Before, Cra's bar was 38 pt with a 1 pt border, showed ▲ ▼ chevrons
/// whatever was typed, and moved the caret on ↑ ↓ (#1812).
public enum FindBarLayout {
    /// The card: Arc's measured 300 × 32. Its ✕'s 26 pt square sits 3 pt in from the top, bottom and trailing edge.
    public static let size = CGSize(width: 300, height: 32)
    /// The empty field's text, as Arc's.
    public static let placeholder = L10n.tr("Find in page...")
    /// What stands in for the count and the arrows when the page has none of the words.
    public static let notFound = L10n.tr("NOT FOUND")
    /// "NOT FOUND"'s red on a dark bar: Arc's letters measured 194, 88, 64 at most over its 31, 38, 62 card.
    public static let notFoundRed = (r: 0.80, g: 0.36, b: 0.26)
    /// Between the ✕'s square and ↓'s: Arc's ↓ is centred 32 pt from its ✕, ↑ 26 pt from ↓.
    public static let closeGap: CGFloat = 6
    /// From the count's last digit, or "NOT FOUND"'s last letter, to the next button's square.
    public static let textGap: CGFloat = 8

    /// Arc's ↑ and ↓ (its bar in giladgd's picture on #1812, 1 px a point, 18 Dec 2026): drawn lines, 11 pt from tip to
    /// tail, the head 10 pt across and 5 pt deep (its sides at 45°), a 1.75 pt line with round ends. SF Symbols' arrow
    /// Cra drew was 13 pt tall, 9 across and a hairline thin: "thicker, with shorter stems".
    public enum Arrow {
        public static let length: CGFloat = 11
        public static let headWidth: CGFloat = 10
        public static let headDepth: CGFloat = 5
        public static let line: CGFloat = 1.75

        /// The box the arrow is drawn in: its strokes with half a line all round.
        public static let box = CGSize(width: headWidth + line, height: length + line)

        /// The arrow's three strokes in `box` (origin bottom left, y up), pointing up or down: the shaft from tail to
        /// tip, then the head's two sides from the tip.
        public static func strokes(up: Bool) -> [(from: CGPoint, to: CGPoint)] {
            let inset = line / 2, mid = box.width / 2
            let tipY = up ? inset + length : inset, tailY = up ? inset : inset + length
            let sideY = up ? tipY - headDepth : tipY + headDepth
            let tip = CGPoint(x: mid, y: tipY)
            return [(CGPoint(x: mid, y: tailY), tip),
                    (tip, CGPoint(x: mid - headWidth / 2, y: sideY)),
                    (tip, CGPoint(x: mid + headWidth / 2, y: sideY))]
        }
    }

    /// What the bar shows after the field.
    public enum Trailing: Equatable {
        /// An empty field, or a page that hasn't answered: only the ✕.
        case nothing
        /// The page has none of the words: red "NOT FOUND", no arrows.
        case notFound
        /// "active/count" and the arrows.
        case matches(String)

        public var showsArrows: Bool {
            if case .matches = self { return true }
            return false
        }
    }

    public static func trailing(query: String, matches: Int?, active: Int) -> Trailing {
        guard !query.isEmpty, let matches else { return .nothing }
        return matches == 0 ? .notFound : .matches(L10n.tr("\(max(1, min(active, matches)))/\(matches)"))
    }

    /// A key the field doesn't type: ↑ and ↓ step back and forward through the matches, as the arrows; any other
    /// key is the field's own (nil). `forward` is what the step does.
    public enum Key { case up, down, other }

    public static func step(for key: Key) -> Bool? {
        switch key {
        case .up: false
        case .down: true
        case .other: nil
        }
    }

    /// The buttons' squares in a bar `size`, origin bottom left: the ✕ (FindBarButtons), then, when `arrows`, ↓ and
    /// ↑ side by side `closeGap` before it.
    public static func buttonFrames(in size: CGSize, arrows: Bool) -> (close: CGRect, down: CGRect?, up: CGRect?) {
        let side = FindBarButtons.side, y = ((size.height - side) / 2).rounded()
        let close = CGRect(x: size.width - FindBarButtons.trailingInset - side, y: y, width: side, height: side)
        guard arrows else { return (close, nil, nil) }
        let down = close.offsetBy(dx: -side - closeGap, dy: 0)
        return (close, down, down.offsetBy(dx: -side, dy: 0))
    }

    /// Where the text after the field (count or "NOT FOUND") ends.
    public static func textTrailingEdge(in size: CGSize, arrows: Bool) -> CGFloat {
        let f = buttonFrames(in: size, arrows: arrows)
        return (f.up ?? f.close).minX - textGap
    }
}
