import Foundation

/// The tools waiting to debug Cra (#2427), one question on screen at a time. Allowing lets in only the connection it
/// was asked for, so the next one gets a question of its own. Refusing refuses everyone waiting too: a tool that opens
/// connections in a loop then can't stack up questions until one is allowed by mistake.
public struct DebuggingRequests: Equatable, Sendable {
    /// The connections waiting, oldest first. The question on screen is about the first.
    public private(set) var waiting: [Int] = []
    private var last = 0

    public init() {}

    /// A tool asks. `asks`: no question is up, so this one shows now.
    public mutating func add() -> (id: Int, asks: Bool) {
        last += 1
        waiting.append(last)
        return (last, waiting.count == 1)
    }

    /// What the user's answer decides.
    public struct Outcome: Equatable, Sendable {
        public let allowed: Int?
        public let refused: [Int]
        /// Another connection waits: ask again, about that one.
        public let asksAgain: Bool

        public init(allowed: Int?, refused: [Int], asksAgain: Bool) {
            self.allowed = allowed
            self.refused = refused
            self.asksAgain = asksAgain
        }
    }

    /// The question on screen is answered; closing it without an answer is a no.
    public mutating func answer(allow: Bool) -> Outcome {
        guard let first = waiting.first else { return Outcome(allowed: nil, refused: [], asksAgain: false) }
        guard allow else {
            defer { waiting = [] }
            return Outcome(allowed: nil, refused: waiting, asksAgain: false)
        }
        waiting.removeFirst()
        return Outcome(allowed: first, refused: [], asksAgain: !waiting.isEmpty)
    }

    public static var title: String { L10n.tr("Let a tool on this Mac control Cra?") }

    public static var message: String {
        L10n.tr("It will see and control everything open in Cra, including the sites you\u{2019}re signed in to. Allow it only if you just started the tool yourself. You can turn this off at chrome://inspect.")
            .replacingOccurrences(of: "://", with: ":/\u{2060}/\u{2060}") // the address stays on one line
    }
}
