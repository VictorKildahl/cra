import CoreGraphics

/// The type and the trailing arrow on Arc's command bar (#1759, giladgd: Arc's ⌘T bar and Cra's side by side, 16 Dec
/// 2026, both captured at one pixel a point, the same rows: "Cra - Free, open-source Arc replacement for macOS",
/// "Switch to Tab"). Arc's row title is 322 pt of ink, 13 pt medium's 322.3; Cra's 349, 14 pt semibold's 349.2.
/// Arc's "Switch to Tab" is 82 pt, 13 pt medium's 82.5; Cra's 89, 14 pt semibold's 89.7. The field's placeholder is
/// the same in both, word for word (56, 17, 43 and 47 pt of ink): 18 pt medium.
public enum CommandBarType {
    public enum Weight: Equatable, Sendable { case regular, medium, semibold }

    /// The field and its placeholder.
    public static let fieldSize: CGFloat = 18
    public static let fieldWeight = Weight.medium

    /// Where the field's top goes, counted down in its row: its capitals on `mid`, the magnifier's and the scope badge's
    /// middle, as on Arc's bar (its capitals, magnifier and info badge share one centre, #1441's picture). On a whole
    /// pixel: macOS 15 and older smear text that sits between two (#2374).
    public static func fieldTop(mid: CGFloat, baseline: CGFloat, capHeight: CGFloat, scale: CGFloat) -> CGFloat {
        let top = mid - baseline + capHeight / 2
        return scale > 0 ? (top * scale).rounded() / scale : top
    }

    /// A row's title, its space pill's name, and the details after the title.
    public static let titleSize: CGFloat = 13
    public static let titleWeight = Weight.medium
    /// The words at a row's end: "Switch to Tab", a tab's space, a command's shortcut.
    public static let trailingSize: CGFloat = 13
    public static let trailingWeight = Weight.medium

    /// The arrow on a row's trailing tile (and on a space row's leading tile), Arc's own and not SF's `arrow.right`,
    /// whose head is shorter than its shaft: on Arc's tile its shaft runs 10.7 pt between the line's middles, its head's
    /// arms 5.5 pt back and 5.5 pt out at 45°, the line 1.4 pt with round ends. Its ink is 12.1 pt wide and 12.4 pt
    /// tall, centred on the 24 pt tile. Cra's `arrow.right` at 17 pt medium was 15.5 by 13.5, the line 1.9 pt.
    public enum Arrow {
        public static let shaft: CGFloat = 10.7
        public static let arm: CGFloat = 5.5
        public static let line: CGFloat = 1.4

        /// The ink's size: the shaft and the line's round ends across, the two arms and the line's ends down.
        public static var inkSize: CGSize { CGSize(width: shaft + line, height: 2 * arm + line) }

        /// The arrow's three strokes, pointing right, its ink centred on `centre`: the shaft, then each arm from the tip.
        public static func strokes(centre: CGPoint) -> [(CGPoint, CGPoint)] {
            let tip = CGPoint(x: centre.x + shaft / 2, y: centre.y)
            let tail = CGPoint(x: centre.x - shaft / 2, y: centre.y)
            return [(tail, tip),
                    (tip, CGPoint(x: tip.x - arm, y: tip.y + arm)),
                    (tip, CGPoint(x: tip.x - arm, y: tip.y - arm))]
        }

        /// The strokes as a path, for a line `line` wide with round caps and joins.
        public static func path(centre: CGPoint) -> CGPath {
            let p = CGMutablePath()
            for (a, b) in strokes(centre: centre) {
                p.move(to: a)
                p.addLine(to: b)
            }
            return p
        }
    }

    /// The field's selected text is filled with the space's subtitle colour (`CommandBarTones.fieldSelection`, Arc 1.178
    /// live, #2115), or the site's colour while the bar searches that site, as in Arc; the system's highlight colour
    /// only tints the caret. Before #2115 it took the selected row's colour, faint on a grey or black space.
    public enum Selection: Equatable, Sendable { case selectedRow, subtitle, system }
    public static let fieldSelection = Selection.subtitle
}
