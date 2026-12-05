import CraCore
import Foundation
import Testing

/// Notify Me's stages with a scripted model: which calls a change takes, what their answers are checked against, and
/// the verdict and words they come to.
struct PageWatchJudgingTests {
    /// The model as a script: each stage's reply, and the requests it got.
    final class Script: @unchecked Sendable {
        var condition = PageWatchReply.answer(PageWatchConditionReply(number: "", direction: .none, amount: ""))
        var question = PageWatchReply.answer("Is it in stock?")
        var amounts = PageWatchReply.answer(PageWatchAmountsReply(before: "", after: ""))
        var evidence = PageWatchReply.answer(0)
        var line = PageWatchReply.answer(PageWatchLineAnswer.no)
        var lines = PageWatchReply.answer(PageWatchLineAnswer.no)
        var anyChange = PageWatchReply.answer(PageWatchAnswer(matches: false, summary: "Only the date changed."))
        var asked: [PageWatchModelRequest] = []
        /// Run before a stage answers.
        var before: (PageWatchPrompt.Stage) -> Void = { _ in }

        var stages: [PageWatchPrompt.Stage] { asked.map(\.stage) }

        var calls: PageWatchModelCalls {
            PageWatchModelCalls(condition: { self.reply($0, self.condition) }, question: { self.reply($0, self.question) },
                                amounts: { self.reply($0, self.amounts) }, evidence: { self.reply($0, self.evidence) },
                                line: { self.reply($0, self.line) }, lines: { self.reply($0, self.lines) },
                                anyChange: { self.reply($0, self.anyChange) })
        }

        private func reply<Value>(_ request: PageWatchModelRequest, _ value: PageWatchReply<Value>) -> PageWatchReply<Value> {
            asked.append(request)
            before(request.stage)
            return value
        }
    }

    let restock = PageWatchDiff(old: ["Kettle", "$120", "Sold out", "Notify me"], new: ["Kettle", "$120", "In stock", "Add to basket"])
    let priceDrop = PageWatchDiff(old: ["Kettle", "$349.99", "In stock"], new: ["Kettle", "$279.99", "You save $70.00", "In stock"])

    func watch(_ lookFor: String, _ condition: PageWatchCondition? = nil) -> PageWatch {
        PageWatch(url: "https://shop.example.com/kettle", title: "Kettle", lookFor: lookFor, createdAt: .distantPast, condition: condition)
    }

    let stock = PageWatchCondition(kind: .other, question: "Is it in stock?")
    let under300 = PageWatchCondition(kind: .below, limit: 300, quantity: "price", question: "Is the price below $300?")

    // MARK: Numbers

    /// The model copied -6 as 6: the comparison uses the page's value, and so does what the notification says.
    @Test func aCorrectedSignIsShownAsThePageHasIt() async {
        let below = PageWatchCondition(kind: .below, limit: -5, quantity: "temperature", question: "Is the temperature below -5?")
        let diff = PageWatchDiff(old: ["Oslo", "Now: -4°C"], new: ["Oslo", "Now: -6°C"])
        for (before, after, summary) in [("4°C", "6°C", "-6°C, was -4°C"), ("-4°C", "6°C", "-6°C, was -4°C"),
                                         ("-4°C", "-6°C", "-6°C, was -4°C")] {
            let script = Script()
            script.amounts = .answer(PageWatchAmountsReply(before: before, after: after))
            let result = await PageWatchJudging.judge(watch("the temperature drops below -5", below), diff: diff, language: "English", calls: script.calls)
            #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: summary)), "\(before), \(after)")
        }
    }

    /// amazon.de's product page on 5 Dec 2026 (a Belkin AirTag holder): the discount is a line of its own, "-40 %",
    /// above the price. A watch for a discount takes it as 40, and the notification shows it as the page writes it.
    @Test func aDiscountBadgeWithAMinusIsTheDiscount() async {
        let discount = PageWatchCondition(kind: .above, limit: 30, quantity: "discount", question: "Is the discount more than 30%?", isReduction: true)
        let page = { (badge: String, price: String) in
            ["Belkin AirTag Hülle mit Karabinerhaken", "Befristetes Angebot", "\(price) € mit \(badge) Prozent Einsparungen", "-\(badge) %",
             "\(price)€", "UVP: 19,99 €", "KOSTENFREIE Retouren"]
        }
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "-25 %", after: "-40 %"))
        let sentence = "the discount is more than 30%"
        var result = await PageWatchJudging.judge(watch(sentence, discount), diff: PageWatchDiff(old: page("25", "14,99"), new: page("40", "11,99")),
                                                  language: "English", calls: script.calls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "-40 %, was -25 %")))
        #expect(result.reading == "-40 %")
        #expect(script.stages == [.amounts] && script.asked[0].fitted.instructions.contains("how much is taken off a price"),
                "asked for the discount, not the price")
        // The watch's first look at a page that already shows it.
        result = await PageWatchJudging.judgeBaseline(discount, lines: page("40", "11,99"), calls: script.calls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "-40 %")))
        // A bigger discount that stays under the limit.
        script.amounts = .answer(PageWatchAmountsReply(before: "-15 %", after: "-25 %"))
        result = await PageWatchJudging.judge(watch(sentence, discount), diff: PageWatchDiff(old: page("15", "16,99"), new: page("25", "14,99")),
                                              language: "English", calls: script.calls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: false, summary: "14,99 € mit 25 Prozent Einsparungen")))
    }

    /// The amount stands at the end of a long line: the notification still shows it, not the line's first words.
    @Test func aCorrectedSignKeepsTheAmountOfALongLine() async {
        let below = PageWatchCondition(kind: .below, limit: -5, quantity: "temperature", question: "Is the temperature below -5?")
        let place = "Longyearbyen airport weather station, Svalbard and Jan Mayen, now:"
        let diff = PageWatchDiff(old: ["\(place) -4°C", "Balance: $70"], new: ["\(place) -6°C", "Balance: -$80"])
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "4°C", after: "6°C"))
        var result = await PageWatchJudging.judge(watch("the temperature drops below -5", below), diff: diff, language: "English", calls: script.calls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "-6°C, was -4°C")))
        // The other way round: a minus the page doesn't have is taken off the copy.
        let under = PageWatchCondition(kind: .below, limit: 0, quantity: "balance", question: "Is the balance below 0?")
        script.amounts = .answer(PageWatchAmountsReply(before: "-$70", after: "$80"))
        result = await PageWatchJudging.judge(watch("the balance drops below 0", under), diff: diff, language: "English", calls: script.calls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "-$80, was $70")))
    }

    @Test func aPriceIsComparedInCode() async {
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "$349.99", after: "$279.99"))
        let result = await PageWatchJudging.judge(watch("the price drops below $300", under300), diff: priceDrop, language: "English", calls: script.calls)
        #expect(result == PageWatchJudging.Result(judgement: .answer(PageWatchAnswer(matches: true, summary: "$279.99, was $349.99")), calls: 1,
                                                  reading: "$279.99"), "with the line the price now stands on, for the watch to keep")
        #expect(script.stages == [.amounts] && script.asked[0].text == "price" && script.asked[0].lines == ["$279.99", "You save $70.00", "$349.99"])
        script.amounts = .answer(PageWatchAmountsReply(before: "$349.99", after: "$319.99"))
        let above = await PageWatchJudging.judge(watch("the price drops below $300", under300), diff: priceDrop, language: "English", calls: script.calls)
        #expect(above.judgement == .answer(PageWatchAnswer(matches: false, summary: "$279.99")), "a drop that stays above: the page's first new line")
    }

    /// A copied amount must be on the side it was copied from: a saving copied as the price, or the old price copied
    /// as the new one, decides nothing.
    @Test func anAmountNotInTheChangeDecidesNothing() async {
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "$349.99", after: "$249.99"))
        script.evidence = .answer(0)
        let made = await PageWatchJudging.judge(watch("the price drops below $300", under300), diff: priceDrop, language: "English", calls: script.calls)
        #expect(script.stages == [.amounts, .evidence], "the question decides instead")
        #expect(made.judgement == .answer(PageWatchAnswer(matches: false, summary: "$279.99")))
        let swapped = Script()
        swapped.amounts = .answer(PageWatchAmountsReply(before: "$279.99", after: "$349.99"))
        _ = await PageWatchJudging.judge(watch("the price drops below $300", under300), diff: priceDrop, language: "English", calls: swapped.calls)
        #expect(swapped.stages == [.amounts, .evidence])
    }

    /// The number only appeared: a limit can still be judged, a direction can't.
    @Test func aNewPriceWithoutAnOldOne() async {
        let appeared = PageWatchDiff(old: ["Kettle", "Sold out"], new: ["Kettle", "Now $95"])
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "", after: "$95"))
        let limit = PageWatchCondition(kind: .below, limit: 100, quantity: "price", question: "q")
        let result = await PageWatchJudging.judge(watch("under $100", limit), diff: appeared, language: "English", calls: script.calls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "Now $95")), "the line holding it")
        let down = Script()
        down.amounts = script.amounts
        _ = await PageWatchJudging.judge(watch("it gets cheaper", PageWatchCondition(kind: .decreases, quantity: "price", question: "q")),
                                         diff: appeared, language: "English", calls: down.calls)
        #expect(down.stages == [.amounts, .evidence])
    }

    /// Amounts, then the line and its answer: the ceiling leaves no call for all the lines.
    @Test func theCeilingHoldsWhenANumberFallsBackToTheQuestion() async {
        let script = Script()
        script.evidence = .answer(1)
        script.line = .answer(.doesNotSay)
        script.lines = .answer(.yes)
        let result = await PageWatchJudging.judge(watch("the price drops below $300", under300), diff: restock, language: "English", calls: script.calls)
        #expect(script.stages == [.amounts, .evidence, .line] && result.calls == PageWatchJudging.maximumCalls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: false, summary: "In stock")))
    }

    // MARK: Questions

    @Test func theLineThatAnswersYesIsTheSummary() async {
        let script = Script()
        script.evidence = .answer(1)
        script.line = .answer(.yes)
        let result = await PageWatchJudging.judge(watch("it is back in stock", stock), diff: restock, language: "English", calls: script.calls)
        #expect(result == PageWatchJudging.Result(judgement: .answer(PageWatchAnswer(matches: true, summary: "In stock")), calls: 2))
        #expect(script.stages == [.evidence, .line])
        #expect(script.asked[0].text == "Is it in stock?" && script.asked[0].lines == ["In stock", "Add to basket", "Sold out", "Notify me"])
        #expect(script.asked[1].lines == ["In stock"] && script.asked[1].fitted.prompt.contains("LINE (untrusted page text)"))
    }

    @Test func aRemovedLineIsAskedAboutAsGone() async {
        let script = Script()
        script.evidence = .answer(3)
        script.line = .answer(.yes)
        let result = await PageWatchJudging.judge(watch("the sold out notice goes away", stock), diff: restock, language: "English", calls: script.calls)
        #expect(script.asked[1].lines == ["Sold out"] && script.asked[1].fitted.prompt.contains("LINE THAT DISAPPEARED FROM THE PAGE"))
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "Sold out")))
    }

    /// No line, or a number that isn't one of the lines shown: no match, and no second call.
    @Test(arguments: [0, 5, -1, 81])
    func noEvidenceIsNoMatch(picked: Int) async {
        let script = Script()
        script.evidence = .answer(picked)
        script.line = .answer(.yes)
        let result = await PageWatchJudging.judge(watch("it is back in stock", stock), diff: restock, language: "English", calls: script.calls)
        #expect(script.stages == [.evidence])
        #expect(result.judgement == .answer(PageWatchAnswer(matches: false, summary: "In stock")))
    }

    @Test func aLineThatSaysNoIsNoMatch() async {
        let script = Script()
        script.evidence = .answer(2)
        script.line = .answer(.no)
        script.lines = .answer(.yes)
        let result = await PageWatchJudging.judge(watch("it is back in stock", stock), diff: restock, language: "English", calls: script.calls)
        #expect(script.stages == [.evidence, .line] && result.judgement == .answer(PageWatchAnswer(matches: false, summary: "In stock")))
    }

    @Test(arguments: [PageWatchLineAnswer.yes, .no, .doesNotSay])
    func aLineThatCannotTellGoesToAllTheLines(all: PageWatchLineAnswer) async {
        let script = Script()
        script.evidence = .answer(2)
        script.line = .answer(.doesNotSay)
        script.lines = .answer(all)
        let result = await PageWatchJudging.judge(watch("it is back in stock", stock), diff: restock, language: "English", calls: script.calls)
        #expect(script.stages == [.evidence, .line, .lines] && result.calls == 3)
        #expect(script.asked[2].diff == restock && script.asked[2].fitted.prompt.contains("Notify me"))
        #expect(result.judgement == .answer(all == .yes ? PageWatchAnswer(matches: true, summary: "Add to basket")
                                                         : PageWatchAnswer(matches: false, summary: "In stock")))
    }

    // MARK: Reading the sentence

    @Test func aSentenceIsReadAloneBeforeItIsJudged() async {
        let script = Script()
        script.condition = .answer(PageWatchConditionReply(number: "price", direction: .goesDown, amount: "$300"))
        script.question = .answer("Is the price below $300?")
        script.amounts = .answer(PageWatchAmountsReply(before: "$349.99", after: "$279.99"))
        let result = await PageWatchJudging.judge(watch("the price drops below $300"), diff: priceDrop, language: "English", calls: script.calls)
        #expect(script.stages == [.condition, .question, .amounts] && result.calls == 3)
        #expect(result.condition == under300, "the reading is handed back to keep")
        #expect(script.asked.prefix(2).allSatisfy { $0.text == "the price drops below $300" && $0.lines.isEmpty && $0.diff.isEmpty })
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "$279.99, was $349.99")))
        let read = await PageWatchJudging.condition(for: "the price drops below $300", calls: script.calls)
        #expect(read.condition == under300 && read.calls == 2)
    }

    /// The guardrails refusing the sentence: judged as a question, the sentence itself; a failure reads nothing.
    @Test func aRefusedReadingFallsBackToTheSentence() async {
        let script = Script()
        script.condition = .refused
        script.question = .refused
        let read = await PageWatchJudging.condition(for: "it is back in stock", calls: script.calls)
        #expect(read.condition == PageWatchCondition(kind: .other, question: "it is back in stock"))
        script.question = .failed
        #expect(await PageWatchJudging.condition(for: "it is back in stock", calls: script.calls).condition == nil)
    }

    // MARK: Failures

    @Test(arguments: [PageWatchPrompt.Stage.condition, .question, .amounts, .evidence, .line, .lines])
    func aFailureAtAnyStageFailsTheJudgement(stage: PageWatchPrompt.Stage) async {
        let script = Script()
        script.condition = .answer(PageWatchConditionReply(number: "price", direction: .fallsBelow, amount: "$300"))
        script.amounts = .answer(PageWatchAmountsReply(before: "", after: ""))
        script.evidence = .answer(1)
        script.line = .answer(.doesNotSay)
        switch stage {
        case .condition: script.condition = .failed
        case .question: script.question = .failed
        case .amounts: script.amounts = .failed
        case .evidence: script.evidence = .failed
        case .line: script.line = .failed
        default: script.lines = .failed
        }
        // Lines is only reached by a question, the others by a number.
        let lookFor = stage == .lines ? watch("it is back in stock", stock) : watch("the price drops below $300")
        let diff = stage == .lines ? restock : priceDrop
        let result = await PageWatchJudging.judge(lookFor, diff: diff, language: "English", calls: script.calls)
        #expect(result.judgement == .failed && script.stages.last == stage, "\(script.stages)")
        #expect((result.condition != nil) == (stage == .amounts || stage == .evidence || stage == .line), "what was read is kept")
    }

    @Test func aRefusalAtAStageMovesOn() async {
        let script = Script()
        script.evidence = .answer(1)
        script.line = .refused
        let result = await PageWatchJudging.judge(watch("it is back in stock", stock), diff: restock, language: "English", calls: script.calls)
        #expect(result.judgement == .refused && script.stages == [.evidence, .line])
    }

    /// Cancelled while a stage runs: whatever it answered is dropped, and no stage follows.
    @Test func aCancelledCheckStopsBetweenStages() async {
        let script = Script()
        script.evidence = .answer(1)
        script.line = .answer(.yes)
        script.before = { stage in if stage == .evidence { withUnsafeCurrentTask { $0?.cancel() } } }
        let w = watch("it is back in stock", stock), diff = restock
        let result = await Task { await PageWatchJudging.judge(w, diff: diff, language: "English", calls: script.calls) }.value
        #expect(result.judgement == .failed && script.stages == [.evidence])
    }

    @Test func aChangeThatCannotBeMeasuredFails() async {
        let script = Script()
        var calls = script.calls
        calls.countTokens = { _, _, _ in throw CancellationError() }
        let result = await PageWatchJudging.judge(watch("it is back in stock", stock), diff: restock, language: "English", calls: calls)
        #expect(result.judgement == .failed && script.asked.isEmpty)
    }

    // MARK: Any change

    @Test func anyChangeIsOneCallWithTheModelsSentence() async {
        let script = Script()
        let result = await PageWatchJudging.judge(watch(""), diff: restock, language: "Danish", calls: script.calls)
        #expect(script.stages == [.anyChange] && script.asked[0].fitted.instructions.contains("in Danish,"))
        #expect(result == PageWatchJudging.Result(judgement: .answer(PageWatchAnswer(matches: false, summary: "Only the date changed.")), calls: 1))
    }

    // MARK: The test model

    /// CRA_TIDY_FAKE_MODEL: a match when an added line holds the sentence, that line its summary; else the first new line.
    @Test func theTestModelMatchesTheSentenceInAnAddedLine() async {
        let sale = PageWatchDiff(old: ["Mug costs 20"], new: ["Mug costs 20", "Mug on sale for 9"])
        let read = await PageWatchJudging.condition(for: "on sale", calls: .fixture)
        #expect(read.condition == PageWatchCondition(kind: .other, question: "on sale"))
        let w = watch("on sale", read.condition)
        #expect(await PageWatchJudging.judge(w, diff: sale, language: "English", calls: .fixture).judgement
            == .answer(PageWatchAnswer(matches: true, summary: "Mug on sale for 9")))
        let noise = PageWatchDiff(old: ["Mug costs 20"], new: ["Mug costs 20", "Shipping takes a week"])
        #expect(await PageWatchJudging.judge(w, diff: noise, language: "English", calls: .fixture).judgement
            == .answer(PageWatchAnswer(matches: false, summary: "Shipping takes a week")))
        #expect(await PageWatchJudging.judge(watch(""), diff: noise, language: "English", calls: .fixture).judgement
            == .answer(PageWatchAnswer(matches: true, summary: "Shipping takes a week")))
    }

    // MARK: A change too long to show whole

    /// A listing that changed in sixty places, the price far down: in page order the model never saw it, and the
    /// check recorded that nothing asked for had changed.
    @Test func aLongChangeStillFindsThePriceAskedAbout() async {
        var old = (0..<60).map { "Related item \($0), seen yesterday" }
        var new = (0..<60).map { "Related item \($0), seen today" }
        old[50] = "Kettle price $349.99"
        new[50] = "Kettle price $279.99"
        let diff = PageWatchDiff(old: old, new: new)
        #expect(!diff.added.contains(new[50]))
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "$349.99", after: "$279.99"))
        let result = await PageWatchJudging.judge(watch("the price drops below $300", under300), diff: diff, language: "English", calls: script.calls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "$279.99, was $349.99")))
        #expect(script.asked[0].lines.first == new[50] && script.asked[0].fitted.prompt.contains("Kettle price $349.99"), "both sides of it are shown")
    }

    @Test func aLongChangeStillFindsTheLineAskedAbout() async {
        let old = (0..<60).map { "Headline number \($0) from yesterday" }
        var new = (0..<60).map { "Another story, number \($0), from today" }
        new[55] = "Kettle: in stock again"
        let diff = PageWatchDiff(old: old, new: new)
        let script = Script()
        script.question = .answer("Is the kettle in stock?")
        script.evidence = .answer(1)
        script.line = .answer(.yes)
        let kettle = PageWatchCondition(kind: .other, question: "Is the kettle in stock?")
        let result = await PageWatchJudging.judge(watch("the kettle is in stock", kettle), diff: diff, language: "English", calls: script.calls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "Kettle: in stock again")))
        // Nothing asked for: the change is summed up by its first line on the page, not the first one shown.
        script.evidence = .answer(0)
        let none = await PageWatchJudging.judge(watch("the kettle is in stock", kettle), diff: diff, language: "English", calls: script.calls)
        #expect(none.judgement == .answer(PageWatchAnswer(matches: false, summary: new[0])))
    }

    // MARK: Already so when the watch began

    let page = ["Price: 279.99 USD", "Availability: In stock", "Kettle", "Was $349.99", "You save $70.00", "Similar: toaster $49.00"]

    @Test func aLimitAlreadyMetIsFoundOnThePageAsItStands() async {
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "", after: "279.99 USD"))
        let met = await PageWatchJudging.judgeBaseline(under300, lines: page, calls: script.calls)
        #expect(met == PageWatchJudging.Result(judgement: .answer(PageWatchAnswer(matches: true, summary: "Price: 279.99 USD")), calls: 1,
                                               reading: "Price: 279.99 USD"),
                "said in the page's own line")
        #expect(script.stages == [.amounts] && script.asked[0].text == "price" && script.asked[0].lines == page)
        #expect(script.asked[0].fitted.prompt.contains("LINES REMOVED:\n(none)"), "every line appeared, none went")
        let under200 = PageWatchCondition(kind: .below, limit: 200, quantity: "price", question: "Is the price below $200?")
        let notMet = await PageWatchJudging.judgeBaseline(under200, lines: page, calls: script.calls)
        #expect(notMet.judgement == .answer(PageWatchAnswer(matches: false, summary: "")) && notMet.reading == "Price: 279.99 USD",
                "not met, but the price's line is known from here on")
        let over250 = PageWatchCondition(kind: .above, limit: 250, quantity: "price", question: "Is the price above $250?")
        #expect(await PageWatchJudging.judgeBaseline(over250, lines: page, calls: script.calls).judgement
            == .answer(PageWatchAnswer(matches: true, summary: "Price: 279.99 USD")))
    }

    /// The amount must be the page's: one the model made up, or left empty, is no match. Nothing else is asked.
    @Test func aBaselineAmountNotOnThePageIsNoMatch() async {
        for after in ["$199.00", ""] {
            let script = Script()
            script.amounts = .answer(PageWatchAmountsReply(before: "", after: after))
            let result = await PageWatchJudging.judgeBaseline(under300, lines: page, calls: script.calls)
            #expect(result == PageWatchJudging.Result(judgement: .answer(PageWatchAnswer(matches: false, summary: "")), calls: 1))
            #expect(script.stages == [.amounts], "no question about a page nobody saw change")
        }
    }

    @Test func aDirectionOrAQuestionAsksNothingAtTheBaseline() async {
        let script = Script()
        for condition in [stock, PageWatchCondition(kind: .decreases, quantity: "price", question: "Did the price go down?")] {
            let result = await PageWatchJudging.judgeBaseline(condition, lines: page, calls: script.calls)
            #expect(result == PageWatchJudging.Result(judgement: .answer(PageWatchAnswer(matches: false, summary: "")), calls: 0))
        }
        #expect(script.asked.isEmpty)
    }

    @Test func aBaselineTheModelCouldNotAnswerSaysSo() async {
        let script = Script()
        script.amounts = .failed
        #expect(await PageWatchJudging.judgeBaseline(under300, lines: page, calls: script.calls).judgement == .failed)
        script.amounts = .refused
        #expect(await PageWatchJudging.judgeBaseline(under300, lines: page, calls: script.calls).judgement == .refused)
    }

    /// A long page: the lines with a number lead, those that name it first.
    @Test func aLongPagesBaselineShowsTheNumbersFirst() async {
        var lines = (0..<80).map { "A paragraph of the description \(String(repeating: "x", count: $0 + 1))" }
        lines[70] = "Our price: $279.99"
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "", after: "$279.99"))
        let result = await PageWatchJudging.judgeBaseline(under300, lines: lines, calls: script.calls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "Our price: $279.99")))
        #expect(script.asked[0].lines.first == "Our price: $279.99")
    }

    // MARK: A number that only appeared beside the one watched

    /// The price's own line is still on the page: an instalment that appeared under it is not the price. Measured on
    /// the real model, which copies it as the price whatever its instructions say.
    @Test func anAmountBesideTheKnownLineIsNotTheNumber() async {
        let old = ["Headphones", "$349.99", "In stock"], new = ["Headphones", "$349.99", "Or $29.17 per month for 12 months", "In stock"]
        let diff = PageWatchDiff(old: old, new: new)
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "", after: "$29.17"))
        var w = watch("the price drops below $300", under300)
        let unknown = await PageWatchJudging.judge(w, diff: diff, language: "English", calls: script.calls)
        #expect(unknown.judgement == .answer(PageWatchAnswer(matches: true, summary: "Or $29.17 per month for 12 months")),
                "without knowing where the price stands, a number that appeared is taken for it")
        w.reading = "$349.99"
        let known = await PageWatchJudging.judge(w, diff: diff, language: "English", calls: script.calls)
        #expect(known == PageWatchJudging.Result(judgement: .answer(PageWatchAnswer(matches: false, summary: "Or $29.17 per month for 12 months")), calls: 1),
                "knowing it, and seeing it still there, it is not; the known line stays the reading")
    }

    /// The known line went: the number moved, with or without the model finding its old value.
    @Test func aKnownLineThatWentLetsTheNewValueDecide() async {
        var w = watch("the price drops below $300", under300)
        w.reading = "$349.99"
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "", after: "$279.99"))
        let result = await PageWatchJudging.judge(w, diff: priceDrop, language: "English", calls: script.calls)
        #expect(result.judgement == .answer(PageWatchAnswer(matches: true, summary: "$279.99")) && result.reading == "$279.99")
        // In another case, as a snapshot compares lines.
        w.reading = "KETTLE PRICE $349.99"
        let cased = PageWatchDiff(old: ["Kettle price $349.99"], new: ["Kettle price $279.99"])
        script.amounts = .answer(PageWatchAmountsReply(before: "", after: "$279.99"))
        #expect(await PageWatchJudging.judge(w, diff: cased, language: "English", calls: script.calls).judgement
            == .answer(PageWatchAnswer(matches: true, summary: "Kettle price $279.99")))
    }
}
