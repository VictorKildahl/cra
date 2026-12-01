import CoreGraphics
import Foundation

/// Dia's card beside a sidebar tab (Settings ▸ Tabs ▸ "Tab card on hover", `AppSettings.tabHoverCard`): Cra's own, not
/// in Arc, off by default. The pointer rests on a tab row, and a card right of the sidebar, centred on the row, shows the
/// tab's full name. Off, the row is Arc's: its ✕, and its name in a tip after `TabTooltip.delay`.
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

    /// Whether a pointer resting on `row` opens its card. Any tab row does, pinned, open or shown under a closed folder,
    /// while nothing else has the row or the pointer.
    public static func opens(setting: Bool, row: Row) -> Bool {
        setting && !row.renaming && !row.dragging && !row.buttonDown && !row.scrolling && row.picks < 2 && !row.previewCard
    }

    /// The card's top (screen points, y up): centred on the row, kept `inset` inside the window, as a folder's preview is.
    public static func cardTop(rowMidY: CGFloat, height: CGFloat, windowMinY: CGFloat, windowMaxY: CGFloat, inset: CGFloat) -> CGFloat {
        max(min(rowMidY + height / 2, windowMaxY - inset), windowMinY + inset + height)
    }
}

/// The card's size and its title, from Toni's 2x screenshot of Dia (30 Nov 2026): 198 × 91 pt with a 1 pt ring, the
/// name 14 pt in from the sides, its first line's top about 15 pt down, semibold, two lines at most.
public enum TabHoverCardMetrics {
    public static let width: CGFloat = 198
    public static let height: CGFloat = 91
    public static let corner: CGFloat = 12
    public static let ring: CGFloat = 1
    public static let titleInset: CGFloat = 14
    public static let titleTop: CGFloat = 15
    public static let titleSize: CGFloat = 13
    public static let titleLines = 2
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
/// #3C3C3C ring, the name #DEDEDE and the glyphs #9D9D9D, with no shadow to see on a dark page. Light: Cra's, until
/// Dia's light card is measured.
public struct TabHoverCardTones: Equatable, Sendable {
    public typealias Ink = CaptureMenuTones.Ink

    public var fill: Ink
    public var ring: Ink
    public var title: Ink
    public var glyph: Ink
    /// The card's shadow (black at this opacity).
    public var shadow: Double

    /// `dark`: the Mac's appearance where the card shows.
    public init(dark: Bool) {
        if dark {
            fill = Ink(RGB(0x26 / 255, 0x26 / 255, 0x26 / 255))
            ring = Ink(RGB(0x3C / 255, 0x3C / 255, 0x3C / 255))
            title = Ink(RGB(0xDE / 255, 0xDE / 255, 0xDE / 255))
            glyph = Ink(RGB(0x9D / 255, 0x9D / 255, 0x9D / 255))
            shadow = 0.35
        } else {
            fill = Ink(RGB(0xFA / 255, 0xFA / 255, 0xFA / 255))
            ring = Ink(RGB(0, 0, 0), 0.1)
            title = Ink(RGB(0, 0, 0), 0.85)
            glyph = Ink(RGB(0, 0, 0), 0.5)
            shadow = 0.12
        }
    }
}
