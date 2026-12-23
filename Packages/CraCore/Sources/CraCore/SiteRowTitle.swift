import CoreGraphics
import Foundation

/// A boost's name in the Site Control Center (GitHub #1815): it has the whole row, and with the pointer on the row it gives
/// up the end for the chevron, its "…" sliding in as the chevron fades in. Measured on giladgd's recording of Arc
/// (Dec 2026, 1x) from the letters Arc cut two names at. Cra kept the chevron's room free all the time.
public struct SiteRowTitle: Equatable, Sendable {
    public static let restWidth: CGFloat = 176
    public static let hoverWidth: CGFloat = 147
    /// The letters come back once the "…" is out of their way.
    public static let lettersFade = 0.05

    /// As much of the name as fits.
    public struct Cut: Equatable, Sendable {
        public let text: String
        public let isCut: Bool
        public var shown: String { isCut ? text + "…" : text }
    }

    public let rest: Cut
    public let hovered: Cut
    /// Whether the "…" slides from one to the other. Not when nothing changes, and not in a name read from the right,
    /// whose "…" is at its other end.
    public let slides: Bool

    /// `width` measures a string in the row's font.
    public init(_ name: String, width: (String) -> CGFloat) {
        rest = Self.cut(name, to: Self.restWidth, width: width)
        hovered = Self.cut(name, to: Self.hoverWidth, width: width)
        slides = rest != hovered && !Self.readsFromTheRight(name)
    }

    private static func cut(_ name: String, to limit: CGFloat, width: (String) -> CGFloat) -> Cut {
        if width(name) <= limit { return Cut(text: name, isCut: false) }
        var low = 0, high = name.count
        while low < high {
            let middle = (low + high + 1) / 2
            if width(name.prefix(middle) + "…") <= limit { low = middle } else { high = middle - 1 }
        }
        return Cut(text: String(name.prefix(low)), isCut: true)
    }

    private static func readsFromTheRight(_ name: String) -> Bool {
        name.unicodeScalars.contains { (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value) }
    }
}
