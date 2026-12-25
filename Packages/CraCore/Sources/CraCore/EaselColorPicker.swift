import Foundation

/// Where Arc's colour picker sits for a picked shape (`EaselColorPicker`, #2710): centred above it with its
/// arrow 7 pt clear, as in Arc, when there is room inside `bounds`. When there is not room above, it flips
/// below with the arrow pointing up; when neither side fits (or hits `avoiding`, the image editor's toolbar),
/// it sits inside `bounds` without an arrow. Across, it clamps inside `bounds` while keeping its arrow aimed
/// at the shape.
extension Easel {
    public enum ColorPicker {
        public enum Side: Equatable, Sendable {
            /// Above the shape, arrow pointing down.
            case above
            /// Below the shape, arrow pointing up.
            case below
            /// Neither side fits cleanly inside `bounds`; sits inside without an arrow.
            case inside
        }

        public struct Placement: Equatable, Sendable {
            public var frame: Rect
            public var side: Side
            /// Arrow tip x in the picker's own coordinates, kept on the panel's flat edge.
            public var arrowX: Double

            public init(frame: Rect, side: Side, arrowX: Double) {
                self.frame = frame
                self.side = side
                self.arrowX = arrowX
            }
        }

        public static let baseWidth: Double = 180
        /// What Filled and Outline add to the panel's width in the image editor (#2154).
        public static let fillWidth: Double = 44
        public static let panelHeight: Double = 69
        public static let arrowHeight: Double = 6
        public static let arrowHalfWidth: Double = 6
        public static let cornerRadius: Double = 8
        public static let gap: Double = 7
        public static let edgeInset: Double = 8
        public static var height: Double { panelHeight + arrowHeight }

        public static func width(offersFill: Bool) -> Double {
            baseWidth + (offersFill ? fillWidth : 0)
        }

        /// Where the picker goes for `target`, kept inside `bounds` (when given and non-empty) and off `avoiding`.
        public static func placement(
            for target: Rect,
            in bounds: Rect?,
            offersFill: Bool = false,
            avoiding blocked: Rect? = nil
        ) -> Placement {
            let w = width(offersFill: offersFill)
            let h = height
            let targetMidX = target.x + target.width / 2
            let idealX = targetMidX - w / 2
            let aboveY = target.y - gap - h

            guard let bounds, bounds.width > 0, bounds.height > 0 else {
                return Placement(frame: Rect(x: idealX, y: aboveY, width: w, height: h), side: .above, arrowX: w / 2)
            }

            let insetX = min(edgeInset, max(0, (bounds.width - w) / 2))
            let minX = bounds.x + insetX
            let maxX = bounds.x + bounds.width - insetX - w
            let x = maxX >= minX ? min(max(idealX, minX), maxX) : bounds.x + (bounds.width - w) / 2

            let arrowMargin = cornerRadius + arrowHalfWidth
            let arrowX = min(max(targetMidX - x, arrowMargin), w - arrowMargin)

            let insetY = min(edgeInset, max(0, (bounds.height - h) / 2))
            let minY = bounds.y + insetY
            let maxY = bounds.y + bounds.height - insetY

            func clearOfBlocked(_ r: Rect) -> Bool {
                guard let blocked, blocked.width > 0, blocked.height > 0 else { return true }
                return !intersects(r, blocked)
            }

            func fits(_ r: Rect) -> Bool {
                r.y >= minY && r.y + r.height <= maxY && clearOfBlocked(r)
            }

            let above = Rect(x: x, y: aboveY, width: w, height: h)
            if fits(above) {
                return Placement(frame: above, side: .above, arrowX: arrowX)
            }

            let below = Rect(x: x, y: target.y + target.height + gap, width: w, height: h)
            if fits(below) {
                return Placement(frame: below, side: .below, arrowX: arrowX)
            }

            // Neither above nor below fits inside `bounds` (or both hit `blocked`): keep the 69 pt panel inside.
            let panelInsetY = min(edgeInset, max(0, (bounds.height - panelHeight) / 2))
            let panelMinY = bounds.y + panelInsetY
            let panelMaxY = bounds.y + bounds.height - panelInsetY - panelHeight
            let y = panelMaxY >= panelMinY
                ? min(max(target.y - gap - panelHeight, panelMinY), panelMaxY)
                : bounds.y + (bounds.height - panelHeight) / 2
            var inside = Rect(x: x, y: y, width: w, height: panelHeight)
            if let blocked, blocked.width > 0, blocked.height > 0, intersects(inside, blocked) {
                let overBlocked = min(blocked.y - edgeInset - panelHeight, panelMaxY)
                if overBlocked >= panelMinY {
                    inside.y = overBlocked
                } else if panelMinY + panelHeight <= blocked.y {
                    inside.y = panelMinY
                } else {
                    let besideBlocked = blocked.x + blocked.width + edgeInset
                    if besideBlocked + w <= bounds.x + bounds.width - insetX {
                        inside.x = besideBlocked
                    }
                }
            }
            return Placement(frame: inside, side: .inside, arrowX: w / 2)
        }

        private static func intersects(_ a: Rect, _ b: Rect) -> Bool {
            a.x < b.x + b.width && a.x + a.width > b.x && a.y < b.y + b.height && a.y + a.height > b.y
        }
    }
}
