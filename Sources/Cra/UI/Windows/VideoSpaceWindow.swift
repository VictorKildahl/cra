import AppKit
import CraCEF

/// Settings ▸ Advanced ▸ "Full-screen videos in their own Space" (FullscreenVideoSpaces, not in Arc): a page in its own
/// full screen, alone in a window that is full screen on a Space of its own, beside its browser window's. The page
/// stays its tab's (BrowserManager keeps it, playing, while other tabs are shown there); only its view moves here.
/// The window is named after the page, so Mission Control says which video it is.
@MainActor
final class VideoSpaceWindow: NSObject, NSWindowDelegate {
    let tabID: UUID
    let window: NSWindow
    /// The page's view, while it is here.
    private weak var page: NSView?
    /// Told once the window has left full screen some other way than the page leaving its own (its green button, ⌃⌘F,
    /// Mission Control), failed to go full screen, or closed: the page leaves its full screen and comes home.
    private let onLeft: (UUID) -> Void
    /// Told once the window is full screen on its own Space, out of the browser window's way.
    var onEntered: (() -> Void)?
    /// Closing on the page's word: the way out of full screen is ours, not the user's.
    private var closing = false
    private var notified = false
    /// Going into full screen: a toggle now would be dropped, so a close waits for the way in to end.
    private var entering = false
    /// Itself, from `close()` until the window has closed. The browser window lets go of it as the page comes home, and
    /// the window's delegate is weak: without this, nothing heard the way out of full screen end, and the window stayed
    /// behind, black and empty, where the tab's card was (#1538).
    private var leaving: VideoSpaceWindow?
    let toast = ShinyToast()
    private let content = VideoSpaceContent()
    /// The browser window's space's colours, for the toast.
    private let theme: SpaceTheme

    /// `from`: the card the page leaves, on screen, where the window opens before it grows to full screen.
    init(tabID: UUID, title: String, from: NSRect, theme: SpaceTheme, onLeft: @escaping (UUID) -> Void) {
        self.tabID = tabID
        self.onLeft = onLeft
        self.theme = theme
        window = NSWindow(contentRect: from, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.title = title.isEmpty ? "Video" : title
        window.contentView = content
        // Auxiliary while it opens, so it shows over a browser window that is itself full screen (#277); primary for
        // its own Space as it goes full screen, as a Little Window's page does.
        window.collectionBehavior = [.fullScreenAuxiliary]
        window.identifier = Self.identifier
        window.delegate = self
    }

    /// Moves the page in and takes the window full screen on its own Space.
    func open(page: NSView) {
        self.page = page
        page.removeFromSuperview()
        content.addSubview(page)
        page.isHidden = false
        content.needsLayout = true
        content.layoutSubtreeIfNeeded()
        window.makeKeyAndOrderFront(nil)
        focusPage()
        window.collectionBehavior.insert(.fullScreenPrimary)
        if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }

    /// The page left its full screen (Esc, the player's button, its tab closed): out of full screen, then gone. The page
    /// has gone home already; the black window is what animates out.
    func close() {
        guard !closing else { return }
        closing = true
        leaving = self
        if entering { return }
        if window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        } else {
            window.close()
        }
    }

    /// Every video Space's window, for the readout that counts those still on screen (#1538).
    static let identifier = NSUserInterfaceItemIdentifier("cra.videoSpace")

    /// The page is still here: none of the browser window's places has taken it.
    var holdsPage: Bool { page.map { $0.isDescendant(of: content) } ?? false }

    private func focusPage() {
        guard let page, let render = EmbeddedPages.renderView(in: page) else { return }
        window.makeFirstResponder(render)
    }

    private func left() {
        guard !notified, !closing else { return }
        notified = true
        onLeft(tabID)
    }

    // MARK: NSWindowDelegate

    func windowWillEnterFullScreen(_ notification: Notification) { entering = true }

    /// Clear again before the window shrinks out, so no grey strip rides its top.
    func windowWillExitFullScreen(_ notification: Notification) { updateTitleBarFill(windowFullScreen: false) }

    private func updateTitleBarFill(windowFullScreen: Bool) {
        window.titlebarAppearsTransparent = FullScreenTitleBar.transparent(windowFullScreen: windowFullScreen, pageFullscreen: true)
        FullScreenTitleBarBacking.update(window, backed: FullScreenTitleBar.backed(windowFullScreen: windowFullScreen, pageFullscreen: true))
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        entering = false
        // The page went home while the window was on its way in: now it can come out.
        if closing { window.toggleFullScreen(nil); return }
        CraLog.note("video space: full screen")
        // The bar macOS slides down at the top gets its fill: the video showed behind the lights (#1651).
        updateTitleBarFill(windowFullScreen: true)
        focusPage()
        // Arc's "To exit full screen, press ⎋.", as when a page takes the browser window full screen.
        if let text = ExclusiveAccessNotice.pageFullscreenToast(.enter)?.text {
            toast.show(text, page: content.bounds, in: window, theme: theme)
        }
        onEntered?()
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        entering = false
        CraLog.note("video space: full screen failed")
        if closing { window.close(); return }
        left()
    }

    /// macOS kept the window in full screen: it closes from there rather than stay, empty, on its Space.
    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        CraLog.note("video space: leaving full screen failed")
        updateTitleBarFill(windowFullScreen: true)
        if closing { window.close() }
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        CraLog.note("video space: left full screen\(closing ? "" : " (the user)")")
        if closing {
            window.close()
        } else {
            left()
        }
    }

    func windowWillClose(_ notification: Notification) {
        toast.dismiss()
        left()
        leaving = nil
    }
}

/// The Space's window's content: black, the page filling it.
private final class VideoSpaceContent: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        for v in subviews where v.frame != bounds { v.frame = bounds }
    }
}
