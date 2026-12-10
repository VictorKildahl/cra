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
    /// Closing on the page's word: the way out of full screen is ours, not the user's.
    private var closing = false
    private var notified = false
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
        if window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        } else {
            window.close()
        }
    }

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

    func windowDidEnterFullScreen(_ notification: Notification) {
        CraLog.note("video space: full screen")
        focusPage()
        // Arc's "To exit full screen, press ⎋.", as when a page takes the browser window full screen.
        if let text = ExclusiveAccessNotice.pageFullscreenToast(.enter)?.text {
            toast.show(text, page: content.bounds, in: window, theme: theme)
        }
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        CraLog.note("video space: full screen failed")
        left()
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
