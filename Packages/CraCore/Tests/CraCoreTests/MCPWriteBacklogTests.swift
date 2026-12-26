import CraCore
import Testing

struct MCPWriteBacklogTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/2715")) func readingStopsAboveOneMarkAndResumesAtALowerOne() {
        var backlog = MCPWriteBacklog()
        #expect(!backlog.shouldPause && backlog.mayResume)
        backlog.queued(MCPWriteBacklog.pauseAbove)
        #expect(!backlog.shouldPause && !backlog.mayResume)
        backlog.queued(1)
        #expect(backlog.shouldPause && !backlog.mayResume)
        // Between the marks neither applies, so whichever state the connection is in stays.
        backlog.wrote(MCPWriteBacklog.pauseAbove - MCPWriteBacklog.resumeAt)
        #expect(backlog.bytes == MCPWriteBacklog.resumeAt + 1)
        #expect(!backlog.shouldPause && !backlog.mayResume)
        backlog.wrote(1)
        #expect(!backlog.shouldPause && backlog.mayResume)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/2715")) func clearingForgetsWhatWasQueued() {
        var backlog = MCPWriteBacklog()
        backlog.queued(MCPWriteBacklog.pauseAbove * 2)
        backlog.clear()
        #expect(backlog.bytes == 0 && backlog.mayResume)
    }
}
