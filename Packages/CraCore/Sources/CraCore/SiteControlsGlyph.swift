import CoreGraphics
import Foundation

/// Arc's site controls glyph, on the button that comes up over the sidebar's address field (GitHub #1742, @giladgd's
/// captures of Arc and Cra in #942). Cra drew SF's `slider.horizontal.2.square`: 14 × 15 pt of ink, a rounded rectangle
/// with small corners and little room round its sliders. Arc's, measured on its own glyph drawn 20 times over, fills
/// 16 of an 18 pt box with a squircle whose sides curve all the way round (a superellipse, |x|⁴ + |y|⁴ = r⁴), and holds
/// two sliders whose knobs are rings. Measurements from the box's middle, in its points; the space is flipped (y down).
public enum SiteControlsGlyph {
    /// The box the glyph is measured in; Arc draws it 18 pt on the field's 28 pt buttons.
    public static let box = 18.0

    /// The squircle: the middle of its stroke from the box's middle, its exponent and its stroke.
    public static let frameHalf = 7.3
    public static let frameExponent = 4.0
    public static let frameStroke = 1.3

    /// The tracks: 2.1 pt above and below the middle, their round ends' middles 3.5 pt either side of it.
    public static let trackOffset = 2.1
    public static let trackHalf = 3.5
    public static let trackStroke = 1.25

    /// The knobs: rings 1.25 pt right of the middle on the top track and left of it on the bottom one, the middle of
    /// their stroke 1.22 pt round.
    public static let knobOffset = 1.25
    public static let knobRadius = 1.22
    public static let knobStroke = 1.0

    /// The glyph's ink in a `side`-point square, to be filled (nonzero).
    public static func outline(side: Double) -> CGPath {
        glyph(side: side, filled: false)
    }

    /// The boosted glyph cuts the sliders out of the same outer silhouette.
    public static func filledOutline(side: Double) -> CGPath {
        glyph(side: side, filled: true)
    }

    private static func glyph(side: Double, filled: Bool) -> CGPath {
        let s = side / box, m = box / 2
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * s, y: y * s) }

        let frame = CGMutablePath()
        let steps = 144
        for i in 0..<steps {
            let t = Double(i) / Double(steps) * 2 * .pi
            let c = cos(t), n = sin(t), e = 2 / frameExponent
            let pt = p(m + frameHalf * copysign(pow(abs(c), e), c), m + frameHalf * copysign(pow(abs(n), e), n))
            if i == 0 { frame.move(to: pt) } else { frame.addLine(to: pt) }
        }
        frame.closeSubpath()
        let stroke = frame.copy(strokingWithWidth: frameStroke * s, lineCap: .round, lineJoin: .round, miterLimit: 10)

        var sliders = CGMutablePath() as CGPath
        // A track stops where its round end reaches the knob's hole, so it never shows through it.
        let reach = knobRadius + trackStroke / 2 - knobStroke / 2
        for (y, knob) in [(m - trackOffset, m + knobOffset), (m + trackOffset, m - knobOffset)] {
            let tracks = CGMutablePath()
            tracks.move(to: p(m - trackHalf, y))
            tracks.addLine(to: p(knob - reach, y))
            tracks.move(to: p(knob + reach, y))
            tracks.addLine(to: p(m + trackHalf, y))
            sliders = sliders.union(tracks.copy(strokingWithWidth: trackStroke * s, lineCap: .round, lineJoin: .round, miterLimit: 10))
            let ring = CGPath(ellipseIn: CGRect(x: (knob - knobRadius) * s, y: (y - knobRadius) * s,
                                                width: 2 * knobRadius * s, height: 2 * knobRadius * s), transform: nil)
            sliders = sliders.union(ring.copy(strokingWithWidth: knobStroke * s, lineCap: .round, lineJoin: .round, miterLimit: 10))
        }
        return filled ? frame.union(stroke).subtracting(sliders) : stroke.union(sliders)
    }
}
