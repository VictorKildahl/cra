import CoreGraphics
import Foundation

/// A page closed so that it may ask first, as Chrome's ⌘W closes a tab: its `beforeunload` runs, and when it
/// wants to keep the page (something unsaved, after the user did something on it, as Chrome requires) Chrome
/// asks "Leave site?". Leave closes it, Cancel keeps it. A page without such a handler closes at once, as before.
///
/// The app starts the close with the DevTools protocol's `Page.close` on the page's own session (Chrome's
/// `DispatchBeforeUnload(TAB_CLOSE)`, the dialog shown as for any page) and feeds this what follows: the
/// protocol's `Page.javascriptDialogOpening` / `Page.javascriptDialogClosed`, the page closing, and its timer.
/// It says what to do: bring the page back (Cancel), finish (the page is gone), or close it outright (it never
/// answered). GitHub #944: Arc asks this way when a Peek closes, and Cancel brings the Peek back.
public struct PageCloseQuestion: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// `Page.close` sent: the page's beforeunload runs.
        case waiting
        /// "Leave site?" is showing.
        case asking
        /// Leave: the page's unload runs, and Chrome closes it.
        case leaving
        /// Cancel: the page stays.
        case stayed
        /// The page is gone.
        case closed
        /// It never answered: closed outright, without asking.
        case forced
    }

    public enum Event: Equatable, Sendable {
        /// `Page.javascriptDialogOpening`, with its `type` ("beforeunload", "alert", …).
        case dialogOpened(type: String)
        /// `Page.javascriptDialogClosed`: `accepted` is Leave.
        case dialogClosed(accepted: Bool)
        /// The page closed (the bridge's -browserDidClose:).
        case pageClosed
        /// `Page.close` failed (no page, a page already being torn down).
        case failed
        /// `timeout` passed in the state it was given for.
        case timedOut
    }

    public enum Effect: Equatable, Sendable {
        case none
        /// Cancel: show the page again as it was.
        case stay
        /// The page closed itself: finish what closing it does.
        case finish
        /// Close it outright (the close that never asks), then finish.
        case force
    }

    public private(set) var state: State = .waiting

    public init() {}

    /// Whether the page still has a say: its question isn't over.
    public var isOpen: Bool { state == .waiting || state == .asking || state == .leaving }

    /// How long the current state may last before the page is closed outright; nil while the question is up
    /// (it waits for the user) or once it's over. Chrome ends a beforeunload that doesn't answer after 0.5 s and
    /// an unload after another 0.5 s (RenderFrameHostImpl's kUnloadTimeout), so a page that is still there after
    /// these never got the close.
    public var timeout: TimeInterval? {
        switch state {
        case .waiting: Self.answerTimeout
        case .leaving: Self.leaveTimeout
        case .asking, .stayed, .closed, .forced: nil
        }
    }

    public static let answerTimeout: TimeInterval = 3
    public static let leaveTimeout: TimeInterval = 5

    public mutating func handle(_ event: Event) -> Effect {
        guard isOpen else { return .none }
        switch (state, event) {
        case (_, .pageClosed):
            state = .closed
            return .finish
        case (.waiting, .dialogOpened(let type)) where type == "beforeunload":
            state = .asking
            return .none
        case (.asking, .dialogClosed(let accepted)):
            state = accepted ? .leaving : .stayed
            return accepted ? .none : .stay
        case (.waiting, .failed), (.waiting, .timedOut), (.leaving, .timedOut):
            state = .forced
            return .force
        default:
            return .none
        }
    }

    /// What a `Page.javascriptDialogOpening` / `Page.javascriptDialogClosed` event says, from its method and
    /// params JSON; nil for any other event.
    public static func event(method: String, params: String) -> Event? {
        let json = params.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        switch method {
        case "Page.javascriptDialogOpening":
            return .dialogOpened(type: json?["type"] as? String ?? "")
        case "Page.javascriptDialogClosed":
            return .dialogClosed(accepted: json?["result"] as? Bool ?? false)
        default:
            return nil
        }
    }
}

/// A Peek the user closes (Close, ⌘W, Esc, a click outside, a swipe) asks first when its page wants to, as Arc's
/// does (GitHub #944, the reporter's recording of Arc 1.174): the Peek closes as always, "Leave site?" comes
/// up over the page behind it, and Cancel brings the Peek back, its page as it was. Closes that aren't the
/// user's (Expand, Add to Split, its tab gone, its window closing) never ask.
public enum PeekCloseQuestion {
    /// Whether this close asks its page first: a Peek with a page, closed by the user while it is on screen.
    public static func asks(hasPage: Bool, hasBrowser: Bool, parked: Bool) -> Bool {
        hasPage && hasBrowser && !parked
    }

    /// Where the Peek grows back from after Cancel: Arc's opens again out of the pointer (on Cancel's button),
    /// not out of the link it first opened from. In the reporter's recording (53 fps) "Leave site?" fades in 6
    /// frames, then the card's first frame is a sliver centred on the pointer and it has its full frame 5 frames
    /// later, eased out: Peek's own opening motion (PeekLayout.opening), from a dot. `pointer` and `area` in the
    /// same coordinates; a pointer outside the area (the sidebar, off the window) grows it from the area's middle.
    public static func returnSource(pointer: CGPoint?, area: CGRect) -> CGRect {
        let p = pointer.flatMap { area.contains($0) ? $0 : nil } ?? CGPoint(x: area.midX, y: area.midY)
        return CGRect(x: p.x - returnDot / 2, y: p.y - returnDot / 2, width: returnDot, height: returnDot)
    }

    /// The dot it grows out of (the first frame of Arc's, about 4 pt).
    public static let returnDot: CGFloat = 4
}

/// A tab the user closes (⌘W, the row's ✕, a menu's Close Tab or Archive Tab) asks its page first when the page
/// wants to keep the user, as Arc 1.174's ⌘W does (measured 30 Nov 2026: its "Leave site?" sheet, and the tab stays
/// until OK; GitHub #944). The pages asked are the ones the close ends: a Today tab's own, a pinned tab's panes when
/// it unloads, none when a Favorite is only deselected and keeps its page. Only pages that are loaded are asked.
public enum TabCloseQuestion {
    public static func pages(tab: UUID, pinned: Bool, unloads: Bool, panes: [UUID], loaded: (UUID) -> Bool) -> [UUID] {
        if !pinned { return loaded(tab) ? [tab] : [] }
        return unloads ? panes.filter(loaded) : []
    }
}
