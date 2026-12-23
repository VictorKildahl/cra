import AppKit

/// 5-Second Previews' card window (LinkSummaryPanel) off screen: Arc's loading card, the answer
/// growing in with the card's top edge kept under the link, the small card, closing. The answer
/// growing in used to crash: an NSWindow setFrame override ran on the animator proxy.
@main
enum LinkSummaryPanelTests {
    private static var checks = 0

    static func expect(_ ok: Bool, _ message: String) {
        checks += 1
        if !ok { FileHandle.standardError.write("FAIL: \(message)\n".data(using: .utf8)!); exit(1) }
    }

    @MainActor static func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Until `done`, for up to 5 s: a busy CI machine finished the 0.14 s closing animation after the 0.4 s this waited.
    @MainActor static func pump(until done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { pump(0.02) }
    }

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        // Borderless and never ordered in: a titled window ordered front is pulled onto the screen.
        let parent = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 700), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let theme = SpaceTheme.presets[0]
        let link = NSRect(x: -9800, y: -9450, width: 240, height: 16)
        let p = LinkSummaryPanel()
        p.anchor = link

        p.cardView.show(.loading, theme: theme)
        p.open(over: parent)
        pump(0.35)
        expect(p.cardFrame.size == NSSize(width: 300, height: 52), "the loading card is Arc's 300 × 52 (got \(p.cardFrame.size))")
        expect(p.cardFrame.maxY == link.minY - 6, "the card hangs 6 pt under the link (got \(link.minY - p.cardFrame.maxY))")
        expect(p.cardFrame.minX == link.minX - 7, "the card starts 7 pt left of the link")
        expect(p.frame.maxY - p.cardFrame.maxY <= 2, "the window doesn't reach over the link (it would take the hover)")
        expect(!p.canBecomeKey && !p.canBecomeMain, "the card never takes focus")
        let top = p.cardFrame.maxY

        var card = LinkSummaryService.Card(title: "T", host: "example.com")
        card.result = LinkSummaryResult(url: "https://example.com/", title: "T", host: "example.com", quickSummary: "A quick summary",
                                        details: [.init(label: "One", icon: "star", info: "The first point")])
        p.cardView.show(.summary(card), theme: theme)
        p.fit()
        pump(0.05)
        card.result?.details.append(.init(label: "Two", icon: "no.such.symbol", info: "A second point long enough to wrap onto another line"))
        card.finished = true
        p.cardView.show(.summary(card), theme: theme)
        p.fit()
        pump(0.5)
        expect(p.cardFrame.height > 52 + 40, "the answer grows the card (got \(p.cardFrame.height))")
        expect(p.cardFrame.maxY == top, "the card grows down: its top edge stays under the link")
        expect(p.cardFrame.width == 300, "the answer card stays 300 pt wide")

        p.cardView.show(.loading, theme: theme)
        let retainedCopy = Mirror(reflecting: p.cardView).children.first { $0.label == "shown" }!
        expect(Mirror(reflecting: retainedCopy.value).children.isEmpty, "a reused loading card cannot retain the previous copy result")

        p.closeCard()
        pump(until: { !p.isVisible })
        expect(!p.isVisible, "a closed card leaves the screen")

        // No room under the link: the small card goes above it. (A window on no screen keeps its
        // card within 2000 pt of itself.)
        let low = NSRect(x: -9800, y: -11980, width: 240, height: 16)
        p.anchor = low
        p.cardView.show(.link(title: "A page title that is long enough to take two lines in the small card", address: "example.com/page"), theme: theme)
        p.open(over: parent)
        pump(0.35)
        expect(p.cardFrame.minY == low.maxY + 6, "with no room below, the card hangs 6 pt above the link")
        expect(abs(p.cardFrame.height - 86) <= 2, "a two-line small card is Arc's 86 pt (got \(p.cardFrame.height))")
        expect(p.cardFrame.minY - p.frame.minY <= 2, "above its link, the window doesn't reach down over it")
        p.closeCard()
        pump(until: { !p.isVisible })
        expect(!p.isVisible, "the small card closes")

        // Reduce Motion on: the card fades in and out at its size, and takes a new height at once. Off: Arc's grow and
        // squash. It moved whatever the setting said (design system audit, 21 Dec 2026).
        defer { ReduceMotion.force(nil) }
        for reduced in [false, true] {
            ReduceMotion.force(reduced)
            let state = "Reduce Motion \(reduced ? "on" : "off")"
            let p = LinkSummaryPanel()
            p.anchor = link
            let moves = { p.contentView!.subviews.first!.layer!.movingKeyPaths }
            p.cardView.show(.loading, theme: theme)
            p.open(over: parent)
            expect(moves() == (reduced ? [] : ["transform"]), "\(state): what opening moves, got \(moves())")
            pump(0.35)
            let height = p.cardFrame.height
            p.cardView.show(.summary(card), theme: theme)
            p.fit()
            expect((p.cardFrame.height > height + 40) == reduced, "\(state): the new height comes \(reduced ? "at once" : "in 0.2 s")")
            pump(0.5)
            expect(p.cardFrame.height > height + 40, "\(state): the card has its new height")
            p.closeCard()
            expect(moves() == (reduced ? [] : ["transform"]), "\(state): what closing moves, got \(moves())")
            pump(until: { !p.isVisible })
            expect(!p.isVisible, "\(state): the closed card leaves the screen")
        }
        print("Link summary panel: \(checks) checks passed")
    }
}
