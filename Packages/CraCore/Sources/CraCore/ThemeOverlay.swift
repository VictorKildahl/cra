import Foundation

/// The grain's texture (Arc: the theme's `modifiers.overlay`, beside `noiseFactor`). Arc's dial has grain, sand and denim,
/// a click on its centre going from one to the next; its files also know tweed (GitHub #1293).
public enum ThemeOverlay: String, Codable, Sendable, CaseIterable {
    /// A fine, dark grain: Arc's first, and every theme's before #1293.
    case grain
    /// Coarser and lighter.
    case sand
    /// A diagonal twill weave.
    case denim
    /// Soft blotches, in Arc's files but not on its dial.
    case tweed

    /// What the dial's centre offers, in its order.
    public static let dial: [ThemeOverlay] = [.grain, .sand, .denim]

    /// The one a click on the dial's centre goes to.
    public var next: ThemeOverlay {
        guard let i = Self.dial.firstIndex(of: self) else { return .grain }
        return Self.dial[(i + 1) % Self.dial.count]
    }
}

extension ThemeOverlay {
    /// Whether a grain layer at `opacity` (noise × the texture's strength) changes a pixel: under one 8-bit
    /// step it doesn't, and a window-sized blend layer still costs WindowServer a pass every frame (#1068).
    public static func isVisible(opacity: Double) -> Bool { opacity >= 1.0 / 255 }
}
