import CoreGraphics
import Foundation

/// Which buttons Arc's toolbar carries, in order, for a pane's state; PaneToolbarView makes
/// and places the views. Measured against Arc 1.170: the full bar is sidebar toggle ← → ↻ on
/// the left and pinned extensions, Extensions, Split View on the right; the developer bar swaps
/// the navigation for copy · divider · Capture Window, Capture · divider · Console, Network,
/// Inspect (Arc's Toggle Console, Toggle Network Panel and Inspect Element, GitHub #88; Capture
/// Window is Arc's Capture in Portrait Mode, GitHub #1295). The toggle is there only while the sidebar is hidden or floating: otherwise
/// the sidebar's header carries it (Arc 1.171, GitHub #50). With the sidebar on the right (#464)
/// the toggle ends the bar instead, on the side the sidebar comes from.
///
/// A split pane's bar (Arc 1.171, GitHub #178) has no toggle and no Split View button. The
/// focused pane carries ← → ↻, the address, the pinned extensions, Extensions, the split options
/// and close; the other panes show only Arc's essential controls (`onlyShowEssentialControls`:
/// ← →, the address and close) until the pointer is over their bar (Arc's `onHover` toolbar
/// blueprint), which reveals the rest.
///
/// The Extensions button (Arc's sliders) opens the Site Control Center: Share, Boost, Capture,
/// the extensions with their "+" and the site's settings. It is there with no extension
/// installed too, in the toolbar and in the sidebar's URL field (GitHub #226).
public struct ToolbarComposition: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case noTab, emptyPane, normal, developer }

    /// What an empty pane's bar reads (`noTab`, `emptyPane`), centred, in 13 pt. Arc sets it in medium, as it does the
    /// sidebar's "Search..." (`SidebarAddressField.textIsMedium`, PR #1451, measured on Arc's bar).
    public static let placeholder = L10n.tr("Search or Enter URL…")
    public static let placeholderIsMedium = true

    /// The bar's ← → and ↻ are 15.5 pt medium, where Cra drew them 15 pt regular: 16 pt semibold read a little too big
    /// and too bold, and 17 pt heavy much too bold (Victor's eye on 9 Dec 2026, #1400). The sidebar's header draws its
    /// ← → ↻ the same, and the toggle takes their weight (#1597); the site's lock stays regular.
    public static let navigationGlyphPointSize: Double = 15.5
    /// ↻ (and the double-headed ↻) is drawn a little smaller than ← →: at 15.5 pt arrow.clockwise's ring is 7.35 pt out
    /// from its centre where Arc's icon-browser-navigation-reload's is 6.977, and giladgd's side-by-side screenshots on
    /// #942 show Cra's ↻ about a pixel wider (#1733). 14.75 pt brings the ring to Arc's. ✕ keeps the arrows' size.
    public static let reloadGlyphPointSize: Double = 14.75
    /// A narrow sidebar's ← → ••• shrink with their 28 pt boxes, as Arc's do: on Victor's capture of both (9 Dec 2026,
    /// #1400) Arc's ← is 57 px wide beside the toggle and 50 px in the narrowest sidebar, 0.88 of it.
    public static let narrowNavigationGlyphPointSize: Double = 13.5
    public static let navigationGlyphWeight: GlyphWeight = .medium
    /// The sidebar toggle is medium, as heavy as the ← → ↻ beside it, in the bar and in the sidebar's header. Regular read
    /// lighter and smaller than Arc's toggle on Risengan's side-by-side recordings of both (#1597; Victor chose medium,
    /// 13 Dec 2026, over the regular of #1400).
    public static let toggleGlyphWeight: GlyphWeight = .medium
    /// A narrow sidebar's arrows are semibold, where its regular views keep them medium: bold read too heavy on them
    /// (Victor's eye, 9 Dec 2026, #1400). Its ••• take bold.
    public static let narrowNavigationGlyphWeight: GlyphWeight = .semibold
    public static let narrowMoreGlyphWeight: GlyphWeight = .bold
    /// The sidebar's address pill draws its Copy URL, Reader and Extensions glyphs as heavy as the ← → ↻ beside them:
    /// regular, they read thinner than the navigation (#1475), and the bar's own address field already draws its link
    /// medium. Their sizes (14 and 15 pt) stay.
    public static let urlPillGlyphWeight: GlyphWeight = navigationGlyphWeight
    /// The Little Window's puzzle piece and Copy Link take the address pill's weight, as the main window's buttons do:
    /// regular, they read thinner than the main toolbar's and the sidebar's (ikoshura, PR #1905).
    public static let littleWindowGlyphWeight: GlyphWeight = urlPillGlyphWeight

    /// An SF Symbol weight, so the app decides the drawing from CraCore without importing AppKit.
    public enum GlyphWeight: String, Equatable, Sendable { case regular, medium, semibold, bold, heavy }

    /// Reader (#1202, not in Arc): its button while the page has an article (ReaderArticle.offersReader), filled
    /// while Reader is open, and only with Settings' "Show the Reader button" on (#1253).
    public enum ReaderButton: Equatable, Sendable {
        case none, offered, open

        var item: Item? { self == .none ? nil : .reader(open: self == .open) }

        /// The button only with Settings ▸ General ▸ "Show the Reader button" on (#1253), off by default.
        public func shown(_ setting: Bool) -> ReaderButton { setting ? self : .none }
    }

    public enum Item: Equatable, Sendable {
        case toggleSidebar
        /// Reader's button (ReaderButton): after the Extensions button and the pinned extensions, before Split View (#1253).
        case reader(open: Bool)
        case back(enabled: Bool)
        case forward(enabled: Bool)
        /// An ✕ while the page loads.
        case reload(loading: Bool, enabled: Bool)
        case copyURL
        case downloads
        /// A rule between the developer bar's groups: the first after Copy, the second before Console.
        case divider
        /// The developer bar's Capture Window (Arc's picture glyph): Capture in Portrait Mode (#1295).
        case captureWindow
        /// The developer bar's Capture (Arc's camera): Capture… (⇧⌘2).
        case capture
        case secondDivider
        case console
        case network
        case inspect
        case pinnedExtension(String)
        /// Pop-ups Chromium blocked on the page (BlockedPopups): Chrome's address-bar icon,
        /// before the translate button.
        case blockedPopups
        /// Arc's translate button (`character.bubble`, "Translation Options"), while Chromium
        /// can translate the page or it is translated (GitHub #310).
        case translate
        case extensions
        case addSplit
        case splitOptions
        case closePane
    }

    public var left: [Item] = []
    public var right: [Item] = []
    /// A right-click (or ⌃-click) on ↻ shows the reload menu (PR #517): every working ↻, a split
    /// pane's too, whose bar focuses its page as the menu opens so the commands act on that pane.
    public var reloadMenu = false

    /// `hovered`: the pointer is over this bar, which reveals an unfocused pane's controls.
    /// `translatable`: the page offers translation (PageTranslation.offersTranslation).
    /// `blockedPopups`: Chromium holds back pop-ups the page opened (BlockedPopups.waiting).
    /// `reader`: Reader's button (#1202).
    public init(kind: Kind, inSplit: Bool, sidebarVisible: Bool, sidebarSide: SidebarSide = .left, focusedPane: Bool,
                hovered: Bool = false, canGoBack: Bool, canGoForward: Bool, isLoading: Bool, pinnedExtensions: [String],
                translatable: Bool = false, blockedPopups: Bool = false, reader: ReaderButton = .none, downloads: Bool = false) {
        // Arc's essential controls only: a split pane that neither has the focus nor the pointer.
        let essentialOnly = inSplit && !focusedPane && !hovered
        // Never in a split pane or an empty one.
        let toggles = !inSplit && !sidebarVisible && kind != .emptyPane
        defer { if toggles, sidebarSide == .right { right.append(.toggleSidebar) } }
        if toggles, sidebarSide == .left { left.append(.toggleSidebar) }
        switch kind {
        case .noTab:
            left += [.back(enabled: false), .forward(enabled: false), .reload(loading: false, enabled: false)]
        case .emptyPane:
            left = [.back(enabled: false), .forward(enabled: false)]
        case .normal:
            left += [.back(enabled: canGoBack), .forward(enabled: canGoForward)]
            if !essentialOnly { left.append(.reload(loading: isLoading, enabled: true)) }
        case .developer:
            right += [.copyURL, .divider, .captureWindow, .capture, .secondDivider, .console, .network, .inspect]
        }
        // Downloads belong to the window. Hovering a different split pane mustn't duplicate its button.
        if downloads && focusedPane { right.append(.downloads) }
        // Arc's right end: pinned extensions, the Extensions button, then Split View (not in a
        // split); also on the no-tab bar. The developer bar has the Extensions button first.
        if !essentialOnly, kind != .emptyPane {
            if blockedPopups, kind == .normal || kind == .developer { right.append(.blockedPopups) }
            // Arc 1.172: the translate button sits right before the sliders, 36 pt apart (#310).
            if translatable, kind == .normal || kind == .developer { right.append(.translate) }
            let pins = pinnedExtensions.map(Item.pinnedExtension)
            right += kind == .developer ? [.extensions] + pins : pins + [.extensions]
            // Reader, Cra's own: between the Extensions button and Split View (#1253), so Arc's buttons keep their places.
            if let item = reader.item, kind == .normal || kind == .developer { right.append(item) }
            if !inSplit { right.append(.addSplit) }
        }
        reloadMenu = left.contains { if case .reload(_, true) = $0 { true } else { false } }
        if inSplit {
            // On a hovered pane too: its bar then doesn't move when a click on it takes the focus.
            if !essentialOnly, kind != .emptyPane { right.append(.splitOptions) }
            right.append(.closePane)
        }
    }

    /// The sidebar's URL field while the toolbar is hidden, shown on hover over the header: the
    /// pinned extensions while they leave the address its room (else they go in the grid over the
    /// favorites), Copy Link, then the Site Control Center's sliders (Arc 1.171, GitHub #226).
    /// Reader's button (#1202, not in Arc) comes last while the page has an article (#1253).
    public static func urlFieldAccessories(pinnedExtensions: [String], fieldWidth: CGFloat, reader: ReaderButton = .none,
                                           downloads: Bool = false) -> [Item] {
        // Downloads stays visible outside the hover strip and reserves one box beside it.
        let pins = PinnedExtensionGrid.fitsInURLField(count: pinnedExtensions.count, fieldWidth: fieldWidth, downloads: downloads) ? pinnedExtensions : []
        return pins.map(Item.pinnedExtension) + [.copyURL, .extensions] + (reader.item.map { [$0] } ?? [])
    }
}
