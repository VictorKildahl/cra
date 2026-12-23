/// What Change Icon… puts on a folder's front: one of Arc's 24 folder glyphs, or any SF Symbol the picker's search
/// finds. Arc's folder picker has only its glyphs; the search is Cra's own, the one a space's Icon tab has
/// (`SFSymbolCatalog`), asked for on PR #1185 so a folder can wear the same icon as its space. Under Settings ▸ Tabs ▸
/// "More folder icons" an emoji too (`FolderIconLook`).
public enum FolderIconPick: Hashable {
    case arc(FolderSymbol)
    case system(String)
    case emoji(String)

    private static let arcPrefix = "folder:"
    private static let emojiPrefix = "emoji:"

    /// The picker grid's id: an SF Symbol by its own name, an Arc glyph as "folder:<name>", an emoji as "emoji:<emoji>".
    /// No SF Symbol has a colon in its name, and several share a name with an Arc glyph (`star`, `bolt`).
    public var pickerID: String {
        switch self {
        case .arc(let symbol): Self.arcPrefix + symbol.rawValue
        case .system(let name): name
        case .emoji(let emoji): Self.emojiPrefix + emoji
        }
    }

    public init?(pickerID: String) {
        if pickerID.hasPrefix(Self.arcPrefix) {
            guard let symbol = FolderSymbol(rawValue: String(pickerID.dropFirst(Self.arcPrefix.count))) else { return nil }
            self = .arc(symbol)
        } else if pickerID.hasPrefix(Self.emojiPrefix) {
            let emoji = String(pickerID.dropFirst(Self.emojiPrefix.count))
            guard !emoji.isEmpty else { return nil }
            self = .emoji(emoji)
        } else {
            guard !pickerID.isEmpty else { return nil }
            self = .system(pickerID)
        }
    }

    /// The folder picker's grid before anything is typed: Arc's 24 folder glyphs in Arc's order, then the space
    /// picker's symbols, so a folder can match its space. Those a space draws as Arc's own artwork (planet,
    /// pizza, skull, shapes, `ArcSpaceIcon.ionicon`) are left out: on a folder they would be the plain SF Symbol.
    public static let pickerSuggestions: [String] = FolderSymbol.allCases.map { FolderIconPick.arc($0).pickerID }
        + SpaceIcon.pickerSymbols.filter { ArcSpaceIcon.ionicon(forSymbol: $0) == nil }

    /// An Arc folder's icon from `data.list.customInfo.iconType` in `StorableSidebar.json`.
    public static func fromArcIconType(_ iconType: [String: Any]?, symbolExists: (String) -> Bool) -> FolderIconPick? {
        guard let iconType else { return nil }
        if let emoji = iconType["emoji_v2"] as? String, !emoji.isEmpty { return .emoji(emoji) }
        if let code = iconType["emoji"] as? Int, let scalar = UnicodeScalar(code) { return .emoji(String(Character(scalar))) }
        if let name = iconType["icon"] as? String {
            if let symbol = FolderSymbol.fromArcIcon(name) { return .arc(symbol) }
            if let sf = ArcSpaceIcon.symbol(forArcIcon: name) { return .system(sf) }
            return nil
        }
        if let name = iconType["symbol"] as? String, !name.isEmpty, symbolExists(name) { return .system(name) }
        return nil
    }
}

extension SidebarItem {
    /// The folder's icon, any kind. Setting one clears the others. Only a Cra with the search writes
    /// `folderSystemSymbol`, and it clears `folderSymbol` as it does, so a folder with both was edited by hand or
    /// merged from two Macs: the SF Symbol is the newer pick. An emoji, which only a Cra with More folder icons writes,
    /// is newer still.
    public var folderIconPick: FolderIconPick? {
        get {
            if let emoji = folderEmoji, !emoji.isEmpty { return .emoji(emoji) }
            if let name = folderSystemSymbol, !name.isEmpty { return .system(name) }
            return folderSymbol.map(FolderIconPick.arc)
        }
        set {
            folderSymbol = nil
            folderSystemSymbol = nil
            folderEmoji = nil
            switch newValue {
            case .arc(let symbol)?: folderSymbol = symbol
            case .system(let name)?: folderSystemSymbol = name
            case .emoji(let emoji)?: folderEmoji = emoji
            case nil: break
            }
        }
    }
}
