import CoreGraphics
import CraCore
import Foundation
import Testing

/// A page closed so that it may ask "Leave site?" first, as Arc's Peek does (GitHub #944).
struct PageCloseQuestionTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func aPageWithoutAQuestionClosesAtOnce() {
        var q = PageCloseQuestion()
        #expect(q.state == .waiting && q.isOpen)
        #expect(q.handle(.pageClosed) == .finish)
        #expect(q.state == .closed && !q.isOpen)
        // Nothing after it counts.
        #expect(q.handle(.dialogOpened(type: "beforeunload")) == .none)
        #expect(q.handle(.timedOut) == .none)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func cancelKeepsThePage() {
        var q = PageCloseQuestion()
        #expect(q.handle(.dialogOpened(type: "beforeunload")) == .none)
        #expect(q.state == .asking)
        // While "Leave site?" is up nothing closes it: the user answers.
        #expect(q.timeout == nil)
        #expect(q.handle(.timedOut) == .none)
        #expect(q.handle(.dialogClosed(accepted: false)) == .stay)
        #expect(q.state == .stayed && !q.isOpen)
        #expect(q.handle(.pageClosed) == .none)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func leaveClosesThePage() {
        var q = PageCloseQuestion()
        _ = q.handle(.dialogOpened(type: "beforeunload"))
        #expect(q.handle(.dialogClosed(accepted: true)) == .none)
        #expect(q.state == .leaving)
        #expect(q.timeout == PageCloseQuestion.leaveTimeout)
        #expect(q.handle(.pageClosed) == .finish)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func aPageThatNeverAnswersIsClosedOutright() {
        var waiting = PageCloseQuestion()
        // Chrome gives a beforeunload 0.5 s and an unload 0.5 s: 3 s without either is a page that never got it.
        #expect(waiting.timeout == 3)
        #expect(waiting.handle(.timedOut) == .force)
        #expect(waiting.state == .forced)

        var failed = PageCloseQuestion()
        #expect(failed.handle(.failed) == .force)

        var leaving = PageCloseQuestion()
        _ = leaving.handle(.dialogOpened(type: "beforeunload"))
        _ = leaving.handle(.dialogClosed(accepted: true))
        #expect(leaving.handle(.timedOut) == .force)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func otherDialogsAreNotTheQuestion() {
        var q = PageCloseQuestion()
        #expect(q.handle(.dialogOpened(type: "alert")) == .none)
        #expect(q.state == .waiting)
        #expect(q.handle(.dialogClosed(accepted: true)) == .none)
        #expect(q.state == .waiting)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func readsTheProtocolsDialogEvents() {
        #expect(PageCloseQuestion.event(method: "Page.javascriptDialogOpening",
                                        params: #"{"url":"x","frameId":"1","message":"","type":"beforeunload","hasBrowserHandler":true}"#)
                == .dialogOpened(type: "beforeunload"))
        #expect(PageCloseQuestion.event(method: "Page.javascriptDialogClosed", params: #"{"frameId":"1","result":false,"userInput":""}"#)
                == .dialogClosed(accepted: false))
        #expect(PageCloseQuestion.event(method: "Page.javascriptDialogClosed", params: #"{"result":true,"userInput":""}"#)
                == .dialogClosed(accepted: true))
        #expect(PageCloseQuestion.event(method: "Page.frameNavigated", params: "{}") == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func aPeekTheUserClosesAsksItsPage() {
        #expect(PeekCloseQuestion.asks(hasPage: true, hasBrowser: true, parked: false))
        // A blank Peek (its command bar open), one with no page left, and one out of sight close at once.
        #expect(!PeekCloseQuestion.asks(hasPage: false, hasBrowser: true, parked: false))
        #expect(!PeekCloseQuestion.asks(hasPage: true, hasBrowser: false, parked: false))
        #expect(!PeekCloseQuestion.asks(hasPage: true, hasBrowser: true, parked: true))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func cancelGrowsThePeekBackOutOfThePointer() {
        let area = CGRect(x: 347, y: 0, width: 1381, height: 1084)
        let dot = PeekCloseQuestion.returnDot
        #expect(PeekCloseQuestion.returnSource(pointer: CGPoint(x: 900, y: 500), area: area)
                == CGRect(x: 900 - dot / 2, y: 500 - dot / 2, width: dot, height: dot))
        // The pointer on the sidebar, or none: from the area's middle.
        let middle = CGRect(x: area.midX - dot / 2, y: area.midY - dot / 2, width: dot, height: dot)
        #expect(PeekCloseQuestion.returnSource(pointer: CGPoint(x: 100, y: 500), area: area) == middle)
        #expect(PeekCloseQuestion.returnSource(pointer: nil, area: area) == middle)
    }
}

/// The pages a tab close asks (GitHub #944).
struct TabCloseQuestionTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/944"))
    func aClosedTabAsksThePagesItEnds() {
        let a = UUID(), b = UUID(), c = UUID()
        // A Today tab: its own page, when it has one.
        #expect(TabCloseQuestion.pages(tab: a, pinned: false, unloads: false, panes: [a], loaded: { _ in true }) == [a])
        #expect(TabCloseQuestion.pages(tab: a, pinned: false, unloads: false, panes: [a], loaded: { _ in false }).isEmpty)
        // A pinned split that unloads: each loaded pane.
        #expect(TabCloseQuestion.pages(tab: a, pinned: true, unloads: true, panes: [a, b, c], loaded: { $0 != b }) == [a, c])
        // A Favorite only deselected keeps its page: nothing to ask.
        #expect(TabCloseQuestion.pages(tab: a, pinned: true, unloads: false, panes: [a], loaded: { _ in true }).isEmpty)
    }
}
