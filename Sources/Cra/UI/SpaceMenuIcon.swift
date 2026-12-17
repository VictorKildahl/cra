import AppKit

/// Renders a Space's chosen picture, symbol or emoji beside its name in Space pickers.
@MainActor
enum SpaceMenuIcon {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(for space: Space, size: CGFloat = 13) -> NSImage? {
        if let data = space.iconImage, !data.isEmpty {
            return SpaceIconImage.image(data, points: ceil(size * 16 / 13), template: space.tintsIconImage)
        }
        return image(emoji: space.emoji, symbol: space.symbol, size: size)
    }

    /// An emoji drawn in a 16 pt square, or a template SF Symbol (tinted by its view); nil for neither.
    /// A split's icon (#600) uses it too, `size` being the emoji's point size.
    static func image(emoji: String, symbol: String?, size: CGFloat = 13) -> NSImage? {
        if let symbol, !symbol.isEmpty {
            let key = "symbol:\(symbol)@\(size)" as NSString
            if let hit = cache.object(forKey: key) { return hit }
            guard let image = SidebarSymbols.spaceImage(symbol, size: size) else { return nil }
            image.isTemplate = true
            cache.setObject(image, forKey: key)
            return image
        }
        guard !emoji.isEmpty else { return nil }
        let key = "emoji:\(emoji)@\(size)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let text = NSAttributedString(string: emoji, attributes: [.font: NSFont.systemFont(ofSize: size)])
        let side = ceil(size * 16 / 13)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let s = text.size()
            text.draw(at: NSPoint(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2))
            return true
        }
        cache.setObject(image, forKey: key)
        return image
    }
}
