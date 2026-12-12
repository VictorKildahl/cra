import CraCore
import Testing

struct PageCaptureReadinessTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1554"))
    func uncommittedDownloadOr204IsRejectedEverywhere() {
        #expect(PageCaptureReadiness.automaticProblem(isCreated: true, isClosed: false, isLoading: false, hasCommittedLoad: false) == .uncommitted)
        #expect(PageCaptureReadiness.explicitProblem(isCreated: true, isClosed: false, hasCommittedLoad: false, hasCommittedDocument: false) == .uncommitted)
        #expect(PageCaptureReadiness.explicitProblem(isCreated: true, isClosed: false, hasCommittedLoad: false, hasCommittedDocument: false, allowsPriorDocument: false) == .uncommitted)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1554"))
    func committedPageIsAllowedWhenAutomaticIsIdle() {
        #expect(PageCaptureReadiness.automaticProblem(isCreated: true, isClosed: false, isLoading: false, hasCommittedLoad: true) == nil)
        #expect(PageCaptureReadiness.automaticProblem(isCreated: true, isClosed: false, isLoading: true, hasCommittedLoad: true) == .uncommitted)
        #expect(PageCaptureReadiness.explicitProblem(isCreated: true, isClosed: false, hasCommittedLoad: true, hasCommittedDocument: false) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1554"))
    func priorDocumentAllowsExplicitCaptureAfterSubsequentDownloadButSkipsAutomaticAndStrictMCP() {
        #expect(PageCaptureReadiness.automaticProblem(isCreated: true, isClosed: false, isLoading: false, hasCommittedLoad: false) == .uncommitted)
        #expect(PageCaptureReadiness.explicitProblem(isCreated: true, isClosed: false, hasCommittedLoad: false, hasCommittedDocument: true) == nil)
        #expect(PageCaptureReadiness.explicitProblem(isCreated: true, isClosed: false, hasCommittedLoad: false, hasCommittedDocument: true, allowsPriorDocument: false) == .uncommitted)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1554"))
    func uncreatedAndClosedPagesTakePrecedenceAndHaveMessages() {
        #expect(PageCaptureReadiness.automaticProblem(isCreated: false, isClosed: false, isLoading: false, hasCommittedLoad: true) == .notCreated)
        #expect(PageCaptureReadiness.automaticProblem(isCreated: true, isClosed: true, isLoading: false, hasCommittedLoad: true) == .closed)
        #expect(PageCaptureReadiness.explicitProblem(isCreated: false, isClosed: true, hasCommittedLoad: false, hasCommittedDocument: false) == .notCreated)
        #expect(PageCaptureReadiness.explicitProblem(isCreated: true, isClosed: true, hasCommittedLoad: true, hasCommittedDocument: true) == .closed)
        for rejection in [PageCaptureReadiness.Rejection.notCreated, .closed, .uncommitted] {
            #expect(!PageCaptureReadiness.message(for: rejection).isEmpty)
        }
    }
}
