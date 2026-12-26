import Foundation

/// The numbers Notify Me compares in code: a price, a count, a percentage, a temperature as a page or a person writes
/// it ("$1,299.00", "1.299,00 €", "£45", "45 EUR", "99.97 %", "-5 °C"). The on-device model compares amounts badly (asked for a price below
/// $300 it notified at $319.99, asked for a drop it notified at a rise), but copies them well, so it only copies the
/// amount and this decides what it is worth.
///
/// Thousands and decimal separators are told apart by their shape, not by a locale: a page in German can be watched
/// from a Mac set to English. With both kinds the last one is the decimal mark. A lone comma or dot followed by
/// exactly three digits groups thousands ("1,299", "1.299 €") unless the number starts with a lone zero ("0.299") or
/// is already grouped by spaces ("1 299,000"). A number whose groups fit neither reading ("15.2.0", a version) is not
/// an amount.
public enum PageWatchAmount {
    /// The first amount in `text`, if any.
    public static func value(_ text: String) -> Double? {
        numbers(in: text).first
    }

    /// `text`'s first amount, when one of `lines` has the same amount: what the model copied is checked against the
    /// page, so a number it made up counts as not found. The value and that line.
    public static func found(_ text: String, in lines: [String]) -> (value: Double, line: String)? {
        guard let wanted = numbers(in: text).first else { return nil }
        // By value, so "1,299" copied from "1,299.00" is found.
        for line in lines where numbers(in: line).contains(wanted) {
            return (wanted, line)
        }
        // The model sometimes copies "-6" as "6" (or the other way round): the page's own sign stands.
        for line in lines {
            if let signed = numbers(in: line).first(where: { abs($0) == abs(wanted) }) { return (signed, line) }
        }
        return nil
    }

    static let groupSeparators: Set<Character> = [" ", "'", "’", "\u{00A0}", "\u{202F}"]
    static let whitespaceSeparators: Set<Character> = [" ", "\u{00A0}", "\u{202F}"]

    /// Every number in `text` that reads as an amount, in order.
    static func numbers(in text: String) -> [Double] {
        let chars = Array(text)
        var result: [Double] = []
        var i = 0
        while i < chars.count {
            guard chars[i].isASCII, chars[i].isNumber, i == 0 || !(chars[i - 1].isASCII && chars[i - 1].isNumber) else {
                i += 1
                continue
            }
            // Don't merge across whitespace after hyphen-joined digits ("2026-09-26 149.99").
            let hyphenJoined = i >= 2 && minusSigns.contains(chars[i - 1]) && chars[i - 2].isNumber
            var end = i, groupLen = 0, spaceSep: Character? = nil, hasMark = false, lastSpace: Int? = nil
            // Digits, and a separator only where a digit follows it: "1,299.00" is one number, "$5, then" is 5.
            while end < chars.count {
                let c = chars[end]
                if c.isASCII, c.isNumber {
                    groupLen += 1
                    end += 1
                } else if c == "," || c == "." || groupSeparators.contains(c), end + 1 < chars.count,
                          chars[end + 1].isASCII, chars[end + 1].isNumber {
                    if whitespaceSeparators.contains(c) {
                        var next = end + 1
                        while next < chars.count, chars[next].isASCII, chars[next].isNumber { next += 1 }
                        guard !hyphenJoined, !hasMark, next - end - 1 == 3,
                              spaceSep == nil ? (1...3).contains(groupLen) : (spaceSep == c && groupLen == 3) else {
                            break
                        }
                        spaceSep = c
                        lastSpace = end
                    } else {
                        hasMark = true
                    }
                    groupLen = 0
                    end += 1
                } else {
                    break
                }
            }
            let match = read(String(chars[i..<end])).map { ($0, end) }
                ?? lastSpace.flatMap { cut in read(String(chars[i..<cut])).map { ($0, cut) } }
            if let (value, next) = match {
                result.append(isNegative(chars, before: i) ? -value : value)
                i = next
            } else {
                i = end
            }
        }
        return result
    }

    static let minusSigns: Set<Character> = ["-", "\u{2212}"]
    static let currencySigns: Set<Character> = ["$", "€", "£", "¥"]

    /// Whether the number starting at `start` has a minus sign: right before it, or before its currency sign
    /// ("-$70"), and not after a letter or a digit, where a hyphen joins a name, a range or a date ("WH-1000XM5",
    /// "3-5", "2026-12-05"). A sum's minus stands apart from its number ("10 - 4").
    static func isNegative(_ chars: [Character], before start: Int) -> Bool {
        var i = start - 1
        if i >= 0, currencySigns.contains(chars[i]) { i -= 1 }
        guard i >= 0, minusSigns.contains(chars[i]) else { return false }
        return i == 0 || !(chars[i - 1].isLetter || chars[i - 1].isNumber)
    }

    /// The value of digits with separators, or nil when they don't read as one number.
    static func read(_ written: String) -> Double? {
        var groups: [String] = [""]
        var separators: [Character] = []
        for c in written {
            if c.isNumber {
                groups[groups.count - 1].append(c)
            } else {
                separators.append(c)
                groups.append("")
            }
        }
        guard !separators.isEmpty else { return Double(written) }
        let marks = separators.filter { $0 == "," || $0 == "." }
        var decimal: Character?
        if let last = marks.last {
            let both = Set(marks).count == 2
            let lastIsOnlyMark = marks.filter { $0 == last }.count == 1
            let lastGroup = groups[groups.count - 1]
            if both {
                // "1.299,00" and "1,299.00": the last kind is the decimal mark, and it comes once, at the end.
                guard separators.last == last, lastIsOnlyMark else { return nil }
                decimal = last
            } else if lastIsOnlyMark, separators.last == last,
                      lastGroup.count != 3 || groups[0] == "0" || separators.count > 1 && groupSeparators.contains(separators[0]) {
                // One mark: "9,99", "0.299", "1 299,00". Followed by three digits and nothing else ("1,299") it groups.
                decimal = last
            }
        }
        // Every separator but the decimal mark groups thousands: the first group has one to three digits, the others
        // three, and they are all the same character.
        let grouping = decimal == nil ? separators : Array(separators.dropLast())
        let whole = decimal == nil ? groups : Array(groups.dropLast())
        if !grouping.isEmpty {
            guard Set(grouping).count == 1, (1...3).contains(whole[0].count), whole.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        let number = whole.joined() + (decimal == nil ? "" : "." + groups[groups.count - 1])
        return Double(number)
    }
}
