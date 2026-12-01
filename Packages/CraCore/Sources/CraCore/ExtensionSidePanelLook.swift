import CoreGraphics
import Foundation

/// How an extension's side panel draws its header. Arc has no side panel; Cra's card is Chrome's,
/// the header inside it over the page. Dia 1.59 puts the header on the window's colour above a card
/// that holds only the page (Settings ▸ Extensions ▸ Side panels, `AppSettings.sidePanelHeaderAbove`).
public enum ExtensionSidePanelLook: String, Equatable, Sendable {
    /// Cra's card: the extension's icon, name and close button on the page's canvas at the card's
    /// top, a hairline, and the page under them.
    case headerInCard
    /// Dia's: the header on the window's colour, and the page alone on a card under it.
    case headerAbove

    public init(headerAbove: Bool) { self = headerAbove ? .headerAbove : .headerInCard }

    /// Measured on Dia 1.59 at 2x, 1 Dec 2026, with the Claude extension's panel beside a split: the
    /// header runs from the top of the page area (the split's group) down to the card, 80 px; the
    /// card's top is 40 px under the icon's middle.
    public var headerHeight: CGFloat { self == .headerAbove ? 40 : 36 }
    /// The name 16 pt after the icon in Dia (33 px from the icon's edge to the C's, less the C's
    /// 1 px bearing), 8 in Cra's card.
    public var titleGap: CGFloat { self == .headerAbove ? 16 : 8 }
    /// Dia's name is SF 13 pt regular: "Claude" 83 × 21 px with a 2.81 px stem on its l, as AppKit
    /// draws it at 2x. Cra's card has 13 pt medium.
    public var titleSize: CGFloat { 13 }
    public var titleIsMedium: Bool { self == .headerInCard }
    /// Dia's ✕ is 24 × 24 px of ink, as the xmark symbol is at 15 pt regular; Cra's card has 11 pt.
    public var closeGlyphSize: CGFloat { self == .headerAbove ? 15 : 11 }
    /// The close button's room from the panel's trailing edge: Dia's ✕ is centred 38 px in, 6 + 13 pt.
    public var closeTrailing: CGFloat { self == .headerAbove ? 6 : 8 }
    /// The ✕'s ink, of the header's ink: Dia's is white at 55 % (154 on its 31 ground), its name at 85 %.
    public var closeAlpha: CGFloat { self == .headerAbove ? 0.55 : 0.7 }

    /// The extension's icon: 16 pt, 12 pt in from the panel's leading edge, in both (Dia: 32 px, 24 px
    /// from the card's edge).
    public static let iconSize: CGFloat = 16
    public static let iconInset: CGFloat = 12
    /// The close button, a 26 pt square with the toolbar's hover fill.
    public static let closeSide: CGFloat = 26

    /// Where the panel's parts go in its column of `size` (the side panel's frame), y up as AppKit
    /// draws it. `titleHeight` is the name's text height. Dia's look lands on whole pixels at `scale`;
    /// Cra's card keeps the frames it always had.
    public func layout(size: CGSize, titleHeight: CGFloat, scale: CGFloat = 2) -> ExtensionSidePanelLayout {
        let w = size.width, h = headerHeight
        let s = max(1, scale)
        func px(_ v: CGFloat) -> CGFloat { self == .headerAbove ? (v * s).rounded() / s : v }
        let top = px(size.height - h)
        let icon = CGRect(x: Self.iconInset, y: px((h - Self.iconSize) / 2), width: Self.iconSize, height: Self.iconSize)
        let close = CGRect(x: w - closeTrailing - Self.closeSide, y: px((h - Self.closeSide) / 2),
                           width: Self.closeSide, height: Self.closeSide)
        let titleX = icon.maxX + titleGap
        let title = CGRect(x: titleX, y: px((h - titleHeight) / 2), width: max(0, close.minX - 8 - titleX), height: titleHeight)
        let header = CGRect(x: 0, y: top, width: w, height: h)
        switch self {
        case .headerInCard:
            let page = CGRect(x: 0, y: 0, width: w, height: max(0, size.height - h - 1))
            return ExtensionSidePanelLayout(header: header, icon: icon, title: title, closeButton: close,
                                            hairline: CGRect(x: 0, y: size.height - h - 1, width: w, height: 1),
                                            card: CGRect(origin: .zero, size: size), page: page)
        case .headerAbove:
            let card = CGRect(x: 0, y: 0, width: w, height: max(0, top))
            return ExtensionSidePanelLayout(header: header, icon: icon, title: title, closeButton: close,
                                            hairline: nil, card: card, page: card)
        }
    }
}

/// The side panel's parts, from `ExtensionSidePanelLook.layout`. The header's icon, title and close
/// button are in the header's own coordinates; the rest in the panel's.
public struct ExtensionSidePanelLayout: Equatable, Sendable {
    public var header: CGRect
    public var icon: CGRect
    public var title: CGRect
    public var closeButton: CGRect
    /// The line under a header inside the card; nil when the header sits above it.
    public var hairline: CGRect?
    /// The rounded card: the whole panel, or what the header above it leaves.
    public var card: CGRect
    /// Where the panel's page goes.
    public var page: CGRect

    public init(header: CGRect, icon: CGRect, title: CGRect, closeButton: CGRect, hairline: CGRect?, card: CGRect, page: CGRect) {
        self.header = header
        self.icon = icon
        self.title = title
        self.closeButton = closeButton
        self.hairline = hairline
        self.card = card
        self.page = page
    }
}
