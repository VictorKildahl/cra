import Foundation

/// Sidebar tones Cra takes from Arc as an ink and its opacity over the space's colour: white on dark
/// themes, black on light ones. Measured on Arc 1.172.1 at 1x and 2x, 9 Nov 2026 (GitHub #293), in a
/// light vibrant space and a dark one.
public enum SidebarTones {
    /// White (dark themes) or black (light themes) at `alpha`.
    public struct Tone: Equatable, Sendable {
        public var white: Bool
        public var alpha: Double

        public init(white: Bool, alpha: Double) {
            self.white = white
            self.alpha = alpha
        }
    }

    /// The space header's title and a tab group's name: dimmer than the rest of the secondary text.
    /// Arc: white 0.45 over a dark theme, black 0.46 over a light one (Cra had 0.5).
    public static func sectionTitle(dark: Bool) -> Tone {
        Tone(white: dark, alpha: dark ? 0.45 : 0.46)
    }

    /// The sidebar URL pill and a favorite tile at rest. Arc: black 0.045 on light themes, white 0.095 on
    /// dark ones (Cra had 0.08 there).
    public static func pill(dark: Bool) -> Tone {
        Tone(white: dark, alpha: dark ? 0.095 : 0.045)
    }

    /// The pill and the tiles under the pointer, one hover for both: a shade darker on light themes and
    /// lighter on dark ones. Arc: black 0.09 and white 0.145. Cra's pill turned white 0.74 on light themes.
    public static func pillHover(dark: Bool) -> Tone {
        Tone(white: dark, alpha: dark ? 0.145 : 0.09)
    }

    /// A tab row's ✕ and its speaker. Dark themes: Arc's row ✕ measured at white 0.6, its other glyphs 0.55 (29 Oct,
    /// with Arc in front). Light themes: Cra drew them at black 0.26, the tone Arc's header glyphs take only while Arc is
    /// in the background, which read faint on a selected row (#1790). Proposed: black 0.59, the tone the same glyphs
    /// take with Arc in front. Not measured on a light Arc row.
    public static func rowGlyph(dark: Bool, close: Bool) -> Tone {
        dark ? Tone(white: true, alpha: close ? 0.6 : 0.55) : Tone(white: false, alpha: 0.59)
    }

    /// ↓ Clear on the line above Today at rest, its arrow and its word. Arc 1.176.0: about white 0.29 over a dark space's
    /// sidebar (a screen recording, 30 Nov 2026); white 0.31 over a dark Library ▸ Spaces card and about black 0.38
    /// over a light one (a capture, 1 Dec 2026). Cra had the palette's tertiary text, white 0.38 over a dark space.
    public static func todayClear(dark: Bool) -> Tone {
        Tone(white: dark, alpha: dark ? 0.30 : 0.38)
    }

    /// A page's address in the sidebar URL field (#1397). On a dark space Arc's is dim, about white 0.65 over the field,
    /// the ink of the Copy Link and site controls beside it (the reporter's capture of an active Arc window, 9 Dec
    /// 2026), where Cra had the palette's primary white 0.92. A light space wasn't captured: nil keeps the primary ink.
    public static func address(dark: Bool) -> Tone? {
        dark ? Tone(white: true, alpha: 0.65) : nil
    }

    /// The sidebar URL field's "Search..." (#1400). On a dark space Arc's is dimmer than its magnifier, about white
    /// 0.3 against the tertiary text's 0.38 (the reporter's capture, both apps side by side); a light one wasn't
    /// captured and keeps the tertiary text.
    public static func addressPlaceholder(dark: Bool) -> Tone {
        Tone(white: dark, alpha: dark ? 0.30 : 0.38)
    }
}
