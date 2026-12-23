import CoreGraphics
import Foundation

// How a download moves between the page, the Library button and the list over it (GitHub #1747). Measured frame by frame
// on the reporter's recordings of Arc (15 Dec 2026, 1x, about 50 frames a second). Offsets are points, y growing downwards.

/// The latest download arriving on the Library button: the file or its progress badge falls onto the glyph, takes it
/// down half as far, and both spring back. Cra's file fell alone and faded in three times as fast, and its badge
/// scaled up from 0.6 instead.
public enum DownloadLanding {
    public static let duration = 0.4
    /// As parts of `duration`.
    public static let times: [Double] = [0, 0.375, 0.5, 0.825, 1]
    public static let offsets: [CGFloat] = [-6, 12, 12, -2, 0]
    public static let glyphOffsets: [CGFloat] = [0, 6, 6, -1, 0]
    public static let fade = 0.15
}

/// The file leaving the Library button when nobody hovered it: it turns anticlockwise into the glyph, shrinking to its
/// size and fading, and once it is gone the glyph swells and settles. Cra's file was there one frame and gone the next.
public enum DownloadTuck {
    /// Counted from the download's start (or its end, for one that ran longer), not from the thrown glyph's landing.
    public static let after: Double = 30
    public static let duration = 0.15
    public static let turn: Double = 45
    public static let scale: CGFloat = 0.5
    public static let bounceDuration = 0.25
    public static let bouncePeak: CGFloat = 1.23
}

/// The path of the glyph a download throws from the pointer at the Library button (Arc 1.170 and #1747): up to an apex
/// 90 pt over the higher end, then down under gravity at a constant horizontal speed, through the button and out of the
/// window's bottom edge. Cra's stopped dead on the button. Top-left coordinates.
public struct DownloadFlightPath: Sendable {
    public enum Destination: Equatable, Sendable { case library, page(CGFloat), address }
    private let destination: Destination
    public static let gravity: CGFloat = 2630
    public static let apexHeight: CGFloat = 90

    public let start: CGPoint, end: CGPoint
    /// When it is at its highest, and when it reaches the button.
    public let apexTime: CGFloat, landing: CGFloat

    /// A button over the page keeps the glyph as a badge of diameter `landed`.
    public init(start: CGPoint, end: CGPoint, landed: CGFloat? = nil) {
        self.init(start: start, end: end, destination: landed.map(Destination.page) ?? .library)
    }

    public init(start: CGPoint, end: CGPoint, destination: Destination) {
        self.start = start
        self.end = end
        self.destination = destination
        if destination == .address {
            // The glyph reaches its largest size early, then slows and shrinks into the button.
            landing = min(0.72, 0.4 + hypot(end.x - start.x, end.y - start.y) / 3000)
            apexTime = landing * 0.25
            return
        }
        let apexY = min(start.y, end.y) - Self.apexHeight
        apexTime = sqrt(2 * (start.y - apexY) / Self.gravity)
        landing = apexTime + sqrt(2 * (end.y - apexY) / Self.gravity)
    }

    public func point(at t: CGFloat) -> CGPoint {
        if destination == .address {
            // A ballistic throw would leave the window above a toolbar. Keep the Bézier
            // control point inside the window and ease into the icon, including on the right.
            let u = min(1, max(0, t / landing))
            let p = u * u * (3 - 2 * u)
            let bend = max(24, min(start.y, end.y) - Self.apexHeight)
            return CGPoint(x: start.x + (end.x - start.x) * p,
                           y: (1 - p) * (1 - p) * start.y + 2 * (1 - p) * p * bend + p * p * end.y)
        }
        let vx = (end.x - start.x) / landing, vy = -Self.gravity * apexTime
        return CGPoint(x: start.x + vx * t, y: start.y + vy * t + Self.gravity * t * t / 2)
    }

    /// The Library throw shrinks through its bin or stops at the size of the badge over the page.
    public func diameter(at t: CGFloat) -> CGFloat {
        if destination == .address {
            return t < apexTime ? 28 + 8 * t / apexTime : max(16, 36 - 20 * (t - apexTime) / (landing - apexTime))
        }
        let landed: CGFloat = if case .page(let badge) = destination { badge } else { 10 }
        return t < apexTime ? 32 + 16 * t / apexTime : max(4, 48 - (48 - landed) * (t - apexTime) / (landing - apexTime))
    }

    /// Crossfade from the flying glyph into the fixed address button.
    public static let handoff: CGFloat = 0.12
    public func opacity(at t: CGFloat) -> CGFloat {
        let incoming = min(1, t / apexTime)
        return destination == .address ? min(incoming, max(0, (landing - t) / Self.handoff)) : incoming
    }

    /// Only the sidebar's Library throw carries on below the window.
    public func gone(below bottom: CGFloat) -> CGFloat {
        guard destination == .library else { return landing }
        let apexY = min(start.y, end.y) - Self.apexHeight
        return max(landing, apexTime + sqrt(2 * max(0, bottom + diameter(at: landing) / 2 - apexY) / Self.gravity))
    }
}

/// The Library button that comes in over the page's bottom corner for a download to land on while the sidebar, with its
/// own, is hidden (#2320, item 16). Sizes are scaled from giladgd's picture of Arc there (Dec 2026); its recording has no
/// Arc in it, so how long the button stays and how it moves are Cra's own.
public enum DownloadLandingButton {
    public static let size: CGFloat = 46
    public static let corner: CGFloat = 11
    /// From the page's side and bottom.
    public static let inset: CGFloat = 20
    public static let fill = RGB(0x0B / 255.0, 0x06 / 255.0, 0x50 / 255.0)
    /// The thrown glyph, which stops on the button's top corner.
    public static let badge: CGFloat = 21
    static let badgeInset = CGSize(width: 5, height: 4)

    public static let slide = 0.25
    /// After the glyph has landed.
    public static let stays = 2.0

    public enum Target: Equatable, Sendable {
        /// The sidebar's Library button, on screen.
        case sidebar
        /// The button over the page.
        case page
        /// Neither: a page in full screen keeps the whole screen.
        case none
    }

    public static func target(sidebarOnScreen: Bool, pageFullScreen: Bool) -> Target {
        sidebarOnScreen ? .sidebar : pageFullScreen ? .none : .page
    }

    /// The button on `page`, in coordinates that run up from the bottom left, on the side the sidebar comes from.
    public static func frame(onPage page: CGRect, sidebarOnRight: Bool) -> CGRect {
        CGRect(x: sidebarOnRight ? page.maxX - inset - size : page.minX + inset, y: page.minY + inset, width: size, height: size)
    }

    /// The badge's centre on the button's top corner, the one further into the page.
    public static func badgeCentre(on button: CGRect, sidebarOnRight: Bool) -> CGPoint {
        CGPoint(x: sidebarOnRight ? button.minX + badgeInset.width : button.maxX - badgeInset.width, y: button.maxY - badgeInset.height)
    }
}

/// When the downloads list opens and closes, and how its rows move.
public enum DownloadsTrayMotion {
    /// From the pointer arriving on the Library button; with a download standing on the button the list opens at once.
    public static func openDelay(binShown: Bool) -> Double { binShown ? 0 : 0.125 }

    /// From the pointer leaving the button and the list. In the bar beside the button (the spaces, the +) Arc waits, so
    /// a pointer that cut the corner on its way up to a download still finds the list.
    public static func closeDelay(pointerInDock: Bool) -> Double { pointerInDock ? 0.5 : 0.07 }

    /// Opening, every row rides one critically damped spring out of a stack over the button, the highest from furthest
    /// away. `row` counts from the bottom.
    public static let openOmega = 45.0
    public static func openOffset(row: Int) -> CGFloat { 24 + 42 * CGFloat(row) }
    /// The spring is within a hundredth of a point by then.
    public static let openDuration = 0.3

    /// Closing, the rows fall this far as they fade, the bottom one first.
    public static let closeOffset: CGFloat = 56
    public static let closeDuration = 0.11
    public static func closeDelay(row: Int) -> Double { 0.015 * Double(row) }

    /// The tab list, the player and the banner come back once the rows have gone, never through them.
    public static func shadeDelay(opening: Bool) -> Double { opening ? 0 : 0.11 }

    /// Whether the download stays on the button after the list that showed it closes: one still running goes back, a
    /// finished, failed or cancelled one has been seen.
    public static func returnsToButton(running: Bool) -> Bool { running }
}
