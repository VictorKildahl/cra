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

    @Test func aPriceIsComparedInCode() async {
        let script = Script()
        script.amounts = .answer(PageWatchAmountsReply(before: "$349.99", after: "$279.99"))
        let result = await PageWatchJudging.judge(watch("the price drops below $300", under300), diff: priceDrop, language: "English", calls: script.calls)
        #expect(result == PageWatchJudging.Result(judgement: .answer(PageWatchAnswer(matches: true, summary: "$279.99, was $349.99")), calls: 1))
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
}
