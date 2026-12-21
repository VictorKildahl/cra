import CoreGraphics
import Foundation

/// `cra://design`: Cra's design system drawn in a window of its own, every token by its role on a light and a dark
/// ground, and the roles the audit found drawn differently beside each other (docs/design-system.md).
public enum DesignGallery {
    /// The page's address, as typed in the command bar or opened from outside (`open cra://design`).
    public static let address = "cra://design"

    /// Whether a typed address, or the URL the command bar made of it, is the gallery. Typed `cra://<page>` becomes
    /// Chromium's `chrome://<page>` (ChromePageAddress), and Chromium has no `chrome://design`, so both name it.
    public static func isGallery(_ url: String) -> Bool {
        var t = url.trimmingCharacters(in: .whitespaces).lowercased()
        while t.hasSuffix("/") { t.removeLast() }
        return t == address || t == ChromePageAddress.chromePrefix + "design"
    }

    /// One labelled value of the vocabulary.
    public struct Entry<Value: Equatable & Sendable>: Equatable, Sendable {
        public let role: String
        public let value: Value
        /// The Arc it was measured on ("Arc 1.177"), as the code or docs/arc-reverse-engineering.md records it. Nil: no
        /// measurement is recorded, and the gallery says so.
        public let arc: String?
        /// Where the number is written down.
        public let source: String
        public init(_ role: String, _ value: Value, arc: String?, source: String) {
            self.role = role
            self.value = value
            self.arc = arc
            self.source = source
        }
    }

    /// Every corner role, in the order the gallery shows them.
    public static let radii: [Entry<CGFloat>] = [
        .init("Badge", Design.Radius.badge, arc: "Arc 1.172.2", source: "PermissionPopover"),
        .init("Settings card", Design.Radius.settingsCard, arc: "Arc 1.172.2", source: "SettingsMetrics"),
        .init("Dialog field", Design.Radius.dialogField, arc: "Arc 1.171", source: "EditPinnedURLDialog"),
        .init("Page card", Design.Radius.pageCard, arc: "Arc 1.170", source: "CraMetrics"),
        .init("Glyph button", Design.Radius.glyphButton, arc: nil, source: "PaneToolbarView"),
        .init("Menu row", Design.Radius.menuRow, arc: "Arc 1.172", source: "BackForwardMenu"),
        .init("Dialog button", Design.Radius.dialogButton, arc: nil, source: "DialogButton"),
        .init("Popover", Design.Radius.popover, arc: "Arc 1.172.2", source: "PermissionPopover"),
        .init("Menu", Design.Radius.menu, arc: "Arc 1.172", source: "BackForwardMenu"),
        .init("Hover card", Design.Radius.hoverCard, arc: "Arc 1.171", source: "LinkSummaryCardLayout"),
        .init("Toast", Design.Radius.toast, arc: "Arc 1.177", source: "ShinyToast"),
        .init("Tile", Design.Radius.tile, arc: "Arc 1.177", source: "CraMetrics.tileCorner"),
    ]

    /// Every duration role.
    public static let durations: [Entry<Double>] = [
        .init("Sidebar slide", Design.Motion.sidebarSlide, arc: "Arc 1.172.1", source: "SidebarMotion"),
        .init("Row button hover", Design.Motion.rowButtonHover, arc: "Arc 1.177", source: "SidebarHoverTiming"),
        .init("Hover", Design.Motion.hover, arc: "Arc 1.177", source: "SidebarHoverTiming"),
        .init("Press", Design.Motion.press, arc: "Arc 1.177", source: "SidebarButtonPress"),
    ]

    /// Every type size role.
    public static let typeSizes: [Entry<CGFloat>] = [
        .init("Dialog title", Design.TypeSize.dialogTitle, arc: "Arc", source: "AppDialog"),
        .init("Row title", Design.TypeSize.rowTitle, arc: "Arc", source: "CraMetrics.titleSize"),
        .init("Toast", Design.TypeSize.toast, arc: nil, source: "ShinyToast"),
        .init("Body", Design.TypeSize.body, arc: "Arc 1.172.2", source: "SettingsKit"),
        .init("Tooltip", Design.TypeSize.tooltip, arc: "Arc 1.171", source: "ArcTooltip"),
        .init("Caption", Design.TypeSize.caption, arc: "Arc 1.172.2", source: "SettingsKit"),
        .init("Badge", Design.TypeSize.badge, arc: nil, source: "SidebarRowViews"),
    ]

    /// Every shadow, lowest first. None is measured from Arc.
    public static let shadows: [Entry<Design.Shadow>] = [
        .init("Card in the window", Design.Shadow.card, arc: nil, source: "CardShadow"),
        .init("Popover", Design.Shadow.popover, arc: nil, source: "Design.Shadow"),
        .init("Hover card", Design.Shadow.hoverCard, arc: nil, source: "FavoritePreviewCard"),
    ]

    /// A role drawn on a light and a dark ground, each measured on its own.
    public struct InkPair: Equatable, Sendable {
        public let role: String
        public let light: Design.Ink.Fill
        public let dark: Design.Ink.Fill
        /// The Arc each was measured on, nil when no measurement is recorded.
        public let lightArc: String?
        public let darkArc: String?
        public let source: String
        public init(_ role: String, light: Design.Ink.Fill, dark: Design.Ink.Fill, lightArc: String?, darkArc: String?, source: String) {
            self.role = role
            self.light = light
            self.dark = dark
            self.lightArc = lightArc
            self.darkArc = darkArc
            self.source = source
        }
        public func fill(light onLight: Bool) -> Design.Ink.Fill { onLight ? light : dark }
        public func arc(light onLight: Bool) -> String? { onLight ? lightArc : darkArc }
    }

    /// The ink roles.
    public static let inks: [InkPair] = [
        .init("Glyph hover", light: Design.Ink.glyphHover(light: true), dark: Design.Ink.glyphHover(light: false),
              lightArc: "Arc 1.174", darkArc: nil, source: "ToolbarColor"),
        .init("Row hover", light: Design.Ink.rowHover(light: true), dark: Design.Ink.rowHover(light: false),
              lightArc: "Arc 1.170", darkArc: nil, source: "SpacePalette"),
        .init("Separator", light: Design.Ink.separator(light: true), dark: Design.Ink.separator(light: false),
              lightArc: nil, darkArc: nil, source: "SpacePalette"),
    ] + Design.Ink.TextLevel.allCases.map {
        .init("Text, \($0)", light: Design.Ink.text($0, light: true), dark: Design.Ink.text($0, light: false),
              lightArc: nil, darkArc: nil, source: "SpacePalette")
    }

    /// As drawn today: a glyph button's hover on each bar that has one, beside the token. Values the views still write
    /// as numbers are copied here with their file (docs/design-system.md, "Known inconsistencies"); an entry goes
    /// when its view moves onto the token.
    public static let glyphHoversToday: [InkPair] = {
        let light = FindBarButtons.hoverFill(dark: false), dark = FindBarButtons.hoverFill(dark: true)
        return [
            .init("Token: page toolbar", light: Design.Ink.glyphHover(light: true), dark: Design.Ink.glyphHover(light: false),
                  lightArc: "Arc 1.174", darkArc: nil, source: "ToolbarColor"),
            .init("Find bar", light: .init(white: Double(light.white), alpha: Double(light.alpha)),
                  dark: .init(white: Double(dark.white), alpha: Double(dark.alpha)),
                  lightArc: nil, darkArc: "Arc 1.176.1", source: "FindBarButtons"),
            .init("Little Arc strip", light: .init(white: 0, alpha: 0.06), dark: .init(white: 1, alpha: 0.05),
                  lightArc: nil, darkArc: "Arc", source: "LittleChromeTones"),
            .init("Peek bar", light: .init(white: 1, alpha: 0.1), dark: .init(white: 1, alpha: 0.1),
                  lightArc: nil, darkArc: nil, source: "PeekChrome"),
            .init("Extension side panel", light: .init(white: 0, alpha: 0.08), dark: .init(white: 1, alpha: 0.08),
                  lightArc: nil, darkArc: nil, source: "ExtensionSidePanel"),
        ]
    }()

    /// As drawn today: card corners that share a role and differ.
    public static let cornersToday: [Entry<CGFloat>] = [
        .init("Token: Settings card", Design.Radius.settingsCard, arc: "Arc 1.172.2", source: "SettingsMetrics"),
        .init("Settings, Agents card", 12, arc: nil, source: "AgentsPane"),
        .init("Settings, agent tile", 10, arc: nil, source: "MCPAgentTiles"),
        .init("Downloads tray card", DownloadsTrayRow.corner, arc: nil, source: "DownloadsTrayRow"),
        .init("Library item card", 12, arc: nil, source: "LibraryItemCell"),
    ]

    /// As drawn today: hover fades outside the sidebar, beside the measured one.
    public static let hoverFadesToday: [Entry<Double>] = [
        .init("Token: hover", Design.Motion.hover, arc: "Arc 1.177", source: "SidebarHoverTiming"),
        .init("Dialog button", 0.10, arc: nil, source: "DialogButton"),
        .init("Space style editor", 0.12, arc: nil, source: "SpaceStyleEditor"),
        .init("Ask on Page", 0.20, arc: nil, source: "AskOnPageCard"),
    ]
}
