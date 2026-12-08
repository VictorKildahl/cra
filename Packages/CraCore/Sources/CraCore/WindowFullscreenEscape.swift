import Foundation

/// The browser window's own full screen (the green button, ⌃⌘F, View ▸ Enter Full Screen): Arc's toast and its Esc,
/// its "Exit the current context. Such as closing a Peek window or exiting fullscreen." (#1398, manonstreet's Arc 1.175
/// and tonibiocic's Arc). A page's own full screen keeps its own rules (ExclusiveAccessNotice, KeyboardLockEscape).
///
/// - Going full screen, Arc says "To exit full screen, press ⎋." for a few seconds at the top right.
/// - Esc while a page has the keys is the page's first, as under a page's keyboard lock: the press shows
///   "[⎋] again to exit fullscreen", and a press while that shows leaves full screen.
/// - Esc that reaches the window (no page has the keys, the Library with no page) leaves full screen at once.
///
/// Esc only counts with none of ⇧⌃⌥⌘ (⇧⎋ can be Open Task Manager's, ⌘. is Stop Loading's), never a held key's
/// repeat, and never while a text field is being edited: the field keeps it.
public struct WindowFullscreenEscape: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// Not this rule's press: it goes where it went before.
        case pass
        /// The page has the press; show the "again" toast.
        case offerAgain
        /// The press leaves the window's full screen.
        case leave
    }

    private var again = KeyboardLockEscape()

    public init() {}

    /// The toast for the window going full screen: Arc's, unless a page's own full screen took the window there,
    /// which shows the page's toast itself (or none, ExclusiveAccessNotice.pageFullscreenToast).
    public static func enterToast(forPage: Bool) -> ExclusiveAccessNotice.Toast? { forPage ? nil : .exitFullscreen }

    /// A key press at `time` (the event's timestamp, seconds). `windowFullscreen`: the browser window is full screen;
    /// `pageFullscreen`: a page's own full screen is up (its rules come first); `pageHasKeys`: the press goes to a page
    /// (else it reached the window); `editingText`: a text field of Cra's is being edited; `offerTime`: how long the
    /// "again" toast shows.
    public mutating func press(keyCode: UInt16, modifiers: UInt, isRepeat: Bool, at time: TimeInterval,
                               windowFullscreen: Bool, pageFullscreen: Bool, pageHasKeys: Bool, editingText: Bool,
                               offerTime: TimeInterval) -> Outcome {
        guard windowFullscreen, !pageFullscreen, !editingText, !isRepeat,
              PeekEscapePresses.isEscape(keyCode: keyCode, modifiers: modifiers) else { return .pass }
        guard pageHasKeys else {
            again.reset()
            return .leave
        }
        switch again.press(at: time, offerTime: offerTime) {
        case .exitFullscreen: return .leave
        case .offerAgain: return .offerAgain
        }
    }

    /// The window went in or out of full screen: the next press starts over.
    public mutating func reset() { again.reset() }
}
