import CraCore
import Foundation
import Testing

/// What a Notify Me sentence asks for, as read from the sentence, and the comparisons that decide a number.
struct PageWatchConditionTests {
    func reading(_ direction: PageWatchConditionReply.Direction, amount: String = "", number: String = "price",
                 sentence: String = "the price drops below $300", question: String = "Is the price below $300?") -> PageWatchCondition {
        PageWatchCondition(reply: PageWatchConditionReply(number: number, direction: direction, amount: amount), question: question, sentence: sentence)
    }

    @Test func aDirectionWithAnAmountIsALimit() {
        // Measured: the model reads "drops below $300" as "goes down" with the amount $300.
        #expect(reading(.goesDown, amount: "$300") == PageWatchCondition(kind: .below, limit: 300, quantity: "price", question: "Is the price below $300?"))
        #expect(reading(.fallsBelow, amount: "$300").kind == .below)
        #expect(reading(.risesAbove, amount: "$300").kind == .above && reading(.goesUp, amount: "$300").limit == 300)
        let german = reading(.fallsBelow, amount: "150 Euro", number: "Preis", sentence: "Benachrichtige mich, wenn der Preis unter 150 Euro fällt")
        #expect(german.kind == .below && german.limit == 150 && german.quantity == "Preis")
    }

    @Test func aLimitWithoutAnAmountIsADirection() {
        #expect(reading(.goesDown, sentence: "the price goes down") == PageWatchCondition(kind: .decreases, quantity: "price", question: "Is the price below $300?"))
        #expect(reading(.fallsBelow, sentence: "the price falls").kind == .decreases)
        #expect(reading(.risesAbove, sentence: "the price rises").kind == .increases)
        #expect(reading(.goesUp, sentence: "the price rises").limit == nil)
    }

    /// An amount the sentence doesn't hold would decide every check, so only the person's own numbers count.
    @Test func anAmountTheSentenceDoesNotHoldIsDropped() {
        let made = reading(.fallsBelow, amount: "$250")
        #expect(made.kind == .decreases && made.limit == nil)
    }

    @Test func aSentenceNotAboutANumberIsAQuestion() {
        let size = reading(.none, number: "EU 42", sentence: "size EU 42 is available", question: "Is size EU 42 available?")
        #expect(size == PageWatchCondition(kind: .other, question: "Is size EU 42 available?"))
        #expect(!size.isNumeric && size.quantity.isEmpty && size.limit == nil)
        #expect(reading(.none, sentence: " it is back\nin stock ", question: "  ").question == "it is back in stock", "no question: the sentence")
        #expect(reading(.goesDown, number: " ", sentence: "it gets cheaper").quantity == "it gets cheaper", "no name for the number: the sentence")
        #expect(PageWatchCondition(kind: .other, question: String(repeating: "q", count: 400)).question.count == PageWatchCondition.maximumTextLength)
    }

    @Test func belowALimitIsLowerThanItAndThanBefore() {
        let below = PageWatchCondition(kind: .below, limit: 300, question: "q")
        #expect(below.decide(before: 349.99, after: 279.99) == true)
        #expect(below.decide(before: 349.99, after: 319.99) == false, "a drop that stays above")
        #expect(below.decide(before: 349.99, after: 300) == false, "at the limit is not below it")
        #expect(below.decide(before: 279.99, after: 289.99) == false, "under it already, and rising")
        #expect(below.decide(before: 279.99, after: 269.99) == true, "a further drop")
        #expect(below.decide(before: nil, after: 279.99) == true, "a price that only appeared")
        #expect(below.decide(before: 349.99, after: nil) == nil, "no new price: can't tell")
    }

    @Test func aboveALimitIsHigherThanItAndThanBefore() {
        let above = PageWatchCondition(kind: .above, limit: 30, question: "q")
        #expect(above.decide(before: 25, after: 31) == true)
        #expect(above.decide(before: 25, after: 29) == false)
        #expect(above.decide(before: 35, after: 33) == false)
        #expect(above.decide(before: nil, after: 31) == true)
    }

    @Test func aDirectionNeedsBothValues() {
        let down = PageWatchCondition(kind: .decreases, question: "q"), up = PageWatchCondition(kind: .increases, question: "q")
        #expect(down.decide(before: 349.99, after: 379.99) == false && down.decide(before: 349.99, after: 319.99) == true)
        #expect(up.decide(before: 349.99, after: 379.99) == true && up.decide(before: 349.99, after: 349.99) == false)
        #expect(down.decide(before: nil, after: 300) == nil && up.decide(before: nil, after: 300) == nil)
        #expect(PageWatchCondition(kind: .other, question: "q").decide(before: 1, after: 2) == nil)
        #expect(PageWatchCondition(kind: .below, question: "q").decide(before: 1, after: 0) == nil, "a limit without its amount")
    }

    @Test func aStoredConditionLoadsOrIsReadAgain() throws {
        let decoder = JSONDecoder()
        let kept = try decoder.decode(PageWatchCondition.self, from: Data(#"{"kind":"below","limit":100,"quantity":"price","question":"Is it under $100?"}"#.utf8))
        #expect(kept == PageWatchCondition(kind: .below, limit: 100, quantity: "price", question: "Is it under $100?"))
        #expect(try decoder.decode(PageWatchCondition.self, from: Data(#"{"kind":"other","question":"Is it open?"}"#.utf8)).quantity.isEmpty)
        for unreadable in [#"{"kind":"between","question":"q"}"#, #"{"kind":"below","question":"q"}"#, #"{"kind":"other"}"#] {
            #expect(throws: (any Error).self) { try decoder.decode(PageWatchCondition.self, from: Data(unreadable.utf8)) }
        }
    }

    /// "Below -5": the limit keeps its sign, also when the model copies the amount without it, and a fall from -4 to
    /// -6 is the drop asked for while a rise from -6 to -4 is not.
    @Test func aLimitBelowZeroKeepsItsSign() {
        for amount in ["-5", "5", "-5 degrees"] {
            let c = PageWatchCondition(reply: PageWatchConditionReply(number: "temperature", direction: .fallsBelow, amount: amount),
                                       question: "Is the temperature below -5?", sentence: "the temperature drops below -5")
            #expect(c.kind == .below && c.limit == -5, "\(amount)")
            #expect(c.decide(before: -4, after: -6) == true)
            #expect(c.decide(before: -6, after: -4) == false)
        }
    }

    /// A discount counts by its size: shops write "-40 %" and "Save 40%" for the same thing, and the person writes
    /// "30%" either way. A number that isn't an amount taken off keeps its sign (`aLimitBelowZeroKeepsItsSign`).
    @Test func aDiscountCountsByItsSize() {
        for amount in ["30%", "-30%"] {
            let c = PageWatchCondition(reply: PageWatchConditionReply(number: "discount", direction: .risesAbove, amount: amount, isReduction: true),
                                       question: "Is the discount more than 30%?", sentence: "the discount is more than \(amount)")
            #expect(c.kind == .above && c.limit == 30 && c.isReduction, "\(amount)")
            #expect(c.decide(before: -25, after: -40) == true, "a badge that went from -25 % to -40 %")
            #expect(c.decide(before: 25, after: 40) == true, "Save 25% to Save 40%")
            #expect(c.decide(before: nil, after: -40) == true, "a badge that only appeared")
            #expect(c.decide(before: -15, after: -25) == false, "a bigger discount that stays under the limit")
            #expect(c.decide(before: -50, after: -40) == false, "over the limit already, and shrinking")
        }
        // "A discount of at least 30%", as the model reads it: falling below 30 (the price falls). And at 30 it is met.
        let atLeast = PageWatchCondition(reply: PageWatchConditionReply(number: "30%", direction: .fallsBelow, amount: "30%", isReduction: true),
                                         question: "Is there a discount of at least 30%?", sentence: "a discount of at least 30%")
        #expect(atLeast.kind == .above && atLeast.limit == 30)
        #expect(atLeast.decide(before: -25, after: -30) == true && atLeast.decide(before: nil, after: -30) == true, "at the amount")
        #expect(atLeast.decide(before: -25, after: -29) == false)
        #expect(atLeast.decide(before: -30, after: -30) == false, "no bigger than before")
        let saving = PageWatchCondition(reply: PageWatchConditionReply(number: "saving", direction: .goesDown, amount: "", isReduction: true),
                                        question: "q", sentence: "the saving gets bigger")
        #expect(saving.kind == .increases)
        let grows = PageWatchCondition(kind: .increases, quantity: "discount", question: "q", isReduction: true)
        #expect(grows.decide(before: -25, after: -40) == true && grows.decide(before: -40, after: -25) == false)
        let change = PageWatchCondition(kind: .above, limit: 5, quantity: "change", question: "q")
        #expect(change.decide(before: 1, after: -6) == false, "a share down 6% is not up more than 5%")
        #expect(!PageWatchCondition(kind: .other, question: "q", isReduction: true).isReduction, "only a number is taken off")
    }

    /// page-watches.json: `reduction` is kept with the condition, and a condition without it is saved as before.
    @Test func aDiscountIsStoredWithTheCondition() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let discount = PageWatchCondition(kind: .above, limit: 30, quantity: "discount", question: "q", isReduction: true)
        let saved = try encoder.encode(discount)
        #expect(String(decoding: saved, as: UTF8.self) == #"{"kind":"above","limit":30,"quantity":"discount","question":"q","reduction":true}"#)
        #expect(try JSONDecoder().decode(PageWatchCondition.self, from: saved) == discount)
        let price = PageWatchCondition(kind: .below, limit: 100, quantity: "price", question: "q")
        #expect(String(decoding: try encoder.encode(price), as: UTF8.self) == #"{"kind":"below","limit":100,"quantity":"price","question":"q"}"#)
        #expect(try JSONDecoder().decode(PageWatchCondition.self, from: Data(#"{"kind":"below","limit":100,"question":"q"}"#.utf8)).isReduction == false)
    }
}
