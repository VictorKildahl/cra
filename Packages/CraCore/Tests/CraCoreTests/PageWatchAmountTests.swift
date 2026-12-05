import CraCore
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
}
