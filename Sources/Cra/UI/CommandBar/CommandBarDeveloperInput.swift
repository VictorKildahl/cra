import AppKit

/// Where the developer bar draws its glyph and address, so the panel Arc's ⌘L opens over the bar types in the same
/// place, glyph and font (#663 follow-up). Points from the panel's left edge. Also the toolbar's, with "Show suggestions
/// under the toolbar’s address" on (ToolbarAddressPanel).
struct CommandBarDeveloperInput {
    var glyphCenterX: CGFloat
    var textX: CGFloat
    var glyph: NSImage?
    var glyphTint: NSColor?
    /// The card's corner radius: the panel's top corners are the card's.
    var topRadius: CGFloat
    /// The bar's height, the panel's field row: the developer bar's 40 pt, the toolbar's 32.
    var inputHeight: CGFloat = CGFloat(DeveloperBarPanel.inputHeight)
    /// The bar's address font: the developer bar's monospaced 12 pt, the toolbar's 13 pt.
    var font: NSFont = .monospacedSystemFont(ofSize: 12, weight: .regular)
}
