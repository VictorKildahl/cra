import AppKit
import CoreText

extension FolderSymbol {
    var title: String {
        switch self {
        case .star: return L10n.tr("Star")
        case .bookmark: return L10n.tr("Bookmark")
        case .heart: return L10n.tr("Heart")
        case .bolt: return L10n.tr("Lightning")
        case .triangle: return L10n.tr("Triangle")
        case .asterisk: return L10n.tr("Asterisk")
        case .bell: return L10n.tr("Bell")
        case .lightbulb: return L10n.tr("Lightbulb")
        case .chat: return L10n.tr("Chat")
        case .people: return L10n.tr("People")
        case .tools: return L10n.tr("Tools")
        case .egg: return L10n.tr("Egg")
        case .circle: return L10n.tr("Circle")
        case .moon: return L10n.tr("Moon")
        case .planet: return L10n.tr("Planet")
        case .leaf: return L10n.tr("Leaf")
        case .cloud: return L10n.tr("Cloud")
        case .paw: return L10n.tr("Paw")
        case .cutlery: return L10n.tr("Cutlery")
        case .airplane: return L10n.tr("Airplane")
        case .music: return L10n.tr("Music")
        case .video: return L10n.tr("Video")
        case .code: return L10n.tr("Code")
        case .skull: return L10n.tr("Skull")
        }
    }

    var image: NSImage { Self.images[self]! }

    private static let font: NSFont = {
        guard let url = Bundle.main.url(forResource: "Ionicons", withExtension: "ttf", subdirectory: "fonts"),
              let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider) else {
            preconditionFailure("Missing or invalid Ionicons font")
        }
        return CTFontCreateWithGraphicsFont(font, 16, nil, nil) as NSFont
    }()

    private static let images: [FolderSymbol: NSImage] = Dictionary(uniqueKeysWithValues: allCases.map { symbol in
        let text = NSAttributedString(string: symbol.ionicon, attributes: [.font: font, .foregroundColor: NSColor.black])
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let size = text.size()
            text.draw(at: NSPoint(x: (rect.width - size.width) / 2, y: (rect.height - size.height) / 2))
            return true
        }
        image.isTemplate = true
        return (symbol, image)
    })
}
