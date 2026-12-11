import Foundation

/// Cra in front for its Picture in Picture window (#741).
///
/// macOS gives a trackpad pinch only to the app in front: with another app in front, a pinch over the window went
/// nowhere (a probe app, 24 Nov 2026: no pinch event reached a background app's window, its app-wide monitors or a
/// global monitor; brought forward, every one did). Arc 1.173.1 is the same: a pinch over its window does nothing
/// until a click on the window brings Arc forward (its menu bar shows Arc), and then it resizes. Cra's window is a
/// non-activating panel (#206), so a click left Cra in the background and the pinch still went nowhere. Now a press
/// on the window brings Cra forward, as Arc's does, without its browser windows: they stay behind the app the user
/// was in, as does every other window of Cra's that app covers (Settings, #1411), and one that AppKit gives the keyboard
/// as Cra comes forward isn't the user in it, so an automatic Picture in Picture's video stays out. That holds until the
/// user uses another of Cra's windows or Cra goes behind again.
///
/// Except with a browser window on another Space (Cra in full screen there, the desktop on screen, #1275): macOS takes
/// an app that comes forward to the Space of its window, whatever window has the keyboard or main by then (probe, 6 Dec
/// 2026: the overlay key and main within a turn of the activation, the switch still came 0.3 s later), so the press
/// took the user back to the video's tab with the video still in Picture in Picture. There the press leaves Cra behind.
public struct PictureInPictureFront: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        /// Bring Cra forward now, for the window.
        case comeForward
        /// Cra is in front already: the press only gives the window the keyboard, for the playback keys (#886).
        case none
        /// Cra stays behind: coming forward would take the user to a browser window's Space (#1275).
        case stayBehind
    }

    /// Cra is in front for the window only: none of its other windows is in use.
    public private(set) var inFrontForWindow = false

    /// Cra is coming forward for the window: from the press until the activation has landed.
    public private(set) var comingForward = false

    public init() {}

    /// On ordinary desktops, honor the existing Mission Control setting without changing it.
    /// Full-screen windows retain the stricter protection: they previously pulled Cra back even
    /// after the PiP was made key. An unset preference means macOS's default (switch spaces).
    public static func preventsPiPActivation(hasWindowOnAnotherSpace: Bool, hasFullscreenWindowOnAnotherSpace: Bool,
                                             switchesSpaceOnActivation: Bool?, leftButton: Bool) -> Bool {
        guard hasWindowOnAnotherSpace else { return false }
        return !leftButton || hasFullscreenWindowOnAnotherSpace || switchesSpaceOnActivation != false
    }

    /// A press on the window (its video or its controls). `browserWindowElsewhere`: one of Cra's browser windows is open
    /// on another Space.
    public mutating func pressed(craActive: Bool, browserWindowElsewhere: Bool = false) -> Step {
        guard !craActive else { return .none }
        guard !browserWindowElsewhere else { return .stayBehind }
        inFrontForWindow = true
        comingForward = true
        return .comeForward
    }

    /// A click or a key in another of Cra's windows: the user is using Cra.
    public mutating func craUsed() {
        inFrontForWindow = false
        comingForward = false
    }

    /// Cra went behind another app.
    public mutating func craLeft() {
        inFrontForWindow = false
        comingForward = false
    }

    /// The activation has landed and the window has the keyboard, so it is the focused window by AppKit's own answer.
    public mutating func landed() {
        comingForward = false
    }

    /// Cra came forward some other way (⌘⇥, the Dock) with a video in Picture in Picture and a browser window on another
    /// Space (Cra in full screen there): whether Cra brings that window forward, as macOS does for an app with no window
    /// on the Space on screen (#1280). The Picture in Picture window is on every Space, so macOS counted it as Cra's
    /// window there and left the desktop on screen: Cra was the app in front with its browser window out of sight, and
    /// the video stayed out (WebKit's grew to the size of its page on that desktop). Not for a press on the Picture in
    /// Picture window (#1275: the pointer is down as Cra comes forward for it), not while Cra came forward for that
    /// window, and not with another of Cra's windows on screen (a Little Window), where macOS has the right window.
    public func raisesBrowserWindowComingForward(videoOut: Bool, pointerDown: Bool, craWindowOnScreen: Bool,
                                                 browserWindowElsewhere: Bool) -> Bool {
        videoOut && !pointerDown && !inFrontForWindow && !craWindowOnScreen && browserWindowElsewhere
    }

    /// Whether one of Cra's windows is its window on the Space on screen, for raisesBrowserWindowComingForward: shown on
    /// that Space, one AppKit can make main, and not the Picture in Picture window, which is on every Space. Panels (a
    /// command bar, a menu) don't count, but a Little Window does: it is a panel so it can open over another app's
    /// full-screen Space (#186). Counted as none, a link from another app opened Little Cra there with a video out, Cra
    /// brought its browser window forward as it came forward, and macOS left the Little Window for that window's Space.
    public static func isCraWindowOnScreen(shown: Bool, onActiveSpace: Bool, takesMain: Bool, panel: Bool,
                                           littleWindow: Bool, pictureInPicture: Bool) -> Bool {
        shown && onActiveSpace && takesMain && !pictureInPicture && (!panel || littleWindow)
    }

    /// One of Cra's windows as Cra comes forward for the Picture in Picture window.
    public struct OwnWindow: Equatable, Sendable {
        public var number: Int
        /// Ordered in and not see-through.
        public var shown: Bool
        /// A child window or a sheet: it goes with the window it is on.
        public var attached: Bool
        /// It can be the key or the main window, which AppKit raises as its app comes forward.
        public var takesKeys: Bool

        public init(number: Int, shown: Bool, attached: Bool, takesKeys: Bool) {
            self.number = number
            self.shown = shown
            self.attached = attached
            self.takesKeys = takesKeys
        }
    }

    /// A window that goes out of sight while Cra comes forward, and the other app's window it goes back just behind.
    public struct Behind: Equatable, Sendable {
        public var window: Int
        public var anchor: Int

        public init(window: Int, anchor: Int) {
            self.window = window
            self.anchor = anchor
        }
    }

    /// Which of Cra's windows go out of sight while it comes forward: every one another app's window covers, not only
    /// the browser windows (Settings came up over the app the user was in, #1411), and one of Cra's over such a window
    /// and behind the same app, which would otherwise end up under it. In the order they go back: the backmost first,
    /// so each lands over those before it. `stack`: the window server's list, front to back.
    /// `displays`: the displays' bounds, in the stack's coordinates. A window off every one but a sliver stays where it
    /// is: AeroSpace parks the windows of a workspace left that way, and counts one ordered out as closed, then puts it
    /// on the workspace in use when it comes back. None given, every window counts as on a display.
    public static func putBehind(_ windows: [OwnWindow], stack: [StackedWindow], pid: Int32, displays: [CGRect] = []) -> [Behind] {
        let places = windows.filter { $0.shown && !$0.attached && $0.takesKeys }
            .compactMap { w in stack.firstIndex { $0.number == w.number } }
            .filter { !WindowCoverage.shown(stack[$0].bounds.standardized, on: displays).isEmpty }
        var anchors: [Int: Int] = [:]   // Cra's window's place in the stack: its anchor
        for place in places.sorted(by: >) {
            if let anchor = LittleWindowRaise.anchor(for: stack[place].number, in: stack, pid: pid) {
                anchors[place] = anchor
            } else if let under = anchors.keys.sorted().first(where: { under in
                under > place && stack[under].bounds.intersects(stack[place].bounds)
                    && stack[..<place].contains { $0.number == anchors[under] }
            }) {
                anchors[place] = anchors[under]
            }
        }
        // Front to back, no window goes back behind an app's window nearer the front than the one over it does, or the
        // two would swap places.
        var deepest = (place: 0, anchor: 0)
        for place in anchors.keys.sorted() {
            guard let anchor = anchors[place], let at = stack.firstIndex(where: { $0.number == anchor }) else { continue }
            if at < deepest.place { anchors[place] = deepest.anchor } else { deepest = (at, anchor) }
        }
        return anchors.sorted { $0.key > $1.key }.map { Behind(window: stack[$0.key].number, anchor: $0.value) }
    }

    /// Whether a browser window taking the keyboard means the user is back in it (its tab's automatic Picture in
    /// Picture video comes home then). Not while Cra came forward for the window only.
    public var browserKeyIsUse: Bool { !inFrontForWindow }

    /// Whether accessibility clients get the Picture in Picture window as Cra's focused window: while Cra comes forward
    /// for it. Otherwise they got the browser window AppKit still counts as focused, and AeroSpace, which follows the
    /// focused window of the app that comes forward, took the user to that window's workspace on a press. Only until the
    /// activation lands: the window has the keyboard then, and a browser window focused after that is AppKit's answer.
    public var reportsWindowAsFocused: Bool { comingForward }
}
