import Foundation

/// Agents hold a place in Cra for as long as their session runs, quiet or not, and there are `MCPProtocol.clientLimit` of
/// them (#459). When Cra is nearly full it asks the ones quiet the longest to give theirs back: their bridge lets go and
/// connects again by itself at the next tool call, so the agent never notices (MCPOnDemand.idleNotice).
public enum MCPIdleRelease {
    /// Connections open from which Cra asks: three quarters of its places.
    public static let nearlyFull = MCPProtocol.clientLimit * 3 / 4
    /// How long an agent has asked for nothing before its place counts as free to give away.
    public static let quietFor: TimeInterval = 15 * 60

    /// Who to ask with `open` places taken: the longest quiet first, and no more than it takes to be under `nearlyFull`, so
    /// the others keep their connection. `quiet`: when each agent that could reconnect without losing anything last had an answer.
    public static func ask<ID>(open: Int, quiet: [(id: ID, since: Date)], now: Date) -> [ID] {
        guard open >= nearlyFull else { return [] }
        return quiet.filter { now.timeIntervalSince($0.since) >= quietFor }
            .sorted { $0.since < $1.since }
            .prefix(open - nearlyFull + 1)
            .map(\.id)
    }
}
