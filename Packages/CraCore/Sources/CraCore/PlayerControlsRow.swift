import Foundation

/// Where the sidebar player's controls sit across its card: the favicon, previous, play/pause, next and volume, each in
/// a slot, with equal gaps between the slots. Measured on Arc 1.176.1 at 2x in a 298 pt sidebar (#2764).
public enum PlayerControlsRow {
    public static let slots: [Double] = [16, 13, 8.5, 13, 16]
    public static let leading = 14.0
    public static let trailing = 13.5

    /// Each control's middle, from the card's left edge.
    public static func centres(width: Double) -> [Double] {
        let gap = (width - leading - trailing - slots.reduce(0, +)) / Double(slots.count - 1)
        var x = leading
        return slots.map { slot in
            defer { x += slot + gap }
            return x + slot / 2
        }
    }
}
