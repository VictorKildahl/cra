/// The 24 symbols of Arc's folder icon picker, in its order (three rows of eight).
public enum FolderSymbol: String, Codable, CaseIterable {
    case star, bookmark, heart, bolt, triangle, asterisk, bell, lightbulb
    case chat, people, tools, egg, circle, moon, planet, leaf
    case cloud, paw, cutlery, airplane, music, video, code, skull
}

extension FolderSymbol {
    /// Arc's `SymbolIconType` name in `StorableSidebar.json` (`data.list.customInfo.iconType.icon`).
    public var arcIconName: String {
        switch self {
        case .bolt: return "flash"
        case .asterisk: return "medical"
        case .bell: return "notifications"
        case .lightbulb: return "bulb"
        case .chat: return "chatBubbleEllipses"
        case .tools: return "construction"
        case .circle: return "ellipse"
        case .cutlery: return "restaurant"
        case .music: return "musicalNote"
        default: return rawValue
        }
    }

    private static let byArcIconName: [String: FolderSymbol] = Dictionary(uniqueKeysWithValues: allCases.map { ($0.arcIconName, $0) })

    public static func fromArcIcon(_ name: String) -> FolderSymbol? { byArcIconName[name] }

    /// The glyph's character in the Ionicons font both apps bundle (Arc's folder icons are Ionicons).
    public var ionicon: String {
        switch self {
        case .star: return "\u{f53b}"
        case .bookmark: return "\u{f193}"
        case .heart: return "\u{f33d}"
        case .bolt: return "\u{f2e3}"
        case .triangle: return "\u{f598}"
        case .asterisk: return "\u{f3f7}"
        case .bell: return "\u{f42d}"
        case .lightbulb: return "\u{f1a8}"
        case .chat: return "\u{f1f3}"
        case .people: return "\u{f451}"
        case .tools: return "\u{f262}"
        case .egg: return "\u{f29b}"
        case .circle: return "\u{f29e}"
        case .moon: return "\u{f40f}"
        case .planet: return "\u{f472}"
        case .leaf: return "\u{f373}"
        case .cloud: return "\u{f23b}"
        case .paw: return "\u{f448}"
        case .cutlery: return "\u{f4e1}"
        case .airplane: return "\u{f109}"
        case .music: return "\u{f415}"
        case .video: return "\u{f5a4}"
        case .code: return "\u{f24d}"
        case .skull: return "\u{f52c}"
        }
    }
}
