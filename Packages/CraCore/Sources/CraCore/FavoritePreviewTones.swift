import Foundation

/// The colours of Arc's Previews card beside a favorite (Gmail, Live Calendar, recent pages) for the Mac's
/// appearance (GitHub #992). Cra drew the card dark whatever the appearance; Arc's is light in Light mode.
/// Dark: the values measured on Arc 1.172.1 in Dark mode (8 Nov 2026), as Cra drew them before.
/// Light: Arc's Live Calendar card in Light mode, from the reporter's 1x screenshot (30 Nov 2026): a warm
/// white card (250,249,242) with a (165,164,159) edge, hour lines (233,232,225), hour labels at black 50 %
/// (darkest 132,132,128), an olive now-line and dot (104,85,14), the gear on (228,228,228) with a
/// (35,35,35) glyph and the ＋ white with a (207,207,206) ring.
public struct FavoritePreviewTones: Equatable, Sendable {
    public typealias Ink = CaptureMenuTones.Ink

    public var fill: Ink
    public var edge: Ink
    /// Dividers between rows and the calendar's hour lines.
    public var line: Ink
    public var text: Ink
    /// Times, snippets and hour labels.
    public var secondary: Ink
    /// A row under the pointer.
    public var hover: Ink
    /// The calendar's line and dot at the current time.
    public var now: Ink
    /// The single lines of an empty or signed-out card ("You're all caught up", Sign In's text).
    public var muted: Ink
    /// An event on the calendar's timeline, with the pointer on it, and its time range.
    public var event: Ink
    public var eventHover: Ink
    public var eventTime: Ink
    /// The gear's circle and the ＋'s, at rest and under the pointer, their rings, and both glyphs.
    public var gear: Ink
    public var gearHover: Ink
    public var gearRing: Ink
    public var plus: Ink
    public var plusHover: Ink
    public var plusRing: Ink
    public var glyph: Ink
    /// The round buttons' shadow (black at this opacity).
    public var buttonShadow: Double

    /// `dark`: the Mac's appearance where the card shows.
    public init(dark: Bool) {
        if dark {
            fill = Ink(RGB(25 / 255, 24 / 255, 23 / 255))
            edge = Ink(RGB(63 / 255, 62 / 255, 60 / 255))
            line = Ink(RGB(1, 1, 1), 0.08)
            text = Ink(RGB(1, 1, 1), 0.9)
            secondary = Ink(RGB(1, 1, 1), 0.5)
            hover = Ink(RGB(1, 1, 1), 0.07)
            now = Ink(RGB(1, 0.94, 0.78))
            muted = Ink(RGB(1, 1, 1), 0.78)
            event = Ink(RGB(0.22, 0.22, 0.22))
            eventHover = Ink(RGB(0.27, 0.27, 0.27))
            eventTime = Ink(RGB(1, 1, 1), 0.6)
            gear = Ink(RGB(1, 1, 1), 0.24)
            gearHover = Ink(RGB(1, 1, 1), 0.3)
            gearRing = Ink(RGB(1, 1, 1), 0)
            plus = Ink(RGB(0.14, 0.14, 0.14))
            plusHover = Ink(RGB(0.2, 0.2, 0.2))
            plusRing = Ink(RGB(1, 1, 1), 0.14)
            glyph = Ink(RGB(1, 1, 1), 0.9)
            buttonShadow = 0.35
        } else {
            fill = Ink(RGB(250 / 255, 249 / 255, 242 / 255))
            edge = Ink(RGB(165 / 255, 164 / 255, 159 / 255))
            line = Ink(RGB(233 / 255, 232 / 255, 225 / 255))
            text = Ink(RGB(0, 0, 0), 0.85)
            secondary = Ink(RGB(0, 0, 0), 0.5)
            hover = Ink(RGB(0, 0, 0), 0.05)
            now = Ink(RGB(104 / 255, 85 / 255, 14 / 255))
            muted = Ink(RGB(0, 0, 0), 0.7)
            event = Ink(RGB(0, 0, 0), 0.07)
            eventHover = Ink(RGB(0, 0, 0), 0.11)
            eventTime = Ink(RGB(0, 0, 0), 0.55)
            gear = Ink(RGB(228 / 255, 228 / 255, 228 / 255))
            gearHover = Ink(RGB(218 / 255, 218 / 255, 218 / 255))
            gearRing = Ink(RGB(0, 0, 0), 0)
            plus = Ink(RGB(1, 1, 1))
            plusHover = Ink(RGB(242 / 255, 242 / 255, 242 / 255))
            plusRing = Ink(RGB(207 / 255, 207 / 255, 206 / 255))
            glyph = Ink(RGB(35 / 255, 35 / 255, 35 / 255))
            buttonShadow = 0.08
        }
    }
}
