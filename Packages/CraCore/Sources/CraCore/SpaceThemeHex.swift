import Foundation

/// The theme editor's hex field (#1454, Discussion #1308, asked on Discord; not in Arc, whose pad and swatches are the
/// only way to a colour): the pad's first colour as a hex code, and a code typed there as the space's colour, exactly.
/// The pad keeps its colours as sRGB hex (SpaceColorWheel), so a typed code is saved as it was typed.
public enum SpaceThemeHex {
    /// What the field shows: the pad's first colour, "" on the empty pad (Arc's colourless theme).
    public static func shown(_ key: [String]) -> String { key.first?.uppercased() ?? "" }

    /// The colours `text` names: one to three codes, `#` optional, three or six digits, apart by spaces or commas.
    /// nil when there is none, more than three, or anything that isn't a code.
    public static func parse(_ text: String) -> [String]? {
        let parts = text.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
        guard (1...3).contains(parts.count) else { return nil }
        var colours: [String] = []
        for part in parts {
            var digits = Substring(part)
            if digits.hasPrefix("#") { digits = digits.dropFirst() }
            guard [3, 6].contains(digits.count), digits.allSatisfy(\.isHexDigit) else { return nil }
            let six = digits.count == 3 ? digits.map { "\($0)\($0)" }.joined() : String(digits)
            colours.append("#" + six.uppercased())
        }
        return colours
    }

    /// The pad's colours after `text` is entered, nil when it names no colour (the field then shows the pad's again).
    /// One code is the first colour exactly; the second and third go where the pad's wheel puts them from it, as a drag
    /// of the first knob to it would leave them. Two or three codes are the colours exactly, which the pad shows
    /// where their hues put them. The code the field already shows changes nothing, so a companion an Arc import left
    /// off the wheel stays.
    public static func entered(_ text: String, key: [String], wheel: SpaceColorWheel.Wheel) -> [String]? {
        guard let colours = parse(text) else { return nil }
        if colours.count > 1 { return colours }
        let first = colours[0]
        if first == key.first?.uppercased() { return key }
        guard key.count > 1 else { return [first] }
        let p = SpaceColorWheel.padHSB(first)
        let companions = SpaceColorWheel.set(hue: p.hue, saturation: p.saturation, brightness: p.brightness, count: key.count, wheel: wheel)
        return [first] + companions.dropFirst()
    }
}
