import Foundation

/// The colours a page showed while it opened, frame by frame, as `cra://debug?pageColours=` records them, and when it
/// has seen enough. A recording of a fixed length ended before the page drew on a busy Mac (page-pre-frame-canvas), so
/// one that waits for the page's colour ends a moment after it has settled there.
public struct ShownColours: Sendable {
    public struct Run: Equatable, Sendable {
        public let colour: String
        public var count: Int
        public init(colour: String, count: Int) {
            self.colour = colour
            self.count = count
        }
    }

    /// Frames in a row of the awaited colour that end the recording: half a second, so a flash right after it still shows.
    public static let settledFrames = 30

    /// "RRGGBB", as sampled.
    public private(set) var runs: [Run] = []
    /// The colours to see in this order, the last one the page's own; none records for the full time.
    private var awaited: [String]
    /// How many of the last frames were the page's own colour, whatever the display's profile made of it.
    private var settled = 0

    /// "000000,0D1117": the canvas first, so a page of the same colour under a Peek doesn't pass for the Peek's.
    public init(awaiting colours: String? = nil) { awaited = colours?.split(separator: ",").map(String.init) ?? [] }

    public mutating func add(_ colour: String) {
        if runs.last?.colour == colour { runs[runs.count - 1].count += 1 } else { runs.append(Run(colour: colour, count: 1)) }
        guard let next = awaited.first else { return }
        let seen = Self.channelDistance(colour, next) <= 8
        if awaited.count > 1 {
            if seen { awaited.removeFirst() }
        } else {
            settled = seen ? settled + 1 : 0
        }
    }

    public var isSettled: Bool { settled >= Self.settledFrames }

    /// "000000x40 0D1117x30", or "none".
    public var text: String { runs.isEmpty ? "none" : runs.map { "\($0.colour)x\($0.count)" }.joined(separator: " ") }

    /// The largest difference in one channel of two "RRGGBB" colours; 255 when either isn't one.
    public static func channelDistance(_ a: String, _ b: String) -> Int {
        guard let lhs = Int(a, radix: 16), let rhs = Int(b, radix: 16) else { return 255 }
        func delta(_ shift: Int) -> Int { abs(((lhs >> shift) & 255) - ((rhs >> shift) & 255)) }
        return max(delta(16), delta(8), delta(0))
    }
}
