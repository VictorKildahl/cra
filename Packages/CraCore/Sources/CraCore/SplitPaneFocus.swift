import CoreGraphics
import Foundation

/// Moving the focus between a split's panes by direction (Focus Pane Left, Right, Up and Down, ⌃⌘ and an arrow; not in
/// Arc, which switches to a pane by its number, ⌃⇧1…4): the pane on that side of the focused one, as it shows.
public enum SplitPaneFocus {
    public enum Direction: String, CaseIterable, Sendable {
        case left, right, up, down

        /// The command's id in keybindings.json.
        public var action: String { "focusPane" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

        public init?(action: String) {
            guard let d = Self.allCases.first(where: { $0.action == action }) else { return nil }
            self = d
        }
    }

    /// The pane the focus goes to from `pane`, nil at the split's edge: it doesn't wrap. `frames` are the panes' in
    /// AppKit's coordinates (y up). Only panes level with `pane` count. The nearest wins; of several as near, such as a
    /// stack beside a full-height pane, the one used last (`recent`, newest first), else the top or left one.
    public static func neighbor(of pane: UUID, _ direction: Direction, frames: [UUID: CGRect], recent: [UUID] = []) -> UUID? {
        guard let from = frames[pane] else { return nil }
        let sideways = direction == .left || direction == .right
        let candidates: [(id: UUID, distance: CGFloat, place: CGFloat)] = frames.compactMap { id, f in
            guard id != pane else { return nil }
            let level = sideways ? min(f.maxY, from.maxY) - max(f.minY, from.minY) : min(f.maxX, from.maxX) - max(f.minX, from.minX)
            let distance = switch direction {
            case .left: from.minX - f.maxX
            case .right: f.minX - from.maxX
            case .up: f.minY - from.maxY
            case .down: from.minY - f.maxY
            }
            guard level > 1, distance > -1 else { return nil }
            return (id, distance, sideways ? -f.maxY : f.minX)
        }
        guard let nearest = candidates.map(\.distance).min() else { return nil }
        let near = candidates.filter { $0.distance - nearest < 1 }
        return recent.first { id in near.contains { $0.id == id } } ?? near.min { $0.place < $1.place }?.id
    }
}
