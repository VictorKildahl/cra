import Foundation

/// A piece of Cra's own text in English, as written at the call site, ready to be looked up (Discussion #240).
///
/// The English text is the key: `L10n.tr("Switch to \(space.title)")` looks up `"Switch to %@"` and puts the
/// space's title where the translation has its `%@`. Every interpolation becomes `%@`, whatever its type, and a
/// literal `%` becomes `%%`, so `scripts/l10n.py` reads the same key off the source as this builds at run time.
public struct L10nString: ExpressibleByStringInterpolation, Sendable, Equatable {
    /// The key: the English text with `%@` for each interpolation and `%%` for a literal `%`.
    public let key: String
    /// The interpolated values as text, in the order they appear in the English.
    public let args: [String]

    public init(key: String, args: [String] = []) {
        self.key = key
        self.args = args
    }

    public init(stringLiteral value: String) {
        key = L10nString.escape(value)
        args = []
    }

    public init(stringInterpolation: StringInterpolation) {
        key = stringInterpolation.key
        args = stringInterpolation.args
    }

    /// The English text itself: the key with its placeholders filled in.
    public var english: String { L10nFormat.fill(key, args) ?? key }

    /// `%` doubled, the way a key spells a literal percent sign.
    public static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "%", with: "%%")
    }

    public struct StringInterpolation: StringInterpolationProtocol, Sendable {
        var key = ""
        var args: [String] = []

        public init(literalCapacity: Int, interpolationCount: Int) {
            key.reserveCapacity(literalCapacity + interpolationCount * 2)
        }

        public mutating func appendLiteral(_ literal: String) {
            key += L10nString.escape(literal)
        }

        public mutating func appendInterpolation(_ value: String) {
            key += "%@"
            args.append(value)
        }

        public mutating func appendInterpolation(_ value: Substring) {
            appendInterpolation(String(value))
        }

        /// Numbers and other values that have a text of their own. A SwiftUI `Text` or `Image` has none and doesn't
        /// compile here: described, it reads as its own debug dump. `L10nSlots` puts one in a sentence.
        public mutating func appendInterpolation<T: CustomStringConvertible>(_ value: T) {
            appendInterpolation(String(describing: value))
        }
    }
}
