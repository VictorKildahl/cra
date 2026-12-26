/// Bytes queued for an MCP client that hasn't read them yet, and whether Cra goes on reading from it. A client that
/// writes and never reads would otherwise grow the queue without limit. Reading stops rather than the connection
/// closing: one reply may be messageLimit long and inFlightLimit of them may be due, so a healthy client can be far behind.
public struct MCPWriteBacklog {
    public static let pauseAbove = MCPProtocol.messageLimit
    /// Well below pauseAbove, so a slow reader doesn't switch reading on and off with every write.
    public static let resumeAt = pauseAbove / 4

    public private(set) var bytes = 0
    public init() {}

    public var shouldPause: Bool { bytes > Self.pauseAbove }
    public var mayResume: Bool { bytes <= Self.resumeAt }

    public mutating func queued(_ count: Int) { bytes += count }
    public mutating func wrote(_ count: Int) { bytes -= count }
    public mutating func clear() { bytes = 0 }
}
