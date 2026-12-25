import CoreGraphics

/// The window a screenshot app takes when it captures "the window under the pointer" (#346).
///
/// Apps like iShot list the screen's windows front to back (`CGWindowListCopyWindowInfo`), take
/// the first ordinary one under the pointer, and capture that window on its own. Over a Cra page
/// the first one used to be a clear window, the status bubble's page-sized panel or the empty
/// Chromium window whose page moved into the card, so the shot came out blank white. Pages
/// draw in the main window's card, and that is the window a pick over a page has to find.
public enum ScreenshotPick {
    public struct Window: Equatable, Sendable {
        public var number: Int
        /// Screen frame, from the top left (CGWindowList's bounds).
        public var frame: CGRect
        /// Window level; 0 is the level of ordinary windows (and of their child windows).
        public var layer: Int
        public var alpha: Double
        /// False for `NSWindow.sharingType == .none`: screen capture leaves the window out, and the
        /// window list says so (kCGWindowSharingState 0), which is how pickers skip it.
        public var shared: Bool

        public init(number: Int, frame: CGRect, layer: Int = 0, alpha: Double = 1, shared: Bool = true) {
            self.number = number
            self.frame = frame
            self.layer = layer
            self.alpha = alpha
            self.shared = shared
        }
    }

    /// The first window, front to back, that a picker takes at `point`: an ordinary window
    /// that shows, can be captured and contains the point.
    public static func window(at point: CGPoint, in frontToBack: [Window]) -> Window? {
        window(at: point, in: frontToBack, readsSharing: true)
    }

    /// The same for a picker that does or doesn't read sharing state and alpha. One that lists
    /// windows through ScreenCaptureKit (`SCShareableContent`, iShot on macOS 27) gets neither:
    /// an `SCWindow` has no sharing state and no alpha, so a window left out of capture or fully
    /// transparent is an ordinary window there, and capturing it on its own gives a blank image.
    /// On the engine that was the window holding a profile's pages, over the whole Cra window
    /// (#346 again, 0.1.48), so Cra's own windows have to be first wherever they show.
    public static func window(at point: CGPoint, in frontToBack: [Window], readsSharing: Bool) -> Window? {
        frontToBack.first {
            $0.layer == 0 && $0.frame.contains(point) && (!readsSharing || ($0.alpha > 0 && $0.shared))
        }
    }
}

/// Where the engine's window that holds a profile's pages goes over the Cra window it rides with
/// (#346). That window of Chrome's is never seen, but stays on screen as a child of the Cra window
/// in use: Chrome anchors bubbles (an extension's popup) to its toolbar, and only shows them over a
/// window that is on screen. Laid over the whole Cra window, it was the window a screenshot app
/// took there, captured blank. A 1 pt strip near the Cra window's top left leaves the rest of the
/// window to Cra's own. Cra places Chrome's bubbles, dialogs and extension popups over the page
/// itself (ChromeToolbarBubble, ChromiumDialog, ExtensionPopupPlacement).
///
/// The strip lies `edgeClearance` inside the window's top, left and right edges, not on them (#1711): a window over
/// an edge takes that edge's resize band from the window server, even one that ignores the mouse. On the top row the
/// pointer stayed an arrow over the top edge, 4 pt outside to 1 pt inside, where the other edges show the resize
/// cursor; only a press in the right spot still resized (measured on macOS 26.7 and reported on 27.3).
public enum PageHostStrip {
    public static let height: CGFloat = 1
    /// How far inside the window's top, left and right edges the strip lies: past AppKit's resize band (3 pt inside an
    /// edge) and the 3 pt around the strip that it takes.
    public static let edgeClearance: CGFloat = 8

    /// The strip over `window`, both in AppKit's screen coordinates (y up). A window too small to hold it clear of its
    /// edges keeps it on its top row.
    public static func frame(over window: CGRect) -> CGRect {
        let h = min(height, max(window.height, 0))
        let c = edgeClearance
        guard window.width > 2 * c, window.height > c + h else {
            return CGRect(x: window.minX, y: window.maxY - h, width: max(window.width, 0), height: h)
        }
        return CGRect(x: window.minX + c, y: window.maxY - c - h, width: window.width - 2 * c, height: h)
    }

    /// The strip over `window` for a host that can't be smaller than `minimum` (PageHostFit): as tall and as wide as
    /// that, its top and left where the strip's are.
    public static func frame(over window: CGRect, atLeast minimum: CGSize) -> CGRect {
        let strip = frame(over: window)
        let width = max(strip.width, minimum.width), height = max(strip.height, minimum.height)
        return CGRect(x: strip.minX, y: strip.maxY - height, width: width, height: height)
    }

    /// AppKit's resize band inside a window's edge, and how far around itself a window over that band takes it.
    public static let resizeBand: CGFloat = 3
    public static let takenAround: CGFloat = 3

    /// Whether `strip` leaves `window`'s top, left and right resize bands to it (#1711), both in AppKit's screen
    /// coordinates: inside the window and at least the band and what the strip takes away from each of those edges.
    public static func leavesResizeEdgesFree(_ strip: CGRect, in window: CGRect) -> Bool {
        let gap = resizeBand + takenAround
        return window.contains(strip) && window.maxY - strip.maxY >= gap && strip.minX - window.minX >= gap
            && window.maxX - strip.maxX >= gap
    }
}

/// How the page host strip gives way to a host whose own layout needs more room (crash-page-host-layout-loop, 1.0.3 on
/// macOS 27.4). AppKit grows a window to fit its constraints in the window's layout pass. The strip shrank the host
/// again from inside that pass, which asks for another pass, and AppKit stopped Cra once the passes outnumbered the
/// window's views. One per page host window, in AppKit's screen coordinates (y up).
///
/// A host between two Cra windows has no window (nil): the bridge takes it off one, lays it over the next one's frame
/// and then adds it there. Its own frame stands in for the window then, once: the strip over it is where the host
/// stays until something else moves it. Worked out again from the strip itself, a host with a `minimum` got another
/// frame every time, and each was a move that asked for the next until the stack ran out (crash-page-host-no-window,
/// 1.0.4).
public struct PageHostFit: Equatable {
    /// How many times in a row the host grows back over the same window before the strip keeps that size.
    public static let givesWayAfter = 2
    /// Growths further apart than this (seconds) are separate moves of Chrome's, not AppKit's layout insisting.
    public static let growthsWithin: Double = 1

    /// What the host's own layout keeps it at; zero until it has insisted.
    public private(set) var minimum: CGSize = .zero
    private var placed: CGRect?
    /// The window the strip was placed over; nil when the host had none.
    private var placedOver: CGRect?
    private var growths = 0
    private var grewAt: Double?

    public init() {}

    /// Whether the host's frame changed since the strip placed it while its window stayed where it was: something
    /// else changed it, perhaps AppKit from inside the host's layout pass, where changing it back starts the fight.
    /// Such a change is fitted on the next run loop turn.
    public func changedByOthers(host: CGRect, over window: CGRect?) -> Bool {
        guard let placed, placedOver == window else { return false }
        return host != placed
    }

    /// The frame to give the host now that it is at `host` over `window`, or nil to leave it: the strip, at least as
    /// large as the host's layout has insisted on. A host grown back `givesWayAfter` times within `growthsWithin`
    /// seconds over the same window keeps the size it grew to, in the direction it grew. With no window (nil) the host's
    /// own frame stands in for it, unless the strip already placed the host there.
    public mutating func frame(host: CGRect, over window: CGRect?, now: Double) -> CGRect? {
        if window == nil, host == placed { return nil }
        if let placed, placedOver == window, host != placed {
            let wider = host.width > placed.width, taller = host.height > placed.height
            if (wider || taller), host.width >= placed.width, host.height >= placed.height {
                let close = grewAt.map { now - $0 <= Self.growthsWithin } ?? false
                growths = close ? growths + 1 : 1
                grewAt = now
                if growths >= Self.givesWayAfter {
                    if wider { minimum.width = max(minimum.width, host.width) }
                    if taller { minimum.height = max(minimum.height, host.height) }
                    growths = 0
                    grewAt = nil
                }
            }
        }
        let target = PageHostStrip.frame(over: window ?? host, atLeast: minimum)
        placed = target
        placedOver = window
        return host == target || target.isEmpty ? nil : target
    }
}

/// Where the link status bubble's panel goes over the focused page: just the bubble's strip at
/// the page's bottom left, not the whole page. A page-sized clear panel was the window
/// screenshot apps took over the page (#346). Once the preview shows the whole address
/// (`LinkPreviewExpansion`) the strip runs the page's width, as Arc's capsule grows past its usual width.
public enum StatusBubbleStrip {
    public static let maxWidth: CGFloat = 540
    public static let height: CGFloat = 34

    /// The strip in `page`'s coordinates, which run up from the bottom left (AppKit's).
    public static func frame(inPage page: CGRect, expanded: Bool = false) -> CGRect {
        CGRect(x: page.minX, y: page.minY, width: max(0, expanded ? page.width : min(maxWidth, page.width)),
               height: max(0, min(height, page.height)))
    }
}
