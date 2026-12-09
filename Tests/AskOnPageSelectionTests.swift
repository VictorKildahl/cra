import AppKit

/// Exact production MWC selection/query/open/find bodies are compiled by the service harness.
/// Only window effects, browser delivery and the find pasteboard are replaced.
@MainActor
enum AskOnPageSelectionTests {
    private static var checks = 0

    static func run() {
        selectionFindsOnceThroughEveryPanelPath()
        staleSelectionCannotChangeTheNewOwner()
        narrowAskPanelFitsFocusedPage()
        panelsFollowTheFloatingToolbarThroughProductionPlacement()
        findOpensSearchingThePagesSelection()
        findWithoutASelectionKeepsTheLastSearch()
        findOpensWithoutASilentPage()
        findAfterThePageChangedKeepsTheLastSearch()
        useSelectionLeavesThePagesSelection()
        print("Use Selection to Find: \(checks) production-boundary checks passed")
    }

    private static func expect(_ condition: Bool, _ message: String) {
        checks += 1
        if !condition { FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8)); exit(1) }
    }

    // promise: #393
    private static func selectionFindsOnceThroughEveryPanelPath() {
        // First case is the review's frozen-R1 failure. The remaining cases guard duplicate searches.
        for conversation in [true, false] {
            for visible in [true, false] {
                for repeated in [false, true] {
                    let window = SelectionWindow()
                    window.askOnPage.state.enabled = true
                    window.askOnPage.pageChanged(canAsk: true)
                    if conversation { window.askOnPage.ask("A pending conversation") }
                    let conversationID = window.askOnPage.service.current?.id
                    window.overlay.findVisible = visible
                    window.overlay.findQuery = repeated ? "selected <literal> & exact." : "before"
                    window.wireProductionQueryCallback()
                    window.useSelectionForFind()
                    window.currentBrowser?.replySelection("  selected <literal> & exact.  ")
                    let label = "conversation=\(conversation), visible=\(visible), repeated=\(repeated)"
                    expect(window.browsers.selectionFinds.count == 1,
                        "Use Selection must issue exactly one native Find (\(label)); got \(window.browsers.selectionFinds.count)")
                    expect(window.overlay.findQuery == "selected <literal> & exact." && window.overlay.findVisible,
                        "The real overlay must keep the selected ordinary input and open panel (\(label))")
                    expect(window.browsers.selectionFindState.request?.query == window.overlay.findQuery
                        && window.browsers.selectionFindState.request?.purpose == .ordinary,
                        "The command must use the ordinary correlated request for the selected text (\(label))")
                    expect(window.askOnPage.service.current?.id == conversationID,
                        "Use Selection must preserve the existing conversation rather than submit or reset it (\(label))")
                    expect(window.savedFindSelection == window.overlay.findQuery && window.overlay.findFocusToken == 1,
                        "The command must update its local pasteboard seam and refocus once (\(label))")
                    window.askOnPage.reset()
                }
            }
        }
    }

    // promise: #393
    private static func narrowAskPanelFitsFocusedPage() {
        let owner = SelectionWindow()
        owner.askOnPage.state.enabled = true
        owner.askOnPage.heightChanged(600)
        let page = NSRect(x: 100, y: 200, width: 240, height: 160)
        let panel = owner.measuredFindPanelFrame(page: page)
        expect(page.contains(panel), "The actual Ask panel must remain inside a narrow focused page, including its total height")
    }

    private static func panelsFollowTheFloatingToolbarThroughProductionPlacement() {
        let owner = SelectionWindow()
        let page = NSRect(x: 100, y: 200, width: 640, height: 240)
        owner.shell.floatingToolbarCover = 32
        owner.askOnPage.state.enabled = true
        owner.askOnPage.heightChanged(600)
        let ask = owner.measuredFindPanelFrame(page: page)
        expect(ask.maxY == page.maxY - 42 && ask.minY == page.minY + 10 && ask.height == 188,
            "The actual guided panel must fit below the revealed toolbar without moving below a short page")
        expect(owner.askOnPage.state.availableSize.height == 188,
            "Production placement must propagate the toolbar-reduced height to the guided card")
        owner.askOnPage.state.enabled = false
        let ordinary = owner.measuredFindPanelFrame(page: page)
        expect(ordinary.maxY == ask.maxY && ordinary.size == CraMetrics.findBarSize,
            "Ordinary Find and guided Ask must share the revealed toolbar's top offset")
        owner.shell.floatingToolbarCover = 0
        expect(owner.measuredFindPanelFrame(page: page).maxY == page.maxY - 10,
            "The actual ordinary panel must return to the page's top inset when the toolbar hides")
    }

    // promise: #393
    private static func staleSelectionCannotChangeTheNewOwner() {
        let window = SelectionWindow()
        window.overlay.findQuery = "unchanged"
        window.wireProductionQueryCallback()
        window.useSelectionForFind()
        let saved = window.savedFindSelection
        window.browsers.context = AskOnPageContext()
        window.currentBrowser?.replySelection("obsolete selection")
        expect(window.overlay.findQuery == "unchanged" && !window.overlay.findVisible,
            "A stale selected-text callback cannot change or open the new owner's overlay")
        expect(window.browsers.selectionFinds.isEmpty && window.savedFindSelection == saved,
            "A stale callback cannot issue native Find or change even the local pasteboard seam")
    }
}

// Victor 9 Dec: a word double-clicked on a page, then ⌘F, opens the bar searching that word.
extension AskOnPageSelectionTests {
    private static func findOpensSearchingThePagesSelection() {
        for (selected, query) in [("  word  ", "word"), ("first line\nsecond line", "first line")] {
            for visible in [false, true] {
                let window = SelectionWindow()
                window.overlay.findVisible = visible
                window.overlay.findQuery = "before"
                window.wireProductionQueryCallback()
                SelectionWindow.NSPasteboard.saved = "on the find pasteboard"
                window.showFindBarForCommand()
                expect(!window.overlay.findVisible || visible, "⌘F waits for the page's selection before opening the bar")
                expect(window.currentBrowser?.sentParams == FindCommand.selectionParams,
                    "⌘F reads the selection with the script that starts the page's find at it")
                window.currentBrowser?.replySelection(selected)
                let label = "selected=\(selected.debugDescription), visible=\(visible)"
                expect(window.overlay.findVisible && window.overlay.findQuery == query,
                    "⌘F must open the bar searching the selection's first line (\(label)); got \(window.overlay.findQuery)")
                expect(window.browsers.selectionFinds.map(\.query) == [query],
                    "⌘F must find the selection exactly once (\(label)); got \(window.browsers.selectionFinds.map(\.query))")
                expect(window.overlay.findFocusToken == 1, "The bar takes the keys once (\(label))")
                expect(window.savedFindSelection == "on the find pasteboard", "Only ⌘E writes the find pasteboard (\(label))")
                window.findScheduler.advance(by: 1)
                expect(window.overlay.findQuery == query && window.browsers.selectionFinds.count == 1,
                    "The wait ended with the answer: nothing more happens (\(label))")
            }
        }
    }

    private static func findWithoutASelectionKeepsTheLastSearch() {
        for selected in ["", " \n "] {
            let window = SelectionWindow()
            window.overlay.findQuery = "before"
            window.wireProductionQueryCallback()
            window.showFindBarForCommand()
            window.currentBrowser?.replySelection(selected)
            expect(window.overlay.findVisible && window.overlay.findQuery == "before",
                "⌘F with nothing selected opens the bar with the last search")
            expect(window.browsers.selectionFinds.map(\.query) == ["before"], "Opening finds the last search again, once")
        }
    }

    private static func findOpensWithoutASilentPage() {
        let window = SelectionWindow()
        window.overlay.findQuery = "before"
        window.wireProductionQueryCallback()
        window.showFindBarForCommand()
        window.findScheduler.advance(by: FindCommand.selectionWait - 0.01)
        expect(!window.overlay.findVisible, "⌘F gives the page FindCommand.selectionWait to answer")
        window.findScheduler.advance(by: 0.02)
        expect(window.overlay.findVisible && window.overlay.findQuery == "before",
            "A page that doesn't answer in time can't keep ⌘F from opening the bar")
        window.currentBrowser?.replySelection("late")
        expect(window.overlay.findQuery == "before" && window.browsers.selectionFinds.map(\.query) == ["before"],
            "A late answer doesn't change the search under the user's typing")
    }

    /// Only ⌘F's script collapses the page's selection (so the page's find starts at it); ⌘E reads it as it is.
    private static func useSelectionLeavesThePagesSelection() {
        let window = SelectionWindow()
        window.wireProductionQueryCallback()
        window.useSelectionForFind()
        expect(window.currentBrowser?.sentParams.map { !$0.contains("collapseToStart") && $0.contains("getSelection().toString()") } == true,
            "Use Selection to Find reads the page's selection without changing it")
        window.currentBrowser?.replySelection("kept")
        expect(window.overlay.findQuery == "kept" && window.savedFindSelection == "kept", "⌘E still searches what it read")
    }

    private static func findAfterThePageChangedKeepsTheLastSearch() {
        let window = SelectionWindow()
        window.overlay.findQuery = "before"
        window.wireProductionQueryCallback()
        window.showFindBarForCommand()
        window.browsers.context = AskOnPageContext()
        window.currentBrowser?.replySelection("the old page's word")
        expect(window.overlay.findVisible && window.overlay.findQuery == "before",
            "Another page in front: ⌘F still opens the bar, without the old page's selection")
    }
}

@MainActor
final class SelectionWindow {
    let overlay = OverlayState()
    let browsers = BrowserManager()
    lazy var askOnPage = AskOnPageController(overlay: overlay,
        service: AskOnPageService(browsers: browsers, enabled: { true }, available: { true }, clock: ManualScheduler()))
    let currentBrowser: SelectionBrowser? = SelectionBrowser()
    let shell = SelectionShell()
    let window: NSWindow? = nil
    let findPanel: FindBarPanel? = nil
    var lastFindPage: NSRect?
    let selectedTabID: UUID? = UUID()
    var findTabID: UUID?
    var findParked = false
    var findSelectionWait: ScheduledWork?
    let findScheduler = ManualScheduler()
    var savedFindSelection: String? { NSPasteboard.saved }
    func syncAskOnPage() { askOnPage.pageChanged(canAsk: true) }
    func refitFindPanel() {}

    // Nested shadow of the imported AppKit type. The exact production command never reaches a real clipboard.
    final class NSPasteboard {
        enum Name { case find }
        enum PasteboardType { case string }
        static var saved: String?
        init(name: Name) {}
        func clearContents() { Self.saved = nil }
        func setString(_ text: String, forType: PasteboardType) { Self.saved = text }
    }
}

@MainActor
final class SelectionShell {
    var findVisible = false
    var floatingToolbarCover: CGFloat = 0
    func layoutContentChildren() {}
}

@MainActor
final class SelectionBrowser {
    private var selectionReply: ((String?, String?) -> Void)?
    private(set) var sentParams: String?
    func sendDevToolsMethod(_ method: String, params: String, completion: @escaping (String?, String?) -> Void) {
        sentParams = params
        selectionReply = completion
    }
    func replySelection(_ text: String) {
        let result = try! JSONSerialization.data(withJSONObject: ["result": ["value": text]])
        let reply = selectionReply
        selectionReply = nil
        reply?(String(data: result, encoding: .utf8), nil)
    }
}
