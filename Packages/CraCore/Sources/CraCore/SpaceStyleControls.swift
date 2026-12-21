import CoreGraphics
import Foundation

/// The theme editor's intensity slider and grain dial as Arc 1.173.1 has them (its SpaceStyleEditor
/// code, and a 120 Hz, 2x screen recording of the slider dragged end to end, 18 Nov 2026).
public enum SpaceStyleControls {
    // MARK: Ticks

    /// Arc plays a generic haptic tick (`performFeedbackPattern: 0`, now) whenever one of the two
    /// values crosses a step: its editor calls one helper with 0.1 for the slider (0x1017bcb0c). The
    /// dial ticks at each of its 20 steps, once a step (giladgd's report and Arc 1.178.2, #2206);
    /// Cra ticked it every fifth of a turn.
    public static let intensityStep: Double = 0.1
    public static let grainStep: Double = 1.0 / Double(dialSteps)

    /// Whether moving a value from `old` to `new` ticks: a multiple of `step` (0, step, 2 × step…
    /// up to 1) lies between them, the end it reaches included (0x1017bcf84). The step it leaves
    /// isn't: it ticked on arriving, and a drag that stops on a step and goes on gave two haptics
    /// there where Arc gives one (#2206).
    public static func ticks(from old: Double, to new: Double, step: Double) -> Bool {
        guard old != new, step > 0 else { return false }
        let lo = min(old, new), hi = max(old, new)
        var k = 0
        while Double(k) * step <= 1 + 1e-9 {
            let mark = Double(k) * step
            if mark >= lo - 1e-12, mark <= hi + 1e-12, abs(mark - old) > 1e-12 { return true }
            k += 1
        }
        return false
    }

    // MARK: The dial (#1304)

    /// What the dial's 41 pt centre shows. Arc's dial at no grain is an empty ring; its grain disc only comes with
    /// some grain (#1293's Arc 1.175 captures, 6 Dec 2026). Cra drew the disc at 15 % grain even at none (#1304).
    public enum DialCentre: Equatable, Sendable { case grain, emptyRing }
    public static func dialCentre(noise: Double) -> DialCentre { noise > 0 ? .grain : .emptyRing }

    /// The ink opacities round the dial (white on the dark card, black on the light one). In the same captures a lit
    /// dot is white at 59 % on the dark card's 42 and an unlit one 19 %; the empty ring is the unlit dots' tone.
    public static let litDotTone = 0.55
    public static let unlitDotTone = 0.18
    public static let emptyRingTone = unlitDotTone

    /// Whether dot `i` of `count`, from twelve o'clock clockwise, is lit: the dots up to the knob are, and none at no grain.
    public static func dotLit(_ i: Int, of count: Int, noise: Double) -> Bool {
        noise > 0 && count > 0 && Double(i) / Double(count) <= noise
    }

    /// The dial turns in Arc's 20 fixed steps, one per dot (#2206).
    public static let dialSteps = 20

    /// The grain for a knob turned `turn` of the way round from twelve o'clock (0…1): the nearer of the two dots
    /// it lies between, as Arc's knob lands (Arc 1.178.2: let go at 50° and at 62°, it stood on the 54° dot).
    public static func dialValue(turn: Double) -> Double {
        let steps = Double(dialSteps)
        return min(max((turn * steps).rounded() / steps, 0), 1)
    }

    /// The grain a click on the dial turns on from none: Arc's knob jumps to 16 of its 20 dots.
    public static let dialClickOn = 0.8

    /// What a click on the dial's centre does, from giladgd's Arc 1.178.2 recording (#2206): with grain, the next
    /// texture at the same strength; after the dial's last texture, no grain; from none, 80 % in the first texture.
    /// Cra only ever went on to the next texture, so a click never turned the grain off or back on (#1293).
    public static func dialClick(noise: Double, texture: ThemeOverlay) -> (noise: Double, texture: ThemeOverlay) {
        guard noise > 0 else { return (dialClickOn, ThemeOverlay.dial[0]) }
        return texture == ThemeOverlay.dial.last ? (0, texture) : (noise, texture.next)
    }

    // MARK: No colour

    /// Whether the slider and the dial take a drag. With no colour on the pad, Arc's colourless theme (#300), Arc
    /// disables both under Light, Dark and Auto: no thumb, no knob, and the window keeps one fixed tint
    /// (`SpaceThemeVariants.colourless`, #1214). Cra let both move, giving that theme a see-through or grainy look.
    public static func enabled(key: [String]) -> Bool { !key.isEmpty }
    /// What a disabled slider and dial draw, as ink opacities (black on a light card, white on a dark one). Arc's look
    /// empty: the whole wave in one light tone on its track, the dial an empty ring of dots all the same tone, no thumb
    /// and no knob. Cra 0.1.66–0.1.68 faded the enabled drawing instead, which kept the wave dark up to the theme's
    /// intensity and the dial's grain disc and lit dot, so the controls still looked set (#1214).
    public struct DisabledLook: Equatable, Sendable {
        /// The track under the wave.
        public let track: Double
        /// The whole wave: nothing is lit up to where the thumb was.
        public let wave: Double
        /// Every dot round the dial: none is lit.
        public let dots: Double
        /// The dial's ring; inside it is empty, no grain.
        public let ring: Double

        public init(track: Double, wave: Double, dots: Double, ring: Double) {
            self.track = track; self.wave = wave; self.dots = dots; self.ring = ring
        }
    }

    /// Measured on Arc 1.175's colourless theme on a light card (manonstreet, 8 Dec 2026): the wave 211 and the track
    /// 229 on the card's 248 (15 % and 8 % black), the dial's dots and ring 212–216 (15 %). The dark card wasn't
    /// measured: it keeps Cra's own unlit tones.
    public static func disabledLook(lightCard: Bool) -> DisabledLook {
        lightCard ? DisabledLook(track: 0.08, wave: 0.15, dots: 0.15, ring: 0.15)
            : DisabledLook(track: 0.1, wave: 0.25, dots: 0.18, ring: 0.12)
    }

    // MARK: Hover on the pad (#1220)

    /// Arc's pad knobs grow together: with the pointer on any one of them every knob is a tenth larger (a 2x recording
    /// of Arc 1.175's editor, 5 Dec 2026: the main knob 45 → 49 pt, a small one 27 → 30 pt, in about 0.1 s, back in about
    /// 0.12 s). Cra grew only the knob under the pointer. A dragged knob shrinks while it is held, as before.
    public static let knobHoverScale: CGFloat = 1.1
    public static let knobPressedScale: CGFloat = 0.92
    public static func knobScale(_ knob: Int, hovered: Int?, dragging: Int?) -> CGFloat {
        if dragging == knob { return knobPressedScale }
        return hovered != nil || dragging != nil ? knobHoverScale : 1
    }

    /// Arc's Auto, Light and Dark under the pointer (same recording): the chosen one's tile comes up behind the one
    /// under the pointer, in the same fill, and its glyph grows (the sun 16.7 → 17.8 pt across, the moon 16 → 16.8)
    /// while its ink stays as it was. Cra brightened the ink instead.
    public static let toggleHoverGlyphScale: CGFloat = 1.06
    public static func toggleTileShown(chosen: Bool, hovered: Bool) -> Bool { chosen || hovered }
    public static func toggleGlyphScale(chosen: Bool, hovered: Bool) -> CGFloat { hovered && !chosen ? toggleHoverGlyphScale : 1 }

    // MARK: The slider

    /// The wave's height is its most times the value (Arc: strength = maxAmplitude × value), so it
    /// is a flat line at nothing. Measured: 33.5 pt from trough to crest at full, with a 5 pt line.
    public static let waveMaxAmplitude: CGFloat = 14.25
    public static let waveLine: CGFloat = 5
    /// The thumb's centre runs between points this far inside the slider's ends (202.8 pt of travel).
    public static let trackInset: CGFloat = 10.5
    /// Under the pointer or held, the thumb is a tenth larger, on a spring (0.25 s, damped 0.9).
    public static let heldScale: CGFloat = 1.1
    public static let heldSpring: (response: Double, damping: Double) = (0.25, 0.9)

    public static func waveAmplitude(value: Double) -> CGFloat {
        waveMaxAmplitude * CGFloat(min(max(value, 0), 1))
    }

    /// The thumb grows with the value: 11.5 × 40.5 pt at nothing, 25.5 × 53 pt at full (measured
    /// held, 12.5 × 44.5 and 28 × 58.5 pt).
    public static func thumbSize(value: Double, held: Bool) -> CGSize {
        let v = CGFloat(min(max(value, 0), 1)), k = held ? heldScale : 1
        return CGSize(width: (11.5 + 14 * v) * k, height: (40.5 + 12.7 * v) * k)
    }
}
