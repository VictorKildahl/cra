import CoreGraphics

/// Arc's handle between a page and its docked DevTools (GitHub #1762): a 10 pt strip with a 6 pt dot in its middle, easy
/// to grab, where Chrome's frontend has only its 1 pt divider. Measured on Arc 1.177 at 2x (16 Dec 2026), DevTools docked
/// right, in both appearances: the strip runs the whole height of the page, the dot is centred both ways, and nothing
/// changes under the pointer. The strip takes 9 pt of the page's room and covers the frontend's own 1 pt divider, so the
/// page ends where Arc's does and the divider doesn't show beside the strip.
public enum DevToolsHandle {
    public static let thickness: CGFloat = 10
    /// How far the strip reaches into the frontend: its divider's width.
    public static let overlap: CGFloat = 1
    public static let dotDiameter: CGFloat = 6

    /// Where DevTools sit beside the page.
    public enum Side: String, Sendable { case right, left, bottom, top }

    public struct Split: Equatable, Sendable {
        /// The page, smaller by the strip's share of its room.
        public var page: CGRect
        public var handle: CGRect
        public var side: Side

        /// The room the frontend left the page, which the page and the strip share.
        public var room: CGRect {
            let u = page.union(handle), o = DevToolsHandle.overlap
            switch side {
            case .right: return CGRect(x: u.minX, y: u.minY, width: u.width - o, height: u.height)
            case .left: return CGRect(x: u.minX + o, y: u.minY, width: u.width - o, height: u.height)
            case .bottom: return CGRect(x: u.minX, y: u.minY + o, width: u.width, height: u.height - o)
            case .top: return CGRect(x: u.minX, y: u.minY, width: u.width, height: u.height - o)
            }
        }
    }

    /// The page and the strip in `room`, the place the frontend left for the page (`DevToolsPlaceholder.pageRect`), inside
    /// `frontend`, all with the origin at the bottom left. Nil when the page fills the frontend (nothing docked beside
    /// it) or its room is too small to give up the strip.
    public static func split(room: CGRect, frontend: CGRect) -> Split? {
        let give = thickness - overlap
        if room.height < frontend.height - 1 {
            guard room.height > 2 * thickness else { return nil }
            if room.minY > frontend.minY + 0.5 {
                // Under the page: the strip at the page's bottom, over the frontend's top edge.
                return Split(page: CGRect(x: room.minX, y: room.minY + give, width: room.width, height: room.height - give),
                             handle: CGRect(x: room.minX, y: room.minY - overlap, width: room.width, height: thickness), side: .bottom)
            }
            return Split(page: CGRect(x: room.minX, y: room.minY, width: room.width, height: room.height - give),
                         handle: CGRect(x: room.minX, y: room.maxY - give, width: room.width, height: thickness), side: .top)
        }
        if room.width < frontend.width - 1 {
            guard room.width > 2 * thickness else { return nil }
            if room.minX > frontend.minX + 0.5 {
                return Split(page: CGRect(x: room.minX + give, y: room.minY, width: room.width - give, height: room.height),
                             handle: CGRect(x: room.minX - overlap, y: room.minY, width: thickness, height: room.height), side: .left)
            }
            return Split(page: CGRect(x: room.minX, y: room.minY, width: room.width - give, height: room.height),
                         handle: CGRect(x: room.maxX - give, y: room.minY, width: thickness, height: room.height), side: .right)
        }
        return nil
    }

    /// The dot, centred in `handle`.
    public static func dot(in handle: CGRect) -> CGRect {
        CGRect(x: handle.midX - dotDiameter / 2, y: handle.midY - dotDiameter / 2, width: dotDiameter, height: dotDiameter)
    }

    /// How much of `frontend` DevTools take beside the page: what the frontend calls its sidebar's size.
    public static func devToolsSize(_ split: Split, frontend: CGRect) -> CGFloat {
        let room = split.room
        switch split.side {
        case .right: return frontend.maxX - room.maxX
        case .left: return room.minX - frontend.minX
        case .bottom: return room.minY - frontend.minY
        case .top: return frontend.maxY - room.maxY
        }
    }

    /// DevTools' size after the strip is dragged by `drag` (points, the origin at the bottom left) from where it was
    /// pressed, when they had `start`: the page's edge follows the pointer. The frontend keeps it within its own limits.
    public static func size(from start: CGFloat, side: Side, drag: CGVector) -> CGFloat {
        let grown: CGFloat
        switch side {
        case .right: grown = -drag.dx
        case .left: grown = drag.dx
        case .bottom: grown = drag.dy
        case .top: grown = -drag.dy
        }
        return max(0, (start + grown).rounded())
    }

    /// One colour stop across the strip, from the page's side (0) to DevTools' (1): grey as a white level.
    public struct Stop: Equatable, Sendable {
        public var location: Double
        public var white: Double
        init(_ location: Double, _ byte: Int) { self.location = location; white = Double(byte) / 255 }
    }

    /// Arc's strip, pixel for pixel at 2x (its window's own bytes; greys read the same in sRGB and Display P3): dark, a
    /// 1 pt edge on each side around a fill that darkens towards DevTools; light, half-point shades at each edge around a
    /// fill that lightens towards them.
    public static func stops(dark: Bool) -> [Stop] {
        dark ? [Stop(0, 0x19), Stop(0.1, 0x19), Stop(0.1, 0x22), Stop(0.9, 0x1E), Stop(0.9, 0x16), Stop(1, 0x16)]
             : [Stop(0, 0xD3), Stop(0.05, 0xD3), Stop(0.05, 0xF0), Stop(0.1, 0xF0), Stop(0.1, 0xFA), Stop(0.9, 0xFE),
                Stop(0.9, 0xF5), Stop(0.95, 0xF5), Stop(0.95, 0xD7), Stop(1, 0xD7)]
    }

    /// The dot: a tenth of white over the dark strip, a tenth of black over the light one, so it follows the fill's shade
    /// (Arc's dot runs 0x38 to 0x34 over 0x22 to 0x1E, and 0xE2 to 0xE6 over 0xFA to 0xFE).
    public static func dot(dark: Bool) -> (white: Double, alpha: Double) { (dark ? 1 : 0, 0.1) }
}
