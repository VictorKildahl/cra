/// What Change Icon… puts on a folder's front: one of Arc's 24 folder glyphs, or any SF Symbol the picker's search
/// finds. Arc's folder picker has only its glyphs; the search is Cra's own, the one a space's Icon tab has
/// (`SFSymbolCatalog`), asked for on PR #1185 so a folder can wear the same icon as its space.
public enum FolderIconPick: Hashable {
    case arc(FolderSymbol)
    case system(String)

    private static let arcPrefix = "folder:"

    /// The picker grid's id: an SF Symbol by its own name, an Arc glyph as "folder:<name>". No SF Symbol has a
    /// colon in its name, and several share a name with an Arc glyph (`star`, `bolt`).
    public var pickerID: String {
        switch self {
        case .arc(let symbol): Self.arcPrefix + symbol.rawValue
        case .system(let name): name
        }
    }

    public init?(pickerID: String) {
        if pickerID.hasPrefix(Self.arcPrefix) {
            guard let symbol = FolderSymbol(rawValue: String(pickerID.dropFirst(Self.arcPrefix.count))) else { return nil }
            self = .arc(symbol)
        } else {
            guard !pickerID.isEmpty else { return nil }
            self = .system(pickerID)
        }
    }

    /// The folder picker's grid before anything is typed: Arc's 24 folder glyphs in Arc's order, then the space
    /// picker's symbols, so a folder can match its space. The three a space draws as Arc's own artwork (planet,
    /// pizza, skull, `ArcSpaceIcon.ionicon`) are left out: on a folder they would be the plain SF Symbol.
    public static let pickerSuggestions: [String] = FolderSymbol.allCases.map { FolderIconPick.arc($0).pickerID }
        + SpaceIcon.pickerSymbols.filter { ArcSpaceIcon.ionicon(forSymbol: $0) == nil }
}

extension SidebarItem {
    /// The folder's icon, either kind. Setting one clears the other. Only a Cra with the search writes
    /// `folderSystemSymbol`, and it clears `folderSymbol` as it does, so a folder with both was edited by hand or
    /// merged from two Macs: the SF Symbol is the newer pick.
    public var folderIconPick: FolderIconPick? {
        get {
            if let name = folderSystemSymbol, !name.isEmpty { return .system(name) }
            return folderSymbol.map(FolderIconPick.arc)
        }
        set {
            switch newValue {
            case .arc(let symbol)?: folderSymbol = symbol; folderSystemSymbol = nil
            case .system(let name)?: folderSymbol = nil; folderSystemSymbol = name
            case nil: folderSymbol = nil; folderSystemSymbol = nil
            }
        }
    }
}
