import Foundation

/// An Easel's colours for the appearance it shows in (GitHub #1042). Cra drew every Easel dark; Arc's is light in Light.
/// Dark keeps what Cra measured on Arc 1.172–1.173 (the window's backdrop under a 50 % black veil, a #1E1E1E bar
/// colour for the toolbar, white ink, the tool bar #100D00 with light glyphs). Light is Arc's ARC_EaselUI.bundle
/// (1.176, Assets.car's light values): a flat white canvas (ModalBackground, FloatingElementBackground white), black
/// text (TextColor), the tool bar white with ToolbarIcon (95, 88, 128) glyphs, CaptureButtonHovered / Pressed for
/// the hovered and picked tool.
public struct EaselTones: Equatable, Sendable {
    /// An sRGB colour, 0…1, with its opacity.
    public struct Ink: Equatable, Sendable {
        public var r, g, b, alpha: Double
        public init(_ r: Double, _ g: Double, _ b: Double, _ alpha: Double = 1) { (self.r, self.g, self.b, self.alpha) = (r, g, b, alpha) }
    }

    /// The canvas over the space's backdrop in a tab.
    public var canvas: Ink
    /// The canvas in a Peek, which has no backdrop behind it.
    public var peekCanvas: Ink
    /// The colour the page reports for the toolbar above it.
    public var barColor: String
    /// The title and a text or shape with no colour of its own.
    public var ink: Ink
    /// The tool bar at the bottom: its fill, glyphs, the picked tool, the tool under the pointer, the divider.
    public var toolBar: Ink
    public var toolGlyph: Ink
    public var toolPicked: Ink
    public var toolHover: Ink
    public var toolLine: Ink
    /// The Aa pill beside a picked text box (#2243): Arc's FloatingElementBackground, its Aa in TextColor at 85 % and its
    /// + and − at 23 % (measured on Arc 1.178.2: #262626 and #C3C3C3 on white, #D8D8D8 and #3B3B3B on black).
    public var pillFill: Ink
    public var pillText: Ink
    public var pillStep: Ink

    public init(dark: Bool) {
        if dark {
            canvas = Ink(0, 0, 0, 0.5)
            peekCanvas = Ink(11 / 255, 11 / 255, 11 / 255)
            barColor = "#1E1E1E"
            ink = Ink(1, 1, 1, 0.92)
            toolBar = Ink(0.06, 0.05, 0, 0.96)
            toolGlyph = Ink(1, 1, 1, 0.92)
            toolPicked = Ink(1, 1, 1, 0.22)
            toolHover = Ink(1, 1, 1, 0.145)
            toolLine = Ink(1, 1, 1, 0.1)
            pillFill = Ink(0, 0, 0)
            pillText = Ink(1, 1, 1, 0.85)
            pillStep = Ink(1, 1, 1, 0.23)
        } else {
            canvas = Ink(1, 1, 1)
            peekCanvas = Ink(1, 1, 1)
            barColor = "#FFFFFF"
            ink = Ink(0, 0, 0)
            toolBar = Ink(1, 1, 1)
            toolGlyph = Ink(0.373, 0.345, 0.502)
            toolPicked = Ink(0.89, 0.902, 0.906)
            toolHover = Ink(0.943, 0.947, 0.952)
            toolLine = Ink(0, 0, 0, 0.1)
            pillFill = Ink(1, 1, 1)
            pillText = Ink(0, 0, 0, 0.85)
            pillStep = Ink(0, 0, 0, 0.23)
        }
    }
}
