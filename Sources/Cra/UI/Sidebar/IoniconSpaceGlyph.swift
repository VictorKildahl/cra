import AppKit
import CoreText
import SwiftUI

/// Arc's space icons with no SF Symbol (planet, pizza, skull, shapes), drawn from the Ionicons font Arc draws them from (#944).
/// A space stores the SF Symbol stand-in (ArcSpaceIcon.ioniconStandIns), which older Cra and the iPhone show.
enum IoniconSpaceGlyph {
    private static let characters = ["planet": "\u{f472}", "pizza": "\u{f46f}", "skull": "\u{f52c}",
                                     "shapes": "\u{f517}"]
    /// Drawn and read on the main thread, as every space icon is.
    nonisolated(unsafe) private static var cache: [String: NSImage] = [:]
    nonisolated(unsafe) private static let cgFont: CGFont? = {
        guard let url = Bundle.main.url(forResource: "Ionicons", withExtension: "ttf", subdirectory: "fonts"),
              let provider = CGDataProvider(url: url as CFURL) else { return nil }
        return CGFont(provider)
    }()

    /// Arc's glyph for a stored space symbol as a template image the height an SF Symbol of `pointSize` takes; nil
    /// when the symbol is a real SF Symbol.
    static func image(forSymbol name: String, pointSize: CGFloat) -> NSImage? {
        guard let arc = ArcSpaceIcon.ionicon(forSymbol: name), let character = characters[arc], let cgFont else { return nil }
        let key = "\(arc)@\(pointSize)"
        if let hit = cache[key] { return hit }
        // Ionicons fill their em square; an SF Symbol at `pointSize` is about 1.2 times as tall.
        let side = ceil(pointSize * 1.2)
        let font = CTFontCreateWithGraphicsFont(cgFont, side, nil, nil) as NSFont
        let text = NSAttributedString(string: character, attributes: [.font: font, .foregroundColor: NSColor.black])
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            let size = text.size()
            text.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = arc
        cache[key] = image
        return image
    }
}

/// A space's Icon-tab glyph in SwiftUI: Arc's Ionicons one where it has no SF Symbol, else the SF Symbol (#944).
struct SpaceSymbolImage: View {
    let name: String
    let size: CGFloat
    var weight: Font.Weight = .regular

    var body: some View {
        if let image = IoniconSpaceGlyph.image(forSymbol: name, pointSize: size) {
            Image(nsImage: image).renderingMode(.template)
        } else {
            Image(systemName: name).font(.system(size: size, weight: weight))
        }
    }
}
