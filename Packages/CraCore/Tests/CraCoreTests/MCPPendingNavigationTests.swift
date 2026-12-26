import CraCore
import Testing

struct MCPPendingNavigationTests {
    struct ReadyCase: Sendable {
        let label: String
        let pending: MCPPendingNavigation.State?
        let loaderID: String?
        let url: String?
        let expected: Bool
    }

    static let readyCases: [ReadyCase] = [
        ReadyCase(label: "no pending navigation", pending: nil, loaderID: "L1", url: "https://a.test/", expected: true),
        ReadyCase(label: "exact same loader and url stays pending", pending: .init(document: "L1", url: "https://a.test/"), loaderID: "L1", url: "https://a.test/", expected: false),
        ReadyCase(label: "same-fragment no-op stays pending", pending: .init(document: "L1", url: "https://a.test/#same"), loaderID: "L1", url: "https://a.test/#same", expected: false),
        ReadyCase(label: "different loader is ready", pending: .init(document: "L1", url: "https://a.test/"), loaderID: "L2", url: "https://a.test/", expected: true),
        ReadyCase(label: "same loader different url is ready", pending: .init(document: "L1", url: "https://a.test/#same"), loaderID: "L1", url: "https://a.test/#other", expected: true),
        ReadyCase(label: "both loader and url differ", pending: .init(document: "L1", url: "https://a.test/"), loaderID: "L2", url: "https://b.test/", expected: true),
        ReadyCase(label: "nil loader does not equal stored empty string", pending: .init(document: "", url: "https://a.test/"), loaderID: nil, url: "https://a.test/", expected: true),
        ReadyCase(label: "nil url does not equal stored empty string", pending: .init(document: "L1", url: ""), loaderID: "L1", url: nil, expected: true),
        ReadyCase(label: "empty loader and url match stored empty strings", pending: .init(document: "", url: ""), loaderID: "", url: "", expected: false),
        ReadyCase(label: "both nil do not match stored empty strings", pending: .init(document: "", url: ""), loaderID: nil, url: nil, expected: true),
    ]

    @Test(arguments: readyCases)
    func isReadyMatchesFrameComparisonSemantics(_ testCase: ReadyCase) {
        let pending = MCPPendingNavigation(current: testCase.pending)
        #expect(pending.isReady(loaderID: testCase.loaderID, url: testCase.url) == testCase.expected,
                "\(testCase.label)")
    }

    @Test func beginCoercesNilFieldsToEmptyStringAndClearResets() {
        var pending = MCPPendingNavigation()
        pending.begin(loaderID: nil, url: nil)
        #expect(pending.current == .init(document: "", url: ""))
        #expect(pending.isReady(loaderID: "", url: "") == false)
        #expect(pending.isReady(loaderID: nil, url: nil) == true)

        pending.begin(frameID: "F1", loaderID: "L1", url: "https://a.test/#same")
        #expect(pending.current == .init(frameID: "F1", document: "L1", url: "https://a.test/#same"))

        pending.clear()
        #expect(pending.current == nil)
        #expect(pending.isReady(loaderID: "L1", url: "https://a.test/#same") == true)
    }

    struct FrameNavCase: Sendable {
        let label: String
        let isMainFrame: Bool
        let loaderID: String?
        let url: String?
        let urlFragment: String?
        let shouldClear: Bool
    }

    static let frameNavCases: [FrameNavCase] = [
        FrameNavCase(label: "subframe with different loader and url never clears", isMainFrame: false, loaderID: "L2", url: "https://other.test/", urlFragment: nil, shouldClear: false),
        FrameNavCase(label: "main frame with same loader and exact url never clears", isMainFrame: true, loaderID: "L1", url: "https://a.test/#same", urlFragment: nil, shouldClear: false),
        FrameNavCase(label: "main frame with split urlFragment matching pending never clears", isMainFrame: true, loaderID: "L1", url: "https://a.test/", urlFragment: "#same", shouldClear: false),
        FrameNavCase(label: "main frame with different loader clears", isMainFrame: true, loaderID: "L2", url: "https://a.test/#same", urlFragment: nil, shouldClear: true),
        FrameNavCase(label: "main frame with same loader and different url clears", isMainFrame: true, loaderID: "L1", url: "https://a.test/other", urlFragment: nil, shouldClear: true),
        FrameNavCase(label: "main frame with same loader and different split fragment clears", isMainFrame: true, loaderID: "L1", url: "https://a.test/", urlFragment: "#other", shouldClear: true),
        FrameNavCase(label: "main frame with nil loader clears", isMainFrame: true, loaderID: nil, url: "https://a.test/#same", urlFragment: nil, shouldClear: true),
        FrameNavCase(label: "main frame with nil url clears even when fragment matches", isMainFrame: true, loaderID: "L1", url: nil, urlFragment: "#same", shouldClear: true),
        FrameNavCase(label: "main frame with same loader and stripped fragment clears", isMainFrame: true, loaderID: "L1", url: "https://a.test/", urlFragment: nil, shouldClear: true),
    ]

    @Test(arguments: frameNavCases)
    func didNavigateFrameClearsOnlyOnMainFrameChange(_ testCase: FrameNavCase) {
        let initial = MCPPendingNavigation.State(document: "L1", url: "https://a.test/#same")
        var pending = MCPPendingNavigation(current: initial)
        pending.didNavigateFrame(
            isMainFrame: testCase.isMainFrame,
            loaderID: testCase.loaderID,
            url: testCase.url,
            urlFragment: testCase.urlFragment
        )
        #expect(pending.current == (testCase.shouldClear ? nil : initial), "\(testCase.label)")
    }

    @Test func didNavigateFrameWithEmptyStoredFieldsTreatsNilAsChangedAndEmptyAsUnchanged() {
        var pending = MCPPendingNavigation(current: .init(document: "", url: ""))
        pending.didNavigateFrame(isMainFrame: true, loaderID: "", url: "", urlFragment: "")
        #expect(pending.current == .init(document: "", url: ""))

        pending.didNavigateFrame(isMainFrame: true, loaderID: nil, url: "", urlFragment: nil)
        #expect(pending.current == nil)

        var pendingEmptyURL = MCPPendingNavigation(current: .init(document: "", url: ""))
        pendingEmptyURL.didNavigateFrame(isMainFrame: true, loaderID: "", url: nil, urlFragment: nil)
        #expect(pendingEmptyURL.current == nil)
    }

    @Test func didNavigateFrameWhenIdleIsNoOp() {
        var pending = MCPPendingNavigation()
        pending.didNavigateFrame(isMainFrame: true, loaderID: "L2", url: "https://b.test/")
        #expect(pending.current == nil)
    }

    struct WithinDocumentCase: Sendable {
        let label: String
        let storedFrameID: String
        let frameID: String?
        let url: String?
        let shouldClear: Bool
    }

    static let withinDocumentCases: [WithinDocumentCase] = [
        WithinDocumentCase(label: "main frame different fragment clears", storedFrameID: "F1", frameID: "F1", url: "https://a.test/#other", shouldClear: true),
        WithinDocumentCase(label: "main frame pushState url clears", storedFrameID: "F1", frameID: "F1", url: "https://a.test/next", shouldClear: true),
        WithinDocumentCase(label: "main frame same fragment no-op keeps pending", storedFrameID: "F1", frameID: "F1", url: "https://a.test/#same", shouldClear: false),
        WithinDocumentCase(label: "subframe different url never clears", storedFrameID: "F1", frameID: "F2", url: "https://a.test/#other", shouldClear: false),
        WithinDocumentCase(label: "nil frameID never clears", storedFrameID: "F1", frameID: nil, url: "https://a.test/#other", shouldClear: false),
        WithinDocumentCase(label: "empty stored frameID never clears even on empty event frameID", storedFrameID: "", frameID: "", url: "https://a.test/#other", shouldClear: false),
        WithinDocumentCase(label: "nil url never clears", storedFrameID: "F1", frameID: "F1", url: nil, shouldClear: false),
    ]

    @Test(arguments: withinDocumentCases)
    func didNavigateWithinDocumentClearsOnlyOnMainFrameURLChange(_ testCase: WithinDocumentCase) {
        let initial = MCPPendingNavigation.State(frameID: testCase.storedFrameID, document: "L1", url: "https://a.test/#same")
        var pending = MCPPendingNavigation(current: initial)
        pending.didNavigateWithinDocument(frameID: testCase.frameID, url: testCase.url)
        #expect(pending.current == (testCase.shouldClear ? nil : initial), "\(testCase.label)")
    }

    @Test func didNavigateWithinDocumentWhenIdleIsNoOp() {
        var pending = MCPPendingNavigation()
        pending.didNavigateWithinDocument(frameID: "F1", url: "https://a.test/#other")
        #expect(pending.current == nil)
    }

    struct DialogCase: Sendable {
        let label: String
        let accept: Bool?
        let type: String?
        let shouldClear: Bool
    }

    static let dialogCases: [DialogCase] = [
        DialogCase(label: "dismiss beforeunload clears", accept: false, type: "beforeunload", shouldClear: true),
        DialogCase(label: "accept beforeunload keeps pending", accept: true, type: "beforeunload", shouldClear: false),
        DialogCase(label: "missing result on closed beforeunload keeps pending", accept: nil, type: "beforeunload", shouldClear: false),
        DialogCase(label: "dismiss alert keeps pending", accept: false, type: "alert", shouldClear: false),
        DialogCase(label: "dismiss confirm keeps pending", accept: false, type: "confirm", shouldClear: false),
        DialogCase(label: "dismiss prompt keeps pending", accept: false, type: "prompt", shouldClear: false),
        DialogCase(label: "dismiss nil dialog type keeps pending", accept: false, type: nil, shouldClear: false),
        DialogCase(label: "dismiss empty dialog type keeps pending", accept: false, type: "", shouldClear: false),
        DialogCase(label: "accept alert keeps pending", accept: true, type: "alert", shouldClear: false),
        DialogCase(label: "accept confirm keeps pending", accept: true, type: "confirm", shouldClear: false),
        DialogCase(label: "accept prompt keeps pending", accept: true, type: "prompt", shouldClear: false),
        DialogCase(label: "accept nil dialog type keeps pending", accept: true, type: nil, shouldClear: false),
        DialogCase(label: "missing result on closed alert keeps pending", accept: nil, type: "alert", shouldClear: false),
    ]

    @Test(arguments: dialogCases)
    func didHandleDialogClearsOnlyWhenBeforeUnloadIsDismissed(_ testCase: DialogCase) {
        let initial = MCPPendingNavigation.State(document: "L1", url: "https://a.test/")
        var pending = MCPPendingNavigation(current: initial)
        pending.didHandleDialog(accept: testCase.accept, type: testCase.type)
        #expect(pending.current == (testCase.shouldClear ? nil : initial), "\(testCase.label)")
    }
}
