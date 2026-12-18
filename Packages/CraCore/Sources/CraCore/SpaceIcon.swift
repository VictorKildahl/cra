import Foundation

/// A space's icon: an emoji, an SF Symbol from the Icon tab (Arc's 56 plus Cra's extras), a picture
/// the user chose, or none (Remove Icon). sidebar.json keeps it as `emoji`, `symbol` and
/// `iconImage`, never more than one: a symbol or picture leaves `emoji` empty.
public enum SpaceIcon: Hashable, Sendable {
    case emoji(String)
    case symbol(String)
    /// PNG bytes of a user-chosen picture, scaled small by the app.
    case image(Data)
    case none

    /// What New Space starts with.
    public static let newSpace = SpaceIcon.emoji("🌱")

    /// The stored fields: a picture wins over a symbol, and a symbol over an emoji beside it.
    public init(emoji: String, symbol: String?, image: Data? = nil) {
        if let image, !image.isEmpty { self = .image(image) }
        else if let symbol, !symbol.isEmpty { self = .symbol(symbol) } else if emoji.isEmpty { self = .none } else { self = .emoji(emoji) }
    }

    /// `Space.emoji`: empty for a symbol, a picture or no icon.
    public var emoji: String {
        if case .emoji(let e) = self { return e }
        return ""
    }

    /// `Space.symbol`.
    public var symbol: String? {
        if case .symbol(let s) = self { return s }
        return nil
    }

    /// `Space.iconImage`.
    public var image: Data? {
        if case .image(let d) = self { return d }
        return nil
    }
}

extension Space {
    /// Reading and writing both fields at once, so an emoji and a symbol never stack (#205).
    public var icon: SpaceIcon {
        get { SpaceIcon(emoji: emoji, symbol: symbol, image: iconImage) }
        set {
            emoji = newValue.emoji
            symbol = newValue.symbol
            iconImage = newValue.image
        }
    }

    /// Every space picture takes the theme's ink where its space isn't the open one (menus, lists, closed dock cells):
    /// template for one colour, duotone for several (SpaceIconTint).
    public var tintsIconImage: Bool { tintsIconImage(open: false) }

    /// Full colour while its space is open; theme ink (template or duotone) while closed.
    public func tintsIconImage(open: Bool) -> Bool {
        iconImage?.isEmpty == false && !open
    }

    /// The name as a menu lists it: the emoji first when there is one, so a space with a symbol,
    /// a picture or no icon (a dot in the dock) has no gap in front of its name.
    public var labeled: String { emoji.isEmpty ? title : "\(emoji) \(title)" }
}

extension TabCustomIcon {
    /// The cache key's prefix for a pick from Change Icon…'s picker (#640); nil for Remove, which goes back to
    /// the site's icon.
    public static func keyPrefix(for icon: SpaceIcon) -> String? {
        switch icon {
        case .emoji: emojiPrefix
        case .symbol: symbolPrefix
        case .image: imagePrefix
        case .none: nil
        }
    }
}
