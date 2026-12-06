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
    /// The number is an amount taken off: a discount, a saving, a price cut. A shop writes it with a minus as often as
    /// without (amazon.de's badge is "-40 %", others say "Save 40%" or "40 % Rabatt"), so it counts by its size and
    /// "a discount of at least 30%" is met by "-40 %". Every other number keeps the page's sign: a temperature, a
    /// balance, a share's change for the day.
    ///
    /// Its limit is met at the amount itself: discounts come in round numbers, "at least 30%" is how a person asks
    /// for one, and the model reads that the same as "more than 30%".
    public var isReduction: Bool

    public init(kind: Kind, limit: Double? = nil, quantity: String = "", question: String, isReduction: Bool = false) {
        self.kind = kind
        self.isReduction = isReduction && kind != .other
        self.limit = self.isReduction ? limit.map(abs) : limit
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
    /// a discount's direction is up, and an empty question is the sentence itself.
    public init(reply: PageWatchConditionReply, question: String, sentence: String) {
        let sentence = PageWatch.cleanLookFor(sentence)
        // The amount must be one the person wrote: the model, not the page, is the only source here, but a number it
        // made up would still decide every check.
        let limit = PageWatchAmount.found(reply.amount, in: [sentence])?.value
        let read: Kind
        switch reply.direction {
        // "Drops below $300" has a direction and an amount, and the small model often names only the direction
        // (measured: "goes down" with amount "$300"); with an amount it is a limit either way.
        case .fallsBelow, .goesDown: read = limit == nil ? .decreases : .below
        case .risesAbove, .goesUp: read = limit == nil ? .increases : .above
        case .none: read = .other
        }
        // A discount is watched for growing. Measured: the model reads "a discount of at least 30%" and "50% off or
        // more" as falling below the amount (it is the price that falls), four of ten such sentences.
        let grows: [Kind: Kind] = reply.isReduction ? [.below: .above, .decreases: .increases] : [:]
        let kind = grows[read] ?? read
        let quantity = Self.clean(reply.number)
        let asked = Self.clean(question)
        self.init(kind: kind, limit: kind == .below || kind == .above ? limit : nil,
                  quantity: kind == .other ? "" : quantity.isEmpty ? sentence : quantity,
                  question: asked.isEmpty ? sentence : asked, isReduction: reply.isReduction)
    }

    /// Whether the number going from `before` to `after` is what was asked for, or nil when that can't be told (no new
    /// value, or a direction without the old one): the model judges it then. Below a limit counts when the number is
    /// under it and lower than before, so a price already under it that rises again (still under) doesn't notify.
    /// An amount taken off is compared by its size (`isReduction`).
    public func decide(before: Double?, after: Double?) -> Bool? {
        let before = isReduction ? before.map(abs) : before
        guard let after = isReduction ? after.map(abs) : after else { return nil }
        switch kind {
        case .below:
            guard let limit else { return nil }
            return (after < limit || isReduction && after == limit) && (before.map { after < $0 } ?? true)
        case .above:
            guard let limit else { return nil }
            return (after > limit || isReduction && after == limit) && (before.map { after > $0 } ?? true)
        case .decreases:
            return before.map { after < $0 }
        case .increases:
            return before.map { after > $0 }
        case .other:
            return nil
        }
    }

    private enum CodingKeys: String, CodingKey { case kind, limit, quantity, question, isReduction = "reduction" }

    /// A kind this Cra doesn't know (a newer one's) fails the condition, which the watch then drops and asks for again.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(Kind.self, forKey: .kind)
        let limit = try? c.decodeIfPresent(Double.self, forKey: .limit)
        guard kind != .below && kind != .above || limit != nil else {
            throw DecodingError.dataCorruptedError(forKey: .limit, in: c, debugDescription: "a limit without its amount")
        }
        self.init(kind: kind, limit: limit, quantity: (try? c.decodeIfPresent(String.self, forKey: .quantity)) ?? "",
                  question: try c.decode(String.self, forKey: .question),
                  isReduction: (try? c.decodeIfPresent(Bool.self, forKey: .isReduction)) ?? false)
    }

    /// `reduction` is written only when true, so a watch for anything else is saved as it was before the key existed.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encodeIfPresent(limit, forKey: .limit)
        try c.encode(quantity, forKey: .quantity)
        try c.encode(question, forKey: .question)
        if isReduction { try c.encode(true, forKey: .isReduction) }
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
    /// Whether the number is an amount taken off, such as a discount (`PageWatchCondition.isReduction`).
    public var isReduction: Bool

    public init(number: String, direction: Direction, amount: String, isReduction: Bool = false) {
        self.number = number
        self.direction = direction
        self.amount = amount
        self.isReduction = isReduction
    }
}
