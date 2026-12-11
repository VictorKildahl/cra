import Foundation

/// What the sidebar's URL field reads and where (the toolbar hidden). With no page to name it is Arc's search
/// field: a magnifier and a short "Search..." that fits the narrowest sidebar, where the Command Bar's "Search or
/// Enter URL…" was cut off in the middle (GitHub #1400). The Command Bar and the toolbar keep that one. Places
/// measured from the reporter's capture of Arc beside Cra (a 164 pt sidebar, dark, 2.7 px a point): the glass 12 pt
/// of ink with its middle 17.5 pt in, the text from 34 pt, in the address's own 13 pt.
public struct SidebarAddressField: Equatable, Sendable {
    public var text: String
    public var showsGlass: Bool
    /// From the field's left edge to the text.
    public var textLeading: Double

    public static let placeholder = "Search..."

    /// Arc sets the placeholder in medium and a page's address in regular, both 13 pt (PR #1451, measured on its
    /// field: the placeholder's strokes as wide as Cra's in medium, a fifth wider than in regular).
    public var textIsMedium: Bool { showsGlass }
    /// From the field's left edge to the glass's middle.
    public static let glassCentre = 17.5

    /// Arc's magnifier, drawn rather than SF's `magnifyingglass`, whose handle reaches twice as far past the ring.
    /// A square `glassBox` wide, measured from its top left: the ring's middle on both axes, its radius to the middle
    /// of the stroke, and where the 45° handle's round end is centred on both axes.
    public static let glassBox = 12.0
    public static let glassRingCentre = 5.4
    public static let glassRingRadius = 4.65
    public static let glassStroke = 1.4
    public static let glassHandleEnd = 11.15

    /// Arc slides the text and magnifier when the magnifier comes or goes (a space with a page and an empty one,
    /// GitHub #1492), measured frame by frame on the reporter's 60 fps recording: no fade, the new text starts where
    /// the old one stood and moves the 22 pt between the two leadings, ease-out, the magnifier riding along and
    /// clipped at the field's edge. The link and slider buttons come and go at once.
    public static let slideDuration = 0.11

    /// Where the new text starts, from its own place, as it slides home; nil swaps in place (the magnifier stays,
    /// the field is first drawn, or Reduce Motion is on). The magnifier moves by the same amount.
    public static func slide(from old: SidebarAddressField?, to new: SidebarAddressField, reduceMotion: Bool = false) -> Double? {
        guard let old, old.showsGlass != new.showsGlass, !reduceMotion else { return nil }
        return old.textLeading - new.textLeading
    }

    /// An address too long for the field: Arc shows its start and fades it out before the link button, no "…"
    /// (GitHub #1489; Cra cut it in the middle, "theo…t.com"). Measured on the reporter's 60 fps recording of Arc's
    /// field (1.91 px a point): full ink until about 16 pt before the end, a straight fade to nothing that ends about
    /// 2 pt short of the first button.
    public static let fadeWidth = 16.0
    public static let fadeEndsBeforeButtons = 2.0

    /// Where the fade starts and ends, from the text's left edge, when the text is wider than its `room` (from the
    /// text's left edge to the first button, or the field's end); nil when it fits, which needs none.
    public static func fade(textWidth: Double, room: Double) -> ClosedRange<Double>? {
        guard textWidth > room else { return nil }
        let end = max(0, room - fadeEndsBeforeButtons)
        return max(0, end - fadeWidth)...end
    }

    /// `searching`: ⌃Space gave the field the keys (SidebarKeyRing, #1387); Arc's reads its placeholder then, with a page open.
    public static func reads(address: String, hasPage: Bool, searching: Bool = false) -> SidebarAddressField {
        hasPage && !searching ? SidebarAddressField(text: address, showsGlass: false, textLeading: 12)
            : SidebarAddressField(text: placeholder, showsGlass: true, textLeading: 34)
    }
}
