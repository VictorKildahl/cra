import CoreGraphics
import Foundation

/// Whether a browser window that macOS calls not visible is really out of sight, for Arc's automatic
/// Picture in Picture of an occluded window (#117). On macOS 27.2.1 a window left on a second display,
/// with nothing in front of it, sent its video to Picture in Picture as soon as another app became
/// active on the first display (#533); on 26 its occlusion state stayed visible. So the windows in front
/// decide: other windows that are drawn (alpha above 0) must cover all of it between them. The window's
/// own parts never count: its child windows and Chrome's page host windows, which lay over all of it
/// with alpha 0 in 0.1.48 and are a 1 pt strip along its top since #346. A window that isn't on screen (minimised, the app hidden, another desktop)
/// is out of sight, and so is one that lies off every display but a sliver: AeroSpace's workspaces park the windows of
/// the ones left in a corner of the display, 1 pt of them showing. Frames are in one coordinate space (CGWindowList's).
public enum WindowCoverage {
    public struct Above: Sendable, Equatable {
        public var frame: CGRect
        public var alpha: Double
        public var isOwnPart: Bool

        public init(frame: CGRect, alpha: Double, isOwnPart: Bool) {
            self.frame = frame
            self.alpha = alpha
            self.isOwnPart = isOwnPart
        }
    }

    /// Strips narrower than this are left out: a window's shadow, a rounding of its frame, or the few points a window
    /// manager's tiles leave of Cra past the app in front (#1043, stanlyliao: an 8 pt strip at the top kept Picture in
    /// Picture from starting). Nothing a video is watched through. 2 pt until Victor chose 12 on 14 Dec 2026.
    static let sliver: CGFloat = 12

    /// `displays`: the displays' bounds; only the part of the window on them can be seen. None given, all of it counts.
    public static func isCovered(frame: CGRect, onScreen: Bool, above: [Above], displays: [CGRect] = []) -> Bool {
        guard onScreen else { return true }
        return leftInSight(frame: frame, above: above, displays: displays).isEmpty
    }

    /// The parts of the window on the displays that no drawn window of another app lies over.
    static func leftInSight(frame: CGRect, above: [Above], displays: [CGRect]) -> [CGRect] {
        var left = shown(frame.standardized, on: displays)
        for w in above where !w.isOwnPart && w.alpha > 0 {
            left = left.flatMap { subtract(w.frame.standardized, from: $0) }
            if left.isEmpty { break }
        }
        return left
    }

    /// The parts of `frame` on the displays, without slivers; all of it when no displays are given. Empty for a window
    /// that AeroSpace parked in a corner of the display (1 pt of it showing) when its workspace was left.
    static func shown(_ frame: CGRect, on displays: [CGRect]) -> [CGRect] {
        guard !displays.isEmpty else { return [frame] }
        return displays.map { frame.intersection($0.standardized) }
            .filter { !$0.isNull && $0.width >= sliver && $0.height >= sliver }
    }

    /// What is left of `r` with `cut` taken out: up to four rectangles, without slivers.
    static func subtract(_ cut: CGRect, from r: CGRect) -> [CGRect] {
        let i = r.intersection(cut)
        guard !i.isNull, i.width > 0, i.height > 0 else { return [r] }
        let parts = [
            CGRect(x: r.minX, y: r.minY, width: r.width, height: i.minY - r.minY),          // above the cut
            CGRect(x: r.minX, y: i.maxY, width: r.width, height: r.maxY - i.maxY),          // below it
            CGRect(x: r.minX, y: i.minY, width: i.minX - r.minX, height: i.height),         // beside it, left
            CGRect(x: i.maxX, y: i.minY, width: r.maxX - i.maxX, height: i.height),         // and right
        ]
        return parts.filter { $0.width >= sliver && $0.height >= sliver }
    }

    // MARK: The window server's list

    /// One window as `CGWindowListCopyWindowInfo` describes it (keys `kCGWindowNumber`,
    /// `kCGWindowOwnerPID`, `kCGWindowBounds`, `kCGWindowAlpha`, `kCGWindowIsOnscreen`). The list leaves
    /// out `kCGWindowIsOnscreen` for a window that isn't on screen, and the alpha of none is 1.
    /// `owner` (`kCGWindowOwnerName`) and `layer` (`kCGWindowLayer`) only name a window in a readout.
    public struct Listed: Sendable, Equatable {
        public var number: Int
        public var ownerPID: Int32
        public var frame: CGRect
        public var alpha: Double
        public var onScreen: Bool
        public var owner: String
        public var layer: Int

        public init(number: Int, ownerPID: Int32, frame: CGRect, alpha: Double, onScreen: Bool, owner: String = "", layer: Int = 0) {
            self.number = number
            self.ownerPID = ownerPID
            self.frame = frame
            self.alpha = alpha
            self.onScreen = onScreen
            self.owner = owner
            self.layer = layer
        }

        public init?(_ info: [String: Any]) {
            guard let number = Self.int(info["kCGWindowNumber"]), let pid = Self.int(info["kCGWindowOwnerPID"]),
                  let b = info["kCGWindowBounds"] as? [String: Any],
                  let x = Self.double(b["X"]), let y = Self.double(b["Y"]),
                  let w = Self.double(b["Width"]), let h = Self.double(b["Height"]) else { return nil }
            self.number = number
            ownerPID = Int32(truncatingIfNeeded: pid)
            frame = CGRect(x: x, y: y, width: w, height: h)
            alpha = Self.double(info["kCGWindowAlpha"]) ?? 1
            onScreen = info["kCGWindowIsOnscreen"] as? Bool ?? false
            owner = info["kCGWindowOwnerName"] as? String ?? ""
            layer = Self.int(info["kCGWindowLayer"]) ?? 0
        }

        private static func int(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? Int) }
        private static func double(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? Double) }
    }

    /// What the window server says about a window, for the decision and `cra://debug?windowCoverage=1`.
    public struct Reading: Sendable, Equatable {
        public var covered: Bool
        public var onScreen: Bool
        /// Windows in front of it on screen, its own parts among them, and those drawn with alpha 0.
        public var inFront: Int
        public var ownParts: Int
        public var seeThrough: Int
        /// Other apps' windows in front that overlap it and can be seen, as "Owner@layer", for the readout:
        /// on Nightly's runners Cra's window was covered while a scenario expected nothing in front (#533).
        public var overlapping: [String]
        /// Listed on screen, but nothing more than a sliver of it lies on a display (AeroSpace's parked windows).
        public var offDisplays: Bool

        public init(covered: Bool, onScreen: Bool, inFront: Int, ownParts: Int, seeThrough: Int, overlapping: [String] = [],
                    offDisplays: Bool = false) {
            self.covered = covered
            self.onScreen = onScreen
            self.inFront = inFront
            self.ownParts = ownParts
            self.seeThrough = seeThrough
            self.overlapping = overlapping
            self.offDisplays = offDisplays
        }

        public var summary: String {
            guard onScreen else { return "not on screen, covered" }
            guard !offDisplays else { return "on screen but off the displays, covered" }
            let others = overlapping.isEmpty ? "" : ", over it: \(overlapping.joined(separator: " "))"
            return "on screen, \(inFront) in front (\(ownParts) own parts, \(seeThrough) see-through), \(covered ? "covered" : "not covered")\(others)"
        }
    }

    /// How the window went out of sight, which decides what brings its video home. Covered by another app, or off screen
    /// (another desktop, the Dock): Arc's way, once the window is key again (#117). Off screen, also once it is back in
    /// sight with the keyboard in the video's own window: a click on that window or a resize on the other desktop gave it
    /// the keyboard, and it kept it on the way back, so the browser window never became key (#2394). Off the displays
    /// (AeroSpace parked it when its workspace was left): also as soon as it is back in sight, key or not, because
    /// switching back to that workspace can focus another app's window beside Cra's.
    public enum Leaving: Sendable, Equatable {
        case covered, offScreen, offDisplays

        public init(_ reading: Reading) { self = !reading.onScreen ? .offScreen : reading.offDisplays ? .offDisplays : .covered }

        /// Whether the video comes home with the window not key, by what the window server shows now.
        /// `videoWindowHasKeys`: the video's Picture in Picture window has the keyboard.
        public func comesHomeWithoutKey(now: Reading, videoWindowHasKeys: Bool = false) -> Bool {
            guard now.onScreen, !now.offDisplays, !now.covered else { return false }
            return switch self {
            case .covered: false
            case .offScreen: videoWindowHasKeys
            case .offDisplays: true
            }
        }
    }

    /// The Dock's process, as `kCGWindowOwnerName` names it (not localized, so never through L10n).
    static let dockOwner = "Dock"
    /// The process that draws Mission Control since macOS 27, and Stage Manager.
    static let windowManagerOwner = "WindowManager"

    /// Mission Control or App Exposé is up: the Dock lays its own windows over every display, one at layer 18
    /// spanning the display (measured 23 Nov 2026, and still so on macOS 26.7; at other times the Dock has only its wallpaper
    /// and, unless it hides, its layer-20 window). On macOS 27 the windows are WindowManager's: one at layer 19
    /// spanning the display while it is open, and one at layer 1500 as it closes on the window picked (measured on
    /// 27.0.1, 24 Dec 2026, 5 of 5 picks; #2596). A full-screen window is then "not visible" and not on screen,
    /// although it is right there in the Mission Control grid: it isn't out of sight yet, and automatic Picture
    /// in Picture waits until Mission Control closes (#698). `onScreen`: `CGWindowListCopyWindowInfo` of every
    /// on-screen window.
    public static func missionControlShowing(_ onScreen: [[String: Any]]) -> Bool {
        onScreen.lazy.compactMap(Listed.init).contains {
            ($0.owner == dockOwner && $0.layer == missionControlLayer
                || $0.owner == windowManagerOwner && windowManagerMissionControlLayers.contains($0.layer))
                && $0.frame.width >= 400 && $0.frame.height >= 300
        }
    }

    /// Windows from the Dock's layer (kCGDockWindowLevel) up: the Dock, Notification Centre (21), the menu bar and its
    /// items (24, 25), pop-up menus and overlays (101, 102) and apps' full-display HUDs (1000). The list gives most of
    /// them alpha 1 over a whole display although they draw almost nothing there, so they counted as covering Cra's
    /// window: ⌘F, whose find bar takes the keys, sent a playing video to Picture in Picture (#1122). Apps' windows,
    /// normal (0), floating (3) or modal (8), are on lower layers, and those still cover.
    static let overlayLayer = 20

    /// WindowManager's windows are clear too: Mission Control's lie over the whole display while Cra's window is in its grid.
    static func coversNothing(_ w: Listed) -> Bool { w.owner == dockOwner || w.owner == windowManagerOwner || w.layer >= overlayLayer }

    /// The layer of the Dock's window that spans a display while Mission Control or App Exposé is up.
    static let missionControlLayer = 18
    /// WindowManager's, on macOS 27: while it is open, and as it closes.
    static let windowManagerMissionControlLayers: Set<Int> = [19, 1500]

    /// A window that went off screen while not key waits before its video goes to Picture in Picture (#698):
    /// macOS calls a window not visible as Mission Control starts to open, about 0.7 s before the Dock's windows
    /// are listed (macOS 26, 23 Nov 2026). Asked every `interval`: the window is out of sight once it has stayed
    /// off screen for `settleTicks` asks with no Mission Control, which also covers Mission Control closing on
    /// another desktop or window. Back on screen or key, the wait just ends (the app stops asking).
    /// Asking again after the window lost key (#1043). The app that takes over may order its window in front a moment
    /// after Cra hears of it, and macOS 26 may keep calling Cra's window visible under it, so one look as the window
    /// loses key, or as macOS reports its occlusion, often found nothing in front and nothing looked again: the video
    /// kept playing behind. The windows in front are read again at these times after the window lost key, until it is
    /// key again, out of sight, or the last one has passed.
    public struct Recheck: Sendable, Equatable {
        public static let delays: [TimeInterval] = [0.3, 0.8, 1.6, 3, 5]
        public private(set) var attempt = 0

        public init() {}

        /// When to look next after a look that found the window still in sight; nil once every look has been made.
        public mutating func next() -> TimeInterval? {
            guard attempt < Self.delays.count else { return nil }
            defer { attempt += 1 }
            return Self.delays[attempt] - (attempt == 0 ? 0 : Self.delays[attempt - 1])
        }

        /// Whether a look decides the window is out of sight: not key, the screen not locked, Cra not hidden, and the
        /// windows in front cover all of it, whatever macOS's occlusion state says (it can stay visible on macOS 26).
        /// A hidden app's window isn't on screen, but ⌘H isn't leaving the tab: it sent a playing video to Picture in
        /// Picture (#1126). Arc 1.171 opened nothing when hidden while another app was active (#117); ⌘H on an active
        /// Arc wasn't measured.
        public static func leaves(key: Bool, screenLocked: Bool, appHidden: Bool = false, covered: Bool) -> Bool {
            !key && !screenLocked && !appHidden && covered
        }
    }

    public struct OffScreenWait: Sendable, Equatable {
        public static let interval: TimeInterval = 0.25
        public static let settleTicks = 2

        public enum Step: Sendable, Equatable {
            /// Keep asking.
            case wait
            /// Mission Control or App Exposé came up: keep asking until it closes (said once, for the log).
            case missionControl
            /// Off screen and no Mission Control for long enough: the window is out of sight.
            case outOfSight
        }

        public private(set) var sawMissionControl = false
        private var quiet = 0

        public init() {}

        public mutating func tick(missionControl: Bool) -> Step {
            if missionControl {
                quiet = 0
                if sawMissionControl { return .wait }
                sawMissionControl = true
                return .missionControl
            }
            quiet += 1
            return quiet >= Self.settleTicks ? .outOfSight : .wait
        }
    }

    /// Whether the user is working in the window, so that a window lying over all of it can only be clear: an app's
    /// overlay over the whole display (window borders, a screen dimmer, drawing on the screen) on a layer apps' windows
    /// use. The list gives it alpha 1 though it draws nothing there, so once a menu bar item or a launcher's panel took
    /// the keys, Cra's window counted as covered and its video went to Picture in Picture with Cra still in front
    /// (Discord, 24 Dec 2026). `visible`: macOS's occlusion state, which knows a clear window from a solid one.
    /// `behindAppInUse`: Cra came forward for a press on Picture in Picture's window only (#741).
    public static func inUse(key: Bool, appActive: Bool, visible: Bool, behindAppInUse: Bool) -> Bool {
        key && appActive && visible && !behindAppInUse
    }

    /// One captured window server list and display layout, shared between `reading` and `detail()` so
    /// one check does not query CGWindowListCopyWindowInfo and CGGetActiveDisplayList twice.
    public struct Snapshot: Sendable, Equatable {
        private let own: Listed?
        private let listed: [Listed]
        private let above: [Above]
        private let pid: Int32
        private let displays: [CGRect]
        private let clear: Set<Int>
        public let reading: Reading

        /// `clear`: the windows Cra's window was used through (`usedThrough`): they cover nothing.
        public init(window: [String: Any]?, inFront: [[String: Any]], pid: Int32, displays: [CGRect] = [],
                    clear: Set<Int> = [], isOwnPart: (Int) -> Bool) {
            self.pid = pid
            self.displays = displays
            self.clear = clear
            guard let own = window.flatMap(Listed.init) else {
                self.own = nil
                self.listed = []
                self.above = []
                self.reading = Reading(covered: true, onScreen: false, inFront: 0, ownParts: 0, seeThrough: 0)
                return
            }
            let listed = inFront.compactMap(Listed.init)
            let above = listed.map { w in
                // The Dock's window spans its whole display and is clear apart from the Dock itself: on Nightly's runners
                // it was over Cra's window, which then counted as covered and sent its video away (#533). It covers nothing,
                // and nor does any window from its layer up (#1122).
                Above(frame: w.frame, alpha: coversNothing(w) || clear.contains(w.number) ? 0 : w.alpha, isOwnPart: w.ownerPID == pid && isOwnPart(w.number))
            }
            let overlapping = listed.filter { $0.ownerPID != pid && $0.alpha > 0 && !coversNothing($0) && !clear.contains($0.number) && $0.frame.intersects(own.frame) }
                .map { "\($0.owner.isEmpty ? "pid \($0.ownerPID)" : $0.owner)@\($0.layer)" }
            self.own = own
            self.listed = listed
            self.above = above
            self.reading = Reading(covered: isCovered(frame: own.frame, onScreen: own.onScreen, above: above, displays: displays),
                                   onScreen: own.onScreen, inFront: above.count, ownParts: above.filter(\.isOwnPart).count,
                                   seeThrough: above.filter { $0.alpha <= 0 }.count, overlapping: overlapping,
                                   offDisplays: own.onScreen && !displays.isEmpty && shown(own.frame.standardized, on: displays).isEmpty)
        }

        /// The other windows, by number, that alone lie over all that shows of the window on a display. Asked while the
        /// window is in use (`inUse`), these are clear, whatever alpha the list gives them: the next looks leave them out.
        public var usedThrough: [Listed] {
            guard let own, own.onScreen else { return [] }
            let parts = shown(own.frame.standardized, on: displays)
            return zip(listed, above).filter { w, a in
                !a.isOwnPart && !coversNothing(w) && w.alpha > 0
                    && parts.contains { subtract(w.frame.standardized, from: $0).isEmpty }
            }.map(\.0)
        }

        public func detail() -> String {
            guard let own else { return "window not listed" }
            func text(_ r: CGRect) -> String {
                let r = r.standardized
                return String(format: "%g,%g %gx%g", r.minX, r.minY, r.width, r.height)
            }
            let left = leftInSight(frame: own.frame, above: above, displays: displays).sorted { $0.width * $0.height > $1.width * $1.height }
            let leftText = left.first.map { text($0) + (left.count > 1 ? " +\(left.count - 1) more" : "") } ?? "none"
            let over = listed.filter { $0.ownerPID != pid && $0.alpha > 0 && !coversNothing($0) && !clear.contains($0.number) && $0.frame.intersects(own.frame) }
                .map { "\($0.owner.isEmpty ? "pid \($0.ownerPID)" : $0.owner)@\($0.layer) \(text($0.frame))" }
            return "window \(text(own.frame)), left in sight: \(leftText), over it: \(over.isEmpty ? "nothing" : over.joined(separator: " "))"
        }
    }

    /// `window`: the window's own entry, nil when the window server has none (then it counts as out of
    /// sight, as macOS said). `inFront`: the on-screen windows above it. `isOwnPart` is asked only for
    /// this process's windows, by window number. `displays`: the active displays' bounds (none: the whole frame counts).
    public static func read(window: [String: Any]?, inFront: [[String: Any]], pid: Int32, displays: [CGRect] = [],
                            clear: Set<Int> = [], isOwnPart: (Int) -> Bool) -> Reading {
        Snapshot(window: window, inFront: inFront, pid: pid, displays: displays, clear: clear, isOwnPart: isOwnPart).reading
    }

    /// For cra.log beside the summary (#1043): the window's frame, what is left of it in sight (the largest part, and how
    /// many more), and the frames of the other apps' drawn windows over it, e.g. "window 0,33 1728x1084, left in sight:
    /// 0,33 1728x8, over it: Orca@0 0,41 1728x1076". A window reported fully covered yet "not covered" names its strip.
    public static func detail(window: [String: Any]?, inFront: [[String: Any]], pid: Int32, displays: [CGRect] = [],
                              isOwnPart: (Int) -> Bool) -> String {
        Snapshot(window: window, inFront: inFront, pid: pid, displays: displays, isOwnPart: isOwnPart).detail()
    }
}
