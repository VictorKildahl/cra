import CraCore
import Foundation
import Testing

struct MCPDownloadObservationTests {
    @Test func firstReportIsObservedOnceAndIgnoresDuplicateOrPreExistingProgress() {
        var observation = MCPDownloadObservation()
        #expect(!observation.observed)

        // Pre-existing download (firstReport == false) never counts.
        observation.record(id: 9, state: .inProgress, firstReport: false)
        observation.record(id: 9, state: .complete, firstReport: false)
        #expect(!observation.observed)

        // First report of a new download counts; repeated progress and completion keep it observed.
        observation.record(id: 10, state: .inProgress, firstReport: true)
        #expect(observation.observed)
        observation.record(id: 10, state: .inProgress, firstReport: false)
        observation.record(id: 10, state: .complete, firstReport: false)
        #expect(observation.observed)

        // A later action starts a fresh observation; old download progress does not repeat.
        var next = MCPDownloadObservation()
        next.record(id: 10, state: .inProgress, firstReport: false)
        next.record(id: 10, state: .complete, firstReport: false)
        #expect(!next.observed)
    }

    @Test func immediateCompleteFirstReportIsObserved() {
        var observation = MCPDownloadObservation()
        observation.record(id: 20, state: .complete, firstReport: true)
        #expect(observation.observed)
    }

    @Test func cancelledInterruptedAndRemovedDownloadsAreClearedOrIgnored() {
        for terminal: MCPDownloadObservation.State in [.cancelled, .interrupted, .removed] {
            var observation = MCPDownloadObservation()
            observation.record(id: 30, state: terminal, firstReport: true)
            #expect(!observation.observed)

            observation.record(id: 31, state: .inProgress, firstReport: true)
            #expect(observation.observed)
            observation.record(id: 31, state: terminal, firstReport: false)
            #expect(!observation.observed)
        }
    }

    @Test func secondQualifyingDownloadSurvivesFirstCancellation() {
        var observation = MCPDownloadObservation()
        observation.record(id: 40, state: .inProgress, firstReport: true)
        observation.record(id: 41, state: .inProgress, firstReport: true)
        observation.record(id: 40, state: .cancelled, firstReport: false)
        #expect(observation.observed)
    }

    @Test func changesAddsPresenceOnlyObservedDownloadFlag() {
        #expect(MCPChanges.addingObservedDownload(false, to: [:]).isEmpty)
        let unchanged = MCPChanges.addingObservedDownload(false, to: ["added": ["button \"Go\" e1"]])
        #expect(unchanged["observedDownload"] == nil)
        #expect(unchanged["added"] as? [String] == ["button \"Go\" e1"])

        let onlyDownload = MCPChanges.addingObservedDownload(true, to: [:])
        #expect(onlyDownload.count == 1)
        #expect(onlyDownload["observedDownload"] as? Bool == true)

        let withDiff = MCPChanges.addingObservedDownload(true, to: ["added": ["button \"Done\" e1"]])
        #expect(withDiff.count == 2)
        #expect(withDiff["added"] as? [String] == ["button \"Done\" e1"])
        #expect(withDiff["observedDownload"] as? Bool == true)

        let unavailable = MCPChanges.addingObservedDownload(true, to: MCPChanges.unavailable(.after))
        #expect(unavailable["diffUnavailable"] as? Bool == true)
        #expect(unavailable["observedDownload"] as? Bool == true)
    }
}
