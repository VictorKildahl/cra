import Foundation

/// How the downloads a sidebar tab started ended. Only that they did: the file's name, address and place are the
/// user's, and stay out of an agent's answers as in an action's change report (MCPDownloadObservation).
public struct MCPDownloadEndings: Equatable, Sendable {
    public static let limit = 100

    public struct Ending: Equatable, Sendable {
        public let id: Int
        public let status: String
        public let at: Date
    }

    private var endings: [Ending] = []

    public init() {}

    public mutating func record(id: UInt32, state: MCPDownloadObservation.State, at date: Date) {
        let status: String
        switch state {
        case .complete: status = "completed"
        case .cancelled: status = "cancelled"
        case .interrupted: status = "failed"
        case .inProgress:
            // A failed download can be resumed: it hasn't ended after all.
            endings.removeAll { $0.id == Int(id) }
            return
        case .removed: return
        }
        // Chromium reports a finished download more than once.
        guard !endings.contains(where: { $0.id == Int(id) && $0.status == status }) else { return }
        endings.removeAll { $0.id == Int(id) }
        endings.append(Ending(id: Int(id), status: status, at: date))
        if endings.count > Self.limit { endings.removeFirst(endings.count - Self.limit) }
    }

    public func first(in window: MCPEventWait.Window) -> Ending? {
        let seen = window.excluded(.download)
        return endings.first { $0.at.isAtOrAfter(window.since) && !seen.contains($0.id) }
    }
}
