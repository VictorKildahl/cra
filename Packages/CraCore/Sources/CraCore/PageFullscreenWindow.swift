/// A main window's full screen for a page's own (a video's full-screen button, requestFullscreen), as in Arc
/// and Chrome: the window goes full screen with the page, and comes back when the page leaves it (Esc, the
/// player's button, or its tab closing with ⌘W, #636). A window the user had made full screen first stays.
public struct PageFullscreenWindow: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case stay, enter, leave
    }

    /// The window is full screen because a page asked: it is not remembered for the next launch (#426).
    public private(set) var enteredForPage = false

    public init() {}

    /// A page in the window went in or out of its full screen. `closing`: the window is closing or being put
    /// in the menu bar, which takes it out of full screen itself.
    public mutating func page(fullscreen: Bool, windowFullscreen: Bool, closing: Bool) -> Step {
        if fullscreen {
            guard !windowFullscreen, !closing else { return .stay }
            enteredForPage = true
            return .enter
        }
        guard enteredForPage, windowFullscreen, !closing else { return .stay }
        enteredForPage = false
        return .leave
    }

    /// The window left full screen, however it did.
    public mutating func windowLeftFullScreen() { enteredForPage = false }

    /// AppKit announced the window's entry and then failed it (windowDidFailToEnterFullScreen), so the window is
    /// still a window. `true`: a page took it there, and leaves its own full screen, as in Chrome. Before this the
    /// video stayed in its full-screen form filling a window, and the user's own full screen after it was the
    /// page's: not remembered for the next launch, and gone when a video in it left.
    public mutating func windowFailedToEnterFullScreen() -> Bool {
        defer { enteredForPage = false }
        return enteredForPage
    }
}

extension ExclusiveAccessNotice {
    /// The toast for a page's own full screen in a browser window, from what that does to the window: Arc says
    /// "To exit full screen, press ⎋." only when the page takes the window full screen with it. In a window the user
    /// had already made full screen it says nothing, every time (#1373, the reporter's Arc against Cra). Cra showed it
    /// on each video's F there.
    public static func pageFullscreenToast(_ step: PageFullscreenWindow.Step) -> Toast? {
        step == .enter ? fullscreen.toast(inLittleWindow: false) : nil
    }
}
