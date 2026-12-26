@testable import CraCore
import Foundation
import Testing

/// The amounts Notify Me compares in code, as pages and people write them.
struct PageWatchAmountTests {
    @Test(arguments: [
        ("$279.99", 279.99), ("$1,299.00", 1299), ("1.299,00 €", 1299), ("1 299,00 €", 1299), ("1'299.50 CHF", 1299.5),
        ("£45", 45), ("45 EUR", 45), ("139,99 €", 139.99), ("Statt 179,99 € - Sie sparen 22 %", 179.99), ("2,450 €", 2450),
        ("12,408 ratings", 12408), ("1,299", 1299), ("1.299 €", 1299), ("0.299 kWh", 0.299), ("99.97 % uptime", 99.97),
        ("150 Euro", 150), ("Only 3 left", 3), ("¥12,000", 12000), ("1,234,567.89", 1_234_567.89), ("$5, then more", 5),
        ("Price: $95.", 95), ("€509.99", 509.99), ("4.7 out of 5", 4.7),
    ])
    func anAmountIsReadAsWritten(text: String, value: Double) {
        #expect(PageWatchAmount.value(text) == value)
    }

    /// Groups that fit neither reading are not an amount: a version, a date with dots, mixed separators.
    @Test(arguments: ["15.2.0", "1,29,000", "1.299.5,0.0", "Sold out", "", "1,2,3"])
    func whatIsNotAnAmountIsNil(text: String) {
        #expect(PageWatchAmount.value(text) == nil)
    }

    @Test func versionsAreSkippedForTheNextAmount() {
        #expect(PageWatchAmount.value("Release 15.2.0 costs $9") == 9)
    }

    /// What the model copied must be on the page: the value and the line it is in.
    @Test func aCopiedAmountIsFoundInTheLines() {
        let lines = ["De'Longhi Dedica", "139,99 €", "Statt 179,99 € - Sie sparen 22 %"]
        #expect(PageWatchAmount.found("139,99 €", in: lines)?.value == 139.99)
        #expect(PageWatchAmount.found("139,99 €", in: lines)?.line == "139,99 €")
        #expect(PageWatchAmount.found("179,99", in: lines)?.line == "Statt 179,99 € - Sie sparen 22 %", "the first line holding it")
        #expect(PageWatchAmount.found("$1,299", in: ["Now $1,299.00"])?.value == 1299, "by value, not by how it was copied")
        #expect(PageWatchAmount.found("$129.99", in: lines) == nil, "a number the page doesn't have")
        #expect(PageWatchAmount.found("", in: lines) == nil && PageWatchAmount.found("none", in: lines) == nil)
        #expect(PageWatchAmount.found("$95", in: []) == nil)
    }

    // MARK: Below zero

    /// A temperature, a balance: the minus sign right before the number (or its currency sign) is part of it.
    @Test(arguments: [
        ("-5 °C", -5.0), ("Now: -6.5°C", -6.5), ("\u{2212}4 °C", -4), ("below -5", -5), ("-$70.00", -70), ("(-3)", -3),
        ("Balance: -1.299,00 €", -1299), ("low of -12", -12),
    ])
    func aMinusSignBelongsToItsNumber(text: String, value: Double) {
        #expect(PageWatchAmount.value(text) == value)
    }

    /// A hyphen inside a name, a range, a date or a sum is no sign.
    @Test(arguments: [
        ("Sony WH-1000XM5", 1000.0), ("Dec 3-5", 3), ("ISO-8601", 8601), ("10 - 4", 10), ("Kettle - $95", 95),
        ("2026-12-05", 2026), ("Statt 179,99 € - Sie sparen 22 %", 179.99), ("call 555-1234", 555),
    ])
    func aHyphenIsNotAMinusSign(text: String, value: Double) {
        #expect(PageWatchAmount.value(text) == value)
    }

    /// The model sometimes copies a number without its sign: the page's own value stands.
    @Test func aCopiedAmountKeepsThePagesSign() {
        #expect(PageWatchAmount.found("-6°C", in: ["Now: -6°C"])?.value == -6)
        #expect(PageWatchAmount.found("6", in: ["Now: -6°C"])?.value == -6, "copied without the sign")
        #expect(PageWatchAmount.found("-6", in: ["High 6, low -6"])?.value == -6)
        #expect(PageWatchAmount.found("6", in: ["High 6, low -6"])?.value == 6, "the same value first")
        #expect(PageWatchAmount.found("7", in: ["Now: -6°C"]) == nil)
    }

    // MARK: Numbers separated by spaces

    @Test(arguments: [
        ("Qty 2 19.99 EUR", [2.0, 19.99]),
        ("Save 20 49.99", [20.0, 49.99]),
        ("2026 19.99", [2026.0, 19.99]),
        ("Release 15.2.0 49.99", [49.99]),
        ("Release 15.2.0 1 299.00", [1299.0]),
        ("2026-09-26 149.99", [2026.0, 9.0, 26.0, 149.99]),
        ("2026-09-26\u{00A0}149.99", [2026.0, 9.0, 26.0, 149.99]),
        ("2026-09-26\u{202F}149.99", [2026.0, 9.0, 26.0, 149.99]),
        ("2026\u{2212}09\u{2212}26 149.99", [2026.0, 9.0, 26.0, 149.99]),
        ("2026-09-26 1 299.00", [2026.0, 9.0, 26.0, 1299.0]),
        ("1 299 49.99", [1299.0, 49.99]),
        ("Qty 2 1 299.00", [2.0, 1299.0]),
        ("Qty 1 299,000.00", [1.0, 299000.0]),
        ("1 299.00.00", [1.0]),
        ("1,29,000 49.99", [49.99]),
        ("1 299 1 499.00", [1299.0, 1499.0]),
        ("Balance: -1 299,00 €", [-1299.0]),
        ("-1\u{00A0}299,00 €", [-1299.0]),
        ("-1 299 49.99", [-1299.0, 49.99]),
        ("1\u{00A0}299\u{202F}49.99", [1299.0, 49.99]),
        ("1'299 49.99", [1299.0, 49.99]),
    ])
    func spaceSeparatedNumbersAreNotDroppedOrMerged(text: String, expected: [Double]) {
        #expect(PageWatchAmount.numbers(in: text) == expected)
        #expect(PageWatchAmount.value(text) == expected.first)
    }

    @Test func spaceSeparatedPricesAreFoundInLine() {
        #expect(PageWatchAmount.found("19.99", in: ["Qty 2 19.99 EUR"])?.value == 19.99)
        #expect(PageWatchAmount.found("49.99", in: ["Save 20 49.99"])?.value == 49.99)
        #expect(PageWatchAmount.found("19.99", in: ["2026 19.99"])?.value == 19.99)
        #expect(PageWatchAmount.found("49.99", in: ["Release 15.2.0 49.99"])?.value == 49.99)
        #expect(PageWatchAmount.found("1 299.00", in: ["Release 15.2.0 1 299.00"])?.value == 1299)
        #expect(PageWatchAmount.found("149.99", in: ["2026-09-26 149.99"])?.value == 149.99)
        #expect(PageWatchAmount.found("26149.99", in: ["2026-09-26 149.99"]) == nil)
        #expect(PageWatchAmount.found("149.99", in: ["2026-09-26\u{00A0}149.99"])?.value == 149.99)
        #expect(PageWatchAmount.found("26149.99", in: ["2026-09-26\u{00A0}149.99"]) == nil)
        #expect(PageWatchAmount.found("149.99", in: ["2026-09-26\u{202F}149.99"])?.value == 149.99)
        #expect(PageWatchAmount.found("1\u{00A0}299,00 €", in: ["-1\u{00A0}299,00 €"])?.value == -1299)
        #expect(PageWatchAmount.found("1 299.00", in: ["2026-09-26 1 299.00"])?.value == 1299)
        #expect(PageWatchAmount.found("49.99", in: ["1,29,000 49.99"])?.value == 49.99)
        #expect(PageWatchAmount.found("1 299,00 €", in: ["Balance: -1 299,00 €"])?.value == -1299)
    }

    @Test(arguments: [
        ("1 299,00 €", 1299.0),
        ("1 299.00", 1299.0),
        ("1 299", 1299.0),
        ("1\u{00A0}299,00 €", 1299.0),
        ("1\u{202F}299.00", 1299.0),
        ("1'299.50 CHF", 1299.5),
    ])
    func validThousandsGroupingStillReadsAsOneNumber(text: String, value: Double) {
        #expect(PageWatchAmount.numbers(in: text) == [value])
        #expect(PageWatchAmount.value(text) == value)
    }

    @Test(arguments: ["15.2.0", "1,29,000", "1.299.5,0.0", "1,2,3", "1'29'000"])
    func nonWhitespaceSeparatorsNeverBacktrack(text: String) {
        #expect(PageWatchAmount.numbers(in: text).isEmpty)
        #expect(PageWatchAmount.value(text) == nil)
    }

    @Test func longSpaceSeparatedDigitRunsStayLinear() {
        let ones = Array(repeating: "1", count: 1000).joined(separator: " ")
        #expect(PageWatchAmount.numbers(in: ones) == Array(repeating: 1.0, count: 1000))

        let withVersion = (["0"] + Array(repeating: "1", count: 999) + ["15.2.0"]).joined(separator: " ")
        #expect(PageWatchAmount.numbers(in: withVersion) == [0.0] + Array(repeating: 1.0, count: 999))

        let counting = (1...99).map(String.init).joined(separator: " ")
        #expect(PageWatchAmount.numbers(in: counting) == (1...99).map(Double.init))
    }
}
