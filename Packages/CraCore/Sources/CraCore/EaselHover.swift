import Foundation

/// The pointer over an Easel's items, as Arc 1.178.2 shows it (#2247, checked 20 Dec 2026): with the Pointer tool
/// every item shows a hand, picked or not, since a press there moves it. A picked item's corners and edges keep their
/// resize cursors on top (`Easel.corner`, #680). A text box that isn't picked is outlined as the pointer passes,
/// tightly round its text; once picked, its outline goes round the whole box.
extension Easel {
    /// Where the pointer shows a hand: every item's frame with the Pointer tool (where `item(at:)` finds what a press
    /// picks and moves), none with a tool that draws.
    public func handAreas(tool: Tool) -> [Rect] {
        tool == .pointer ? items.map(\.frame) : []
    }

    /// The outline a text box under the pointer shows, or nil: only a text box, not picked or being typed in, with the
    /// Pointer tool. It hugs the text: as wide as `longestLine` (the text's widest line, unwrapped) with the room the
    /// field keeps round it, and as tall as `visibleHeight` (its `visibleText` laid out in the box), never bigger than
    /// the box nor shorter than a line. The box itself when nothing was measured.
    public static func hoverOutline(of item: Item?, longestLine: Double, visibleHeight: Double, picked: [UUID], editing: UUID?, tool: Tool) -> Rect? {
        guard tool == .pointer, let item, case .text(_, let size) = item.kind, !picked.contains(item.id), editing != item.id else { return nil }
        guard longestLine > 0 else { return item.frame }
        var outline = item.frame
        outline.width = min(item.frame.width, (longestLine + textPadding).rounded(.up))
        outline.height = min(item.frame.height, max(textLineHeight(size: size), visibleHeight.rounded(.up)))
        return outline
    }

    /// In the image editor for a capture, the shape under the pointer a click would pick: it is outlined along its own
    /// lines, as Arc's (#2154, giladgd's recording). Not a picked one, which has its own outline, nor with a tool that draws.
    public func hoveredShape(at p: Point?, picked: [UUID], tool: Tool) -> UUID? {
        guard tool == .pointer, let p, let item = item(at: p), !picked.contains(item.id) else { return nil }
        switch item.kind {
        case .rectangle, .ellipse, .arrow, .freehand: return item.id
        case .text, .image, .link, .capture: return nil
        }
    }

    /// How far a hovered shape's outline reaches past its line on both sides.
    public static let shapeHoverEdge: Double = 1

    /// A text box's text without the empty lines (nothing but spaces and tabs) at its end: what Arc's hover outline
    /// goes round. Empty lines between two others stay.
    public static func visibleText(_ string: String) -> String {
        var lines = string.components(separatedBy: "\n")
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty, lines.count > 1 { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}
