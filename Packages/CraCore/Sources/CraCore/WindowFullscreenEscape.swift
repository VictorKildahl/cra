import Foundation

/// Esc in a browser window the user made full screen (the green button, ⌃⌘F, View ▸ Enter Full Screen), not a page's
/// own full screen (#1398). Cra said nothing on the way in, and Esc left only when it happened to reach AppKit's window.
///
/// Arc, from the issue (manonstreet's screenshot, tonibiocic's Arc, 8 Dec 2026):
/// - on the way in, "To exit full screen, press ⎋." shows for a few seconds (`entryToast`);
/// - with the Library open over a page, the first ⎋ closes the Library (LibraryEscape), and the window stays;
/// - then a ⎋ shows "[⎋] again to exit fullscreen" at the top right, and one more ⎋ while that shows leaves;
/// - with no page open, ⎋ in the Library leaves full screen at once.
///
/// Esc that something else uses never counts: a page's own use of it (preventDefault, a <dialog> or menu closing, an
/// editor or game, an input method dropping its marked text) keeps it, and only an Esc the page hands back unused
/// (`Origin.pageLeftIt`) shows the hint or leaves. So two quick presses closing two nested dialogs of a web app don't
/// leave full screen, and a used press clears the hint. Cra's own users keep theirs too: a text field being edited
/// (a rename, the Library's search, marked text), a menu, a popover, the Command Bar, Find, a Peek (its own window),
/// and a page's own full screen, whose Esc leaves only the page's (PageFullscreenWindow). The comments don't say
/// whether Arc's page hears the press that shows the hint; Cra's does. Times are event times in seconds.
public struct WindowFullscreenEscape: Equatable, Sendable {
    /// Where a press of Esc (with none of ⇧⌃⌥⌘) is.
    public enum Origin: Equatable, Sendable {
        /// On its way to the page, before the page sees it: the page has it first.
        case reachingPage
        /// The page left it alone and handed it back.
        case pageLeftIt
        /// Nothing in the window used it: it reached the window, or the Library's own view.
        case window
    }

    public enum Outcome: Equatable, Sendable {
        /// Not the window's: the press goes where it went before (a page, the Library, AppKit).
        case notMine
        /// Used up; show "[⎋] again to exit fullscreen".
        case offerAgain
        /// Used up; the press leaves the window's full screen.
        case exitFullscreen
        /// Used up, doing nothing: the window is on its way in or out of full screen, and another toggle would turn
        /// it back.
        case ignore
    }

    /// What the window shows when Esc comes.
    public struct Window: Equatable, Sendable {
        /// The window is in macOS full screen.
        public var fullscreen: Bool
        /// A page took the window full screen, or holds its own full screen in it: Esc is the page's.
        public var pageFullscreen: Bool
        /// The Library is in or on its way in.
        public var libraryShown: Bool
        /// A page is open in the window (not an empty window with only the sidebar or the Library).
        public var pageShown: Bool
        /// Between AppKit's will- and did-callbacks of entering or leaving full screen.
        public var transitioning: Bool
        /// One of Cra's text fields is being edited (a field with no use for Esc passes it on).
        public var editingText: Bool
        /// The "again" hint is still the toast on the screen: another toast (Copied Current URL, a download) took its
        /// place, or it went, and then a press offers again rather than leave.
        public var hintShown: Bool

        public init(fullscreen: Bool, pageFullscreen: Bool, libraryShown: Bool, pageShown: Bool, transitioning: Bool = false,
                    editingText: Bool = false, hintShown: Bool = true) {
            self.fullscreen = fullscreen
            self.pageFullscreen = pageFullscreen
            self.libraryShown = libraryShown
            self.pageShown = pageShown
            self.transitioning = transitioning
            self.editingText = editingText
            self.hintShown = hintShown
        }
    }

    /// The key cap and the words after it, as Arc's hint has them.
    public static let againKeys = KeyboardLockEscape.againKeys
    public static let againText = KeyboardLockEscape.againText

    /// Arc's toast when the window's full screen comes on: when the user put it there (⌃⌘F, the green button, the
    /// menu). None when a page took the window there (the page's own toast says it, #1373), nor when Cra put it back
    /// (`restored`: a launch or a return from the menu bar restoring it, #426, or a new window from a full-screen one).
    public static func entryToast(enteredForPage: Bool, restored: Bool) -> ExclusiveAccessNotice.Toast? {
        enteredForPage || restored ? nil : .exitFullscreen
    }

    private var offeredAt: TimeInterval?
    /// A press went to the page and hasn't come back unused (yet).
    private var withPage = false

    public init() {}

    /// A press of Esc with none of ⇧⌃⌥⌘ at `time`, from `origin`; `offerTime`: how long the "again" hint shows. A held
    /// key's repeat is never the window's.
    public mutating func press(at time: TimeInterval, offerTime: TimeInterval, isRepeat: Bool, origin: Origin, window: Window) -> Outcome {
        guard !window.pageFullscreen, !isRepeat else {
            if !isRepeat { offeredAt = nil }
            return .notMine
        }
        switch origin {
        case .reachingPage:
            // The page kept the press before this one (it never came back): that one was the page's, so the hint
            // it may have followed no longer counts.
            if withPage { offeredAt = nil }
            withPage = window.fullscreen && !window.transitioning
            return .notMine
        case .pageLeftIt:
            withPage = false
        case .window:
            // The page kept the press before this one: the hint it may have followed no longer counts, even when the
            // keys moved off the page (a click in the sidebar) before this press.
            if withPage { offeredAt = nil }
            withPage = false
        }
        if window.transitioning {
            offeredAt = nil
            return .ignore
        }
        guard window.fullscreen, !window.editingText else {
            if !window.fullscreen { offeredAt = nil }
            return .notMine
        }
        if window.libraryShown {
            offeredAt = nil
            // Over a page the Library closes first; with no page Arc leaves at once.
            return window.pageShown ? .notMine : .exitFullscreen
        }
        if let offeredAt, window.hintShown, time >= offeredAt, time - offeredAt <= offerTime {
            self.offeredAt = nil
            return .exitFullscreen
        }
        offeredAt = time
        return .offerAgain
    }

    /// The window went into or out of full screen: the next press starts over.
    public mutating func reset() {
        offeredAt = nil
        withPage = false
    }
}
