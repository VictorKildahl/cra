/// One Page.captureScreenshot at a time on each page.
///
/// Chromium takes a clipped or full-page capture by emulating a size on the live page and putting back what it found
/// when the capture returns. A capture that starts while another one runs finds that emulation and keeps it as the
/// page's own, and as it returns last, it puts it back for good: MCP's full-page page_screenshot of a tab on screen,
/// with the tab's thumbnail (taken two seconds after a load) landing inside it, left the page drawn small in the
/// top-left corner, through reloads (GitHub #1180, 0.1.65). The next capture of a page starts once Chromium has
/// answered the one before, in the order they were asked for; pages don't wait for each other.
@MainActor
public final class PageCaptureQueue<Page: Hashable> {
    private var running: Set<Page> = []
    private var waiting: [Page: [(@escaping () -> Void) -> Void]] = [:]

    public init() {}

    /// Starts `capture` now, or once the captures of `page` asked for before it have finished. `capture` gets the
    /// call that says it has: the first call counts, later ones are ignored, so a time limit can call it as well.
    public func run(_ page: Page, _ capture: @escaping (@escaping () -> Void) -> Void) {
        guard running.contains(page) else {
            running.insert(page)
            start(page, capture)
            return
        }
        waiting[page, default: []].append(capture)
    }

    /// Whether a capture of `page` runs now.
    public func isRunning(_ page: Page) -> Bool { running.contains(page) }

    /// How many captures of `page` wait for the one that runs.
    public func waitingCount(_ page: Page) -> Int { waiting[page]?.count ?? 0 }

    private func start(_ page: Page, _ capture: @escaping (@escaping () -> Void) -> Void) {
        var finished = false
        capture { [weak self] in
            guard !finished else { return }
            finished = true
            self?.next(page)
        }
    }

    private func next(_ page: Page) {
        guard var queue = waiting[page], !queue.isEmpty else {
            running.remove(page)
            waiting[page] = nil
            return
        }
        let capture = queue.removeFirst()
        waiting[page] = queue.isEmpty ? nil : queue
        start(page, capture)
    }
}
