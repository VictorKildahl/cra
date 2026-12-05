import Foundation

/// What a Notify Me sentence asks for, read once from the sentence alone (never with page text, so a page can't steer
/// it) and kept on the watch until the sentence changes. A sentence about a number crossing an amount or moving one
/// way ("the price drops below $300", "the price goes down") is decided in code (`decide`); any other sentence is
/// judged by the model through `question`, a yes-or-no question one line of the page can answer.
public struct PageWatchCondition: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The number ends up under `limit`.
        case below
        /// The number ends up over `limit`.
        case above
        case decreases
        case increases
        /// Not about a number: the model judges it.
        case other
    }

    /// A question or the name of a number is one line, at most this long.
    public static let maximumTextLength = 300

    public var kind: Kind
    /// The amount `below` and `above` compare with.
    public var limit: Double?
    /// What the number is, in the sentence's words ("price", "Preis"), for the model to find it on the page.
    public var quantity: String
    /// The sentence as a yes-or-no question about one line of the page.
    public var question: String

    public init(kind: Kind, limit: Double? = nil, quantity: String = "", question: String) {
        self.kind = kind
        self.limit = limit
        self.quantity = Self.clean(quantity)
        self.question = Self.clean(question)
    }

    /// Whether this is decided by comparing numbers.
    public var isNumeric: Bool { kind != .other }

    /// Whether the page is asked about when the watch begins (`PageWatchJudging.judgeBaseline`): a limit can already
    /// be met, and `decide` without an old value says so.
    public var judgedAtBaseline: Bool { kind == .below || kind == .above }

    /// The model's reading of `sentence` (`PageWatchConditionReply`) and its `question`, checked: an amount the sentence
    /// doesn't contain is dropped, a direction with an amount becomes a limit, a limit without an amount a direction,
    /// and an empty question is the sentence itself.
    public init(reply: PageWatchConditionReply, question: String, sentence: String) {
        let sentence = PageWatch.cleanLookFor(sentence)
        // The amount must be one the person wrote: the model, not the page, is the only source here, but a number it
        // made up would still decide every check.
        let limit = PageWatchAmount.found(reply.amount, in: [sentence])?.value
        let kind: Kind
        switch reply.direction {
        // "Drops below $300" has a direction and an amount, and the small model often names only the direction
        // (measured: "goes down" with amount "$300"); with an amount it is a limit either way.
        case .fallsBelow, .goesDown: kind = limit == nil ? .decreases : .below
        case .risesAbove, .goesUp: kind = limit == nil ? .increases : .above
        case .none: kind = .other
        }
        let quantity = Self.clean(reply.number)
        let asked = Self.clean(question)
        self.init(kind: kind, limit: kind == .below || kind == .above ? limit : nil,
                  quantity: kind == .other ? "" : quantity.isEmpty ? sentence : quantity,
                  question: asked.isEmpty ? sentence : asked)
    }

    /// Whether the number going from `before` to `after` is what was asked for, or nil when that can't be told (no new
    /// value, or a direction without the old one): the model judges it then. Below a limit counts when the number is
    /// under it and lower than before, so a price already under it that rises again (still under) doesn't notify.
    public func decide(before: Double?, after: Double?) -> Bool? {
        guard let after else { return nil }
        switch kind {
        case .below:
            guard let limit else { return nil }
            return after < limit && (before.map { after < $0 } ?? true)
        case .above:
            guard let limit else { return nil }
            return after > limit && (before.map { after > $0 } ?? true)
        case .decreases:
            return before.map { after < $0 }
        case .increases:
            return before.map { after > $0 }
        case .other:
            return nil
        }
    }

    private enum CodingKeys: String, CodingKey { case kind, limit, quantity, question }

    /// A kind this Cra doesn't know (a newer one's) fails the condition, which the watch then drops and asks for again.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(Kind.self, forKey: .kind)
        let limit = try? c.decodeIfPresent(Double.self, forKey: .limit)
        guard kind != .below && kind != .above || limit != nil else {
            throw DecodingError.dataCorruptedError(forKey: .limit, in: c, debugDescription: "a limit without its amount")
        }
        self.init(kind: kind, limit: limit, quantity: (try? c.decodeIfPresent(String.self, forKey: .quantity)) ?? "",
                  question: try c.decode(String.self, forKey: .question))
    }

    static func clean(_ text: String) -> String {
        String(PageWatch.oneLine(text).prefix(maximumTextLength))
    }
}

/// The model's reading of a sentence, as plain values (the app's @Generable answer maps onto this).
public struct PageWatchConditionReply: Equatable, Sendable {
    public enum Direction: Equatable, Sendable { case fallsBelow, risesAbove, goesDown, goesUp, none }

    /// What the number is, or empty.
    public var number: String
    public var direction: Direction
    /// The amount the sentence names, as written, or empty.
    public var amount: String

    public init(number: String, direction: Direction, amount: String) {
        self.number = number
        self.direction = direction
        self.amount = amount
    }
}
