import CraCore
import Foundation
import Testing

struct ExtensionPageTargetsTests {
    @Test(arguments: [false, true]) @MainActor
    func sidePanelRequestFindsATabOpenedDuringLookup(firstHasTarget: Bool) async {
        let first = NSObject(), second = NSObject(), secondTab = UUID()
        var tabs = [(tab: UUID(), browser: first)]
        var firstLookups = 0, secondLookups = 0
        var waiting: ExtensionSidePanelRequest?
        let owners = await ExtensionPageTargets.resolve(liveTabs: { tabs }) { browser in
            if browser === first {
                firstLookups += 1
                // Let an unexpected retry finish so the test can report the extra lookup.
                guard firstLookups == 1 else { return "first" }
                await Task { @MainActor in
                    tabs.append((secondTab, second))
                    waiting = ExtensionSidePanelRequest(extensionID: "demo", profile: "Default", kind: .close,
                                                        url: "", targetID: "second")
                }.value
                return firstHasTarget ? "first" : nil
            }
            secondLookups += 1
            return "second"
        }
        #expect(firstLookups == 1)
        #expect(secondLookups == 1)
        #expect(waiting.flatMap { owners.tab(forQueuedTarget: $0.targetID) } == secondTab)
    }

    @Test(arguments: [false, true]) @MainActor
    func aQueuedPanelStaysWithItsPageWhenTheTabClosesOrMoves(adopted: Bool) async {
        let requestingPage = NSObject(), otherPage = NSObject()
        let requestingTab = UUID(), otherTab = UUID(), newOwner = UUID()
        var tabs = [(tab: requestingTab, browser: requestingPage), (tab: otherTab, browser: otherPage)]
        let request = ExtensionSidePanelRequest(extensionID: "demo", profile: "Default", kind: .open,
                                               url: "chrome-extension://demo/panel", targetID: "requesting")
        let owners = await ExtensionPageTargets.resolve(liveTabs: { tabs }) { page in
            if page === requestingPage { return request.targetID }
            await Task { @MainActor in
                tabs.removeAll { $0.browser === requestingPage }
                if adopted { tabs.append((newOwner, requestingPage)) }
            }.value
            return "other"
        }

        var panels = ExtensionSidePanels()
        _ = panels.apply(request, tab: owners.tab(forQueuedTarget: request.targetID))
        #expect(panels[.tab(adopted ? newOwner : requestingTab)] != nil)
        #expect(owners.live[request.targetID] == (adopted ? newOwner : nil))
        #expect(owners.tab(forQueuedTarget: "unknown") == nil)
        #expect(panels.shownSlot(for: otherTab) == nil)
    }
}
