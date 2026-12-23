import CoreGraphics
import Foundation

/// Dia's card beside a sidebar tab (Settings ▸ Tabs ▸ "Tab card on hover", `AppSettings.tabHoverCard`): Cra's own, not
/// in Arc, off by default. The pointer rests on a tab row, and a card right of the sidebar, centred on the row, shows the
/// tab's full name and its site over a row of buttons for what its menu does most. Off, the row is Arc's: its ✕, and its name in a tip
/// after `TabTooltip.delay`.
public enum TabHoverCard {
    /// What the list is doing around the tab row under the pointer. The list reads it on every change of the hovered row,
    /// so it holds only what `opens` needs, and nothing that takes a lookup to find.
    public struct Row: Equatable, Sendable {
        public var renaming: Bool
        /// A tab or a link is being dragged.
        public var dragging: Bool
        /// A mouse button is down: the press may be the start of a drag.
        public var buttonDown: Bool
        /// The list scrolled less than 0.2 s ago: rows slide under a pointer that stays put.
        public var scrolling: Bool
        /// The tabs the row's menu acts on: two or more picked with ⌘/⇧-click, else 1.
        public var picks: Int
        /// The row gets Arc's Previews card (Gmail, Calendar, a site's recent pages), which wins.
        public var previewCard: Bool

        public init(renaming: Bool = false, dragging: Bool = false, buttonDown: Bool = false, scrolling: Bool = false,
                    picks: Int = 1, previewCard: Bool = false) {
            self.renaming = renaming
            self.dragging = dragging
            self.buttonDown = buttonDown
            self.scrolling = scrolling
            self.picks = picks
            self.previewCard = previewCard
        }
    }

    /// The tab a card acts on, read once as the card shows: what decides its buttons.
    public struct Tab: Equatable, Sendable {
        /// The tab is in the pinned section (a folder there too), not in Today. A favorite is a tile in the grid and never
        /// a row, so no card opens on one.
        public var pinned: Bool
        /// The window's open tab.
        public var open: Bool
        /// The window has an open tab in the row's space to split with (the tab menu's Open in Split View).
        public var canSplit: Bool
        /// A Blank Window's tab: no pinned section, no favorites.
        public var blank: Bool
        /// Settings ▸ Max ▸ Ask on Page, and Apple Intelligence's model on this Mac (the app asks for the model only while
        /// the setting is on).
        public var askOnPage: Bool
        public var appleIntelligence: Bool

        public init(pinned: Bool = false, open: Bool = false, canSplit: Bool = false, blank: Bool = false,
                    askOnPage: Bool = false, appleIntelligence: Bool = false) {
            self.pinned = pinned
            self.open = open
            self.canSplit = canSplit
            self.blank = blank
            self.askOnPage = askOnPage
            self.appleIntelligence = appleIntelligence
        }
    }

    /// One of the card's buttons, left to right.
    public struct Slot: Equatable, Sendable {
        public enum Kind: String, Sendable { case pin, favorite, split, ask }
        public var kind: Kind
        public var enabled: Bool
        public var symbol: String
        /// Its tip: the tab menu's or the menu bar's words.
        public var help: String

        public init(kind: Kind, enabled: Bool, symbol: String, help: String) {
            (self.kind, self.enabled, self.symbol, self.help) = (kind, enabled, symbol, help)
        }
    }

    /// Whether a pointer resting on `row` opens its card. Any tab row does, pinned, open or shown under a closed folder,
    /// while nothing else has the row or the pointer.
    public static func opens(setting: Bool, row: Row) -> Bool {
        setting && !row.renaming && !row.dragging && !row.buttonDown && !row.scrolling && row.picks < 2 && !row.previewCard
    }

    /// Dia's pushpin, bookmark, split and chat, in Cra's words, each saying what it would do to the tab where it is. Pin
    /// acts as ⌘D does and takes its title: Unpin Tab moves a pinned tab to Today, where the menu's Remove Pin archives
    /// it. Dia's bookmark is Add to Favorites, as Cra keeps bookmarks only for import and export; a pinned tab still gets
    /// it. Split is the tab menu's: Add Split View on the open tab, Open in Split View on another while the window has an
    /// open tab in its space, dimmed where the menu leaves it out. Dia's chat sends the page to a cloud model, so Cra's
    /// fourth slot is Ask on Page on the Mac's own, shown only while it is on and the model is there.
    public static func buttons(for tab: Tab) -> [Slot] {
        var slots: [Slot] = []
        if !tab.blank {
            slots.append(tab.pinned ? Slot(kind: .pin, enabled: true, symbol: "pin.slash", help: L10n.tr("Unpin Tab"))
                                    : Slot(kind: .pin, enabled: true, symbol: "pin", help: L10n.tr("Pin Tab")))
            slots.append(Slot(kind: .favorite, enabled: true, symbol: "star", help: L10n.tr("Add to Favorites")))
        }
        slots.append(Slot(kind: .split, enabled: tab.open || tab.canSplit, symbol: "rectangle.split.2x1",
                          help: tab.open ? L10n.tr("Add Split View") : L10n.tr("Open in Split View")))
        if tab.askOnPage, tab.appleIntelligence {
            slots.append(Slot(kind: .ask, enabled: true, symbol: "bubble.left", help: L10n.tr("Ask on Page")))
        }
        return slots
    }

    /// The line under the name: the page's site, as Dia 1.60's card shows it ("en.wikipedia.org" under "Arc (web browser)",
    /// a 2x capture of 5 Dec 2026), the host as Cra's URL pill shows it (LittleAddress: no `www.`, no port). Dia 1.60 shows
    /// it under a name of two lines too, and its card grows for it (`cardHeight`). A page with no host (a new tab, a file,
    /// an internal page) gets no line: no capture of Dia shows that case yet.
    public static func site(url: String) -> String? {
        LittleAddress.host(of: url)
    }

    /// The site's top below the card's top: `siteBaselineGap` under the top of the name's last line. The name and the site
    /// are both 13 pt and both labels draw their first line as far down from their top, so their baselines are as far apart.
    public static func siteTop(titleLines: Int, lineHeight: CGFloat) -> CGFloat {
        TabHoverCardMetrics.titleTop + CGFloat(titleLines - 1) * lineHeight + TabHoverCardMetrics.siteBaselineGap
    }

    /// The card's height: Dia's 91 pt, and one name line more where the site sits under a name of two lines, so the site
    /// keeps its gap above the buttons.
    public static func cardHeight(titleLines: Int, showsSite: Bool, lineHeight: CGFloat) -> CGFloat {
        TabHoverCardMetrics.height + (showsSite && titleLines > 1 ? lineHeight : 0)
    }

    /// The card's width for a name `name` pt wide on one line and a site `site` pt wide (0 with no site line): the wider
    /// of the two with `titleInset` on each side and the page's icon (`iconColumn`) before them, rounded up to whole
    /// points so the name keeps its line, and kept between `minWidth` and `maxWidth`. A longer name takes a second line,
    /// and a longer site is cut. Dia 1.61, 11 Dec 2026, 35 tabs, names measured in its 13 pt medium: 168 pt for one
    /// character and for names up to 116 pt, 192 pt for a name of 140 pt, 198 pt for one of 146 pt on one line, and a
    /// name of 148 pt takes two lines; a site of 128 pt gives 179 pt, and one of 160 pt is cut at 198 pt.
    public static func width(name: CGFloat, site: CGFloat = 0) -> CGFloat {
        let fit = (max(name, site) + 2 * TabHoverCardMetrics.titleInset + TabHoverCardMetrics.iconColumn).rounded(.up)
        return min(max(fit, TabHoverCardMetrics.minWidth), TabHoverCardMetrics.maxWidth)
    }

    /// The page's icon's middle below the card's top: halfway between the name's top and the bottom of the site line, or
    /// of the name's last line where there is no site. Dia 1.61 (11 Dec 2026, 2x): Wikipedia's 16 pt icon from 23.5 to
    /// 39.5 pt down beside a name of one line and its site, and the globe 8 pt lower beside a name of two lines.
    public static func iconMidY(titleLines: Int, showsSite: Bool, lineHeight: CGFloat) -> CGFloat {
        let bottom = showsSite ? siteTop(titleLines: titleLines, lineHeight: lineHeight) + lineHeight
                               : TabHoverCardMetrics.titleTop + CGFloat(titleLines) * lineHeight
        return (TabHoverCardMetrics.titleTop + bottom) / 2
    }

    /// The buttons' centres from the card's left edge: each in the middle of an equal share of the width, as Dia's four are,
    /// also on a narrower card (Dia 1.61's 168 pt card: 22, 63, 105 and 147 pt).
    public static func slotCenters(count: Int, width: CGFloat) -> [CGFloat] {
        (0..<max(count, 0)).map { CGFloat(2 * $0 + 1) * width / CGFloat(2 * count) }
    }

    /// The card's top (screen points, y up): centred on the row, kept `inset` inside the window, as a folder's preview is.
    public static func cardTop(rowMidY: CGFloat, height: CGFloat, windowMinY: CGFloat, windowMaxY: CGFloat, inset: CGFloat) -> CGFloat {
        max(min(rowMidY + height / 2, windowMaxY - inset), windowMinY + inset + height)
    }
}

/// The card's size, its title and its buttons, from Toni's 2x screenshot of Dia (30 Nov 2026): 198 × 91 pt with a 1 pt
/// ring, 14 pt in from the sides, the name's first line's top about 15 pt down, two lines at most; the buttons' centres
/// 18.5 pt above the bottom, their glyphs about 14 pt tall. Dia 1.61 (11 Dec 2026) draws the name in medium, not
/// semibold, and puts the page's 16 pt icon left of it, the name 8 pt after the icon. The width fits the name and the
/// site (`TabHoverCard.width`): 168 pt for a short name, 198 pt at most.
public enum TabHoverCardMetrics {
    public static let minWidth: CGFloat = 168
    public static let maxWidth: CGFloat = 198
    public static let height: CGFloat = 91
    public static let corner: CGFloat = 12
    public static let ring: CGFloat = 1
    public static let titleInset: CGFloat = 14
    public static let titleTop: CGFloat = 15
    public static let titleSize: CGFloat = 13
    public static let titleLines = 2
    /// The page's icon, `titleInset` in from the left (TabHoverCard.iconMidY), and the room it takes before the name and
    /// the site: the icon and 8 pt.
    public static let iconSize: CGFloat = 16
    public static let iconColumn: CGFloat = 24
    /// The site under the name (Dia 1.60, 5 Dec 2026): 13 pt regular, its baseline 17 pt under the name's last line's.
    public static let siteSize: CGFloat = 13
    public static let siteBaselineGap: CGFloat = 17
    public static let buttonSize: CGFloat = 28
    /// A button's centre above the card's bottom.
    public static let buttonCenterY: CGFloat = 18.5
    public static let glyphSize: CGFloat = 14
}

/// How the card comes and goes. Dia's timing isn't measured yet, so it is Arc's Previews card's (FavoritePreviewMotion):
/// it shows 0.25 s after the pointer rests on the row and grows from 80 %; once the pointer has left the row and the
/// card, it waits 0.15 s, then fades out, shrinking a little.
public enum TabHoverCardMotion {
    public static let showDelay = FavoritePreviewMotion.showDelay
    public static let openScale = FavoritePreviewMotion.openScale
    public static let openDuration = FavoritePreviewMotion.openDuration
    public static let closeDelay = FavoritePreviewMotion.closeDelay
    public static let closeScale = FavoritePreviewMotion.closeScale
    public static let closeDuration = FavoritePreviewMotion.closeDuration
}

/// The card's colours for the Mac's appearance. Dark: Toni's screenshot of Dia (30 Nov 2026), a #262626 card in a
/// #3C3C3C ring, the name #DEDEDE and the glyphs #9D9D9D, with no shadow to see on a dark page; Dia 1.60's site line is
/// the glyphs' grey (5 Dec 2026). Light, a dimmed glyph and a button's hover fill: Cra's, until Dia's are measured.
public struct TabHoverCardTones: Equatable, Sendable {
    public typealias Ink = CaptureMenuTones.Ink

    public var fill: Ink
    public var ring: Ink
    public var title: Ink
    /// The site under the name.
    public var site: Ink
    public var glyph: Ink
    /// A button that can't act now (Open in Split View with nothing to split with), and a button under the pointer.
    public var glyphOff: Ink
    public var buttonHover: Ink
    /// The card's shadow (black at this opacity).
    public var shadow: Double

    /// `dark`: the Mac's appearance where the card shows.
    public init(dark: Bool) {
        if dark {
            fill = Ink(RGB(0x26 / 255, 0x26 / 255, 0x26 / 255))
            ring = Ink(RGB(0x3C / 255, 0x3C / 255, 0x3C / 255))
            title = Ink(RGB(0xDE / 255, 0xDE / 255, 0xDE / 255))
            site = Ink(RGB(0x9D / 255, 0x9D / 255, 0x9D / 255))
            glyph = Ink(RGB(0x9D / 255, 0x9D / 255, 0x9D / 255))
            glyphOff = Ink(RGB(0x9D / 255, 0x9D / 255, 0x9D / 255), 0.4)
            buttonHover = Ink(RGB(1, 1, 1), 0.08)
            shadow = 0.35
        } else {
            fill = Ink(RGB(0xFA / 255, 0xFA / 255, 0xFA / 255))
            ring = Ink(RGB(0, 0, 0), 0.1)
            title = Ink(RGB(0, 0, 0), 0.85)
            site = Ink(RGB(0, 0, 0), 0.5)
            glyph = Ink(RGB(0, 0, 0), 0.5)
            glyphOff = Ink(RGB(0, 0, 0), 0.2)
            buttonHover = Ink(RGB(0, 0, 0), 0.06)
            shadow = 0.12
        }
    }
}
