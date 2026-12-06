import AppKit

extension FolderIconPick {
    /// The emblem on the folder's front: Arc's glyph, or the SF Symbol drawn into the same 16 pt square as a template,
    /// so the front panel scales and tints both alike, or an emoji in its own colors. nil for a symbol this Mac can't
    /// draw (picked on a newer macOS and synced here): the folder then shows none.
    @MainActor var image: NSImage? {
        switch self {
        case .arc(let symbol): return symbol.image
        case .system(let name): return Self.systemImage(name)
        case .emoji(let emoji): return Self.emojiImage(emoji)
        }
    }

    /// The name the grid's cell gives as its help and to VoiceOver.
    var title: String {
        switch self {
        case .arc(let symbol): return symbol.title
        case .system(let name): return name
        case .emoji(let emoji): return emoji
        }
    }

    /// An emoji keeps its own colors; a glyph or a symbol takes the folder's tint.
    var coloring: FolderEmblem.Coloring {
        if case .emoji = self { return .original }
        return .template
    }

    /// Drawn once per symbol: FolderEmblem compares images by identity, and a new one would redraw the row.
    @MainActor private static var systemImages: [String: NSImage] = [:]

    @MainActor private static func systemImage(_ name: String) -> NSImage? {
        if let image = systemImages[name] { return image }
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [.black]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config),
              symbol.size.width > 0, symbol.size.height > 0 else { return nil }
        // Arc's glyphs fill about 14 of their 16 pt; a symbol fits the same box, wide ones by their width.
        let box: CGFloat = 14
        let scale = min(box / symbol.size.width, box / symbol.size.height)
        let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            symbol.draw(in: NSRect(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2,
                                   width: size.width, height: size.height))
            return true
        }
        image.isTemplate = true
        systemImages[name] = image
        return image
    }

    @MainActor private static var emojiImages: [String: NSImage] = [:]

    /// Drawn large, as a tab's emoji icon is (FaviconCache.importCustomIcon), so the 16 pt glyph shows it sharp at 2x.
    @MainActor private static func emojiImage(_ emoji: String) -> NSImage {
        if let image = emojiImages[emoji] { return image }
        let text = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: 52)])
        let image = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { rect in
            let size = text.size()
            text.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2))
            return true
        }
        emojiImages[emoji] = image
        return image
    }
}
