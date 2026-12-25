import CoreGraphics

/// The trailing end of a tab's sidebar row: its controls (a peek badge, the unread
/// dot, the close button on hover) laid out right to left from the fill's end, and the width that
/// leaves the name (and the subtitle under it, which shares it).
///
/// Arc 1.171 (GitHub #139): the close button is a 24 pt square ending 6 pt before the fill's end; the
/// unread dot and a peek badge sit centred where it shows. Two controls are 11 pt apart.
public enum TabRowTrailing {
    /// The last control's slot ends this far before the row's end (the fill's end).
    public static let endInset: CGFloat = 6
    /// Between two trailing controls.
    public static let controlGap: CGFloat = 11
    /// The name's box (before `SidebarText.inset` widens the label) to the first control: 13 pt of
    /// air from the label's box, as in Arc (GitHub #243). It was 26, a gap kept from when a 22 pt
    /// "back to pinned page" button also sat before the close button.
    public static let nameGap: CGFloat = 15
    /// The name's box to the row's end with no control shown.
    public static let restingTail: CGFloat = 21

    public struct Control: Equatable, Sendable {
        /// The control's own width.
        public var width: CGFloat
        /// The width it's centred in: its own, or the close button's for a dot or badge that sits
        /// where the button shows on hover.
        public var slot: CGFloat
        /// From this control to the next one: `controlGap`, or 0 for a button that sits against the
        /// next one (Arc's "Share this tab instead" against the close button).
        public var gapAfter: CGFloat

        public init(width: CGFloat, slot: CGFloat? = nil, gapAfter: CGFloat = TabRowTrailing.controlGap) {
            self.width = width
            self.slot = slot ?? width
            self.gapAfter = gapAfter
        }
    }

    public struct Layout: Equatable, Sendable {
        /// Each control's minimum x, in the order given (leading to trailing).
        public var controlX: [CGFloat]
        /// The name's width from `textX`, never negative.
        public var textWidth: CGFloat
    }

    /// The controls a tab's row shows at rest, leading to trailing, each in the close button's slot: the agent face, a
    /// peek badge and the unread dot. The close button and "Share this tab instead" come with the pointer, so a row at
    /// rest shows neither. Give each control's own width, nil for one the row does not show.
    ///
    /// Responsive tab titles ask the model for about this width, never the hovered one: on hover the close button
    /// takes the slot the dot or the face sits in, so the name's box is the same either way.
    public static func restingControls(agentFace: CGFloat?, peekBadge: CGFloat?, unreadDot: CGFloat?,
                                       slot: CGFloat) -> [Control] {
        [agentFace, peekBadge, unreadDot].compactMap { $0 }.map { Control(width: $0, slot: slot) }
    }

    /// A Peek's favicon must not jump under the pointer when the row's close button comes and goes.
    /// Keep the close slot (and, when available, the share slot) at the same place in both hover states.
    /// A resting unread dot occupies the close slot rather than adding another slot. Reserve the agent face slot
    /// even when the face hides on hover, so the title stays stable too. Coordinates are returned
    /// only for visible controls, in the same order as the row: leading controls, Peek, unread, share, close.
    public static func peekLayout(rowWidth: CGFloat, textX: CGFloat, leading: [Control], peekWidth: CGFloat,
                                  unreadWidth: CGFloat?, shareWidth: CGFloat?, closeWidth: CGFloat?,
                                  reservesShare: Bool, closeSlot: CGFloat, showsLeading: Bool = true) -> Layout {
        var slots = leading + [Control(width: peekWidth)]
        let hasShareSlot = reservesShare || shareWidth != nil
        if hasShareSlot { slots.append(Control(width: closeSlot, gapAfter: 0)) }
        slots.append(Control(width: closeSlot))
        let reserved = layout(rowWidth: rowWidth, textX: textX, controls: slots)
        var xs = Array(reserved.controlX.prefix(leading.count + 1).dropFirst(showsLeading ? 0 : leading.count))
        let closeX = reserved.controlX[reserved.controlX.count - 1]
        if let unreadWidth { xs.append(closeX + (closeSlot - unreadWidth) / 2) }
        if let shareWidth { xs.append(reserved.controlX[reserved.controlX.count - 2] + (closeSlot - shareWidth) / 2) }
        if let closeWidth { xs.append(closeX + (closeSlot - closeWidth) / 2) }
        return Layout(controlX: xs, textWidth: reserved.textWidth)
    }

    /// `controls` leading to trailing; `textX` is where the name starts, in the row's coordinates.
    public static func layout(rowWidth: CGFloat, textX: CGFloat, controls: [Control]) -> Layout {
        var right = rowWidth - endInset
        var xs = [CGFloat](repeating: 0, count: controls.count)
        for i in controls.indices.reversed() {
            let c = controls[i]
            xs[i] = right - c.slot / 2 - c.width / 2
            if i > 0 { right = xs[i] - controls[i - 1].gapAfter }
        }
        let textEnd = xs.first.map { $0 - nameGap } ?? rowWidth - restingTail
        return Layout(controlX: xs, textWidth: max(0, textEnd - textX))
    }
}
