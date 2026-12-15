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
        // A symbol's image size includes its padding, so it fits and centres by what it draws: about 15 of the 16 pt,
        // as Arc's glyphs measure 14–15.5 (Replace Folder) and 8.5–9.5 (Inside). The glyph view fits this square to
        // the folder's front or to the whole 16 pt.
        let ink = inkBounds(of: symbol)
        let bounds = ink ?? CGRect(origin: .zero, size: symbol.size)
        let side = FolderGlyphView.side
        let box = ink == nil ? 14 : side - 1
        let scale = box / max(bounds.width, bounds.height)
        let size = NSSize(width: symbol.size.width * scale, height: symbol.size.height * scale)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            symbol.draw(in: NSRect(x: rect.midX - bounds.midX * scale, y: rect.midY - bounds.midY * scale,
                                   width: size.width, height: size.height))
            return true
        }
        image.isTemplate = true
        systemImages[name] = image
        return image
    }

    /// Measure once at a fixed scale so the fitted size is independent of the screen.
    @MainActor private static func inkBounds(of symbol: NSImage) -> CGRect? {
        let scale: CGFloat = 4
        let width = Int(ceil(symbol.size.width * scale)), height = Int(ceil(symbol.size.height * scale))
        let rgba = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: rgba),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        symbol.draw(in: CGRect(origin: .zero, size: symbol.size))
        NSGraphicsContext.restoreGraphicsState()

        var minX = width, minY = height, maxX = -1, maxY = -1
        let stride = context.bytesPerRow
        for y in 0..<height {
            let row = pixels + y * stride
            for x in 0..<width where row[x * 4 + 3] != 0 {
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX else { return nil }
        // Bitmap rows start at the top, while AppKit draws the image from the bottom.
        return CGRect(x: CGFloat(minX) / scale, y: CGFloat(height - 1 - maxY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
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
