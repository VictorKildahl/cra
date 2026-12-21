import CoreGraphics
import Foundation
import CraCore
import Testing

/// Arc's theme editor slider and dial (Arc 1.173.1, 18 Nov 2026).
struct SpaceStyleControlsTests {
    @Test func aValueTicksAsItCrossesAStep() {
        #expect(SpaceStyleControls.ticks(from: 0.08, to: 0.12, step: 0.1))
        #expect(SpaceStyleControls.ticks(from: 0.12, to: 0.08, step: 0.1))
        #expect(!SpaceStyleControls.ticks(from: 0.12, to: 0.18, step: 0.1))
        // The dial's steps are twice as far apart.
        #expect(!SpaceStyleControls.ticks(from: 0.25, to: 0.35, step: 0.2))
        #expect(SpaceStyleControls.ticks(from: 0.35, to: 0.45, step: 0.2))
        // Both ends are steps.
        #expect(SpaceStyleControls.ticks(from: 0.03, to: 0, step: 0.1))
        #expect(SpaceStyleControls.ticks(from: 0.97, to: 1, step: 0.2))
    }

    /// A drag lands on a step and goes on past it: Arc plays one haptic there, Cra played two, one arriving and one
    /// leaving (giladgd's Arc 1.178.2 recording, 20 Dec 2026).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2206")) func aStepTicksOnceWhenADragStopsOnItAndGoesOn() {
        #expect(SpaceStyleControls.ticks(from: 0.19, to: 0.2, step: 0.2))
        #expect(!SpaceStyleControls.ticks(from: 0.2, to: 0.21, step: 0.2))
        #expect(SpaceStyleControls.ticks(from: 0.21, to: 0.2, step: 0.2))
        #expect(!SpaceStyleControls.ticks(from: 0.2, to: 0.19, step: 0.2))
        // Leaving an end doesn't tick either; reaching it does (above).
        #expect(!SpaceStyleControls.ticks(from: 0, to: 0.03, step: 0.1))
        #expect(!SpaceStyleControls.ticks(from: 1, to: 0.97, step: 0.2))
        // A step further on still ticks after leaving one.
        #expect(SpaceStyleControls.ticks(from: 0.2, to: 0.45, step: 0.2))
    }

    /// A click on the dial's centre, from giladgd's Arc 1.178.2 recording (20 Dec 2026): with grain it goes on to the
    /// next texture, after the last one it turns the grain off, and from off it turns it on at 80 % with the first.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2206")) func aClickOnTheDialCyclesTexturesThenOffThenEightyPercent() {
        var noise = 0.0, texture = ThemeOverlay.tweed
        var seen: [String] = []
        for _ in 0..<5 {
            (noise, texture) = SpaceStyleControls.dialClick(noise: noise, texture: texture)
            seen.append(String(format: "%.2f %@", noise, texture.rawValue))
        }
        #expect(seen == ["0.80 grain", "0.80 sand", "0.80 denim", "0.80 tweed", "0.00 tweed"])
        // A grain set by turning keeps its strength while the textures change.
        #expect(SpaceStyleControls.dialClick(noise: 0.35, texture: .grain) == (0.35, .sand))
        // Arc's fourth texture, the soft blotches, is on its dial too (the same recording): after denim, before none.
        #expect(SpaceStyleControls.dialClick(noise: 0.35, texture: .denim) == (0.35, .tweed))
        #expect(SpaceStyleControls.dialClick(noise: 0.35, texture: .tweed) == (0, .tweed))
    }

    /// Arc's dial turns in 20 fixed steps, one per dot: let go between two dots, the knob sits on the nearer one (Arc
    /// 1.178.2, 21 Dec 2026: released at 50° and at 62°, the knob stood on the 54° dot both times). Cra's turned
    /// smoothly, and ticked every fifth of a turn instead of at each step (#2206).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/2206")) func theDialTurnsInTwentyStepsAndTicksAtEach() {
        #expect(SpaceStyleControls.dialSteps == 20)
        #expect(SpaceStyleControls.dialValue(turn: 50.0 / 360) == 0.15)
        #expect(SpaceStyleControls.dialValue(turn: 62.0 / 360) == 0.15)
        #expect(SpaceStyleControls.dialValue(turn: 0.012) == 0)
        #expect(SpaceStyleControls.dialValue(turn: 0.8) == 0.8)
        // Just short of twelve o'clock from the left is the last step: all of it.
        #expect(SpaceStyleControls.dialValue(turn: 0.99) == 1)
        // Every step is a tick, once.
        #expect(SpaceStyleControls.grainStep == 0.05)
        #expect(SpaceStyleControls.ticks(from: 0.1, to: 0.15, step: SpaceStyleControls.grainStep))
        #expect(!SpaceStyleControls.ticks(from: 0.15, to: 0.15, step: SpaceStyleControls.grainStep))
    }

    @Test func nothingTicksWithoutAMoveOrAStep() {
        #expect(!SpaceStyleControls.ticks(from: 0.5, to: 0.5, step: 0.1))
        #expect(!SpaceStyleControls.ticks(from: 0.1, to: 0.9, step: 0))
    }

    @Test func aFastDragOverSeveralStepsTicksOnce() {
        #expect(SpaceStyleControls.ticks(from: 0.05, to: 0.95, step: 0.1))
    }

    @Test func theWaveIsFlatAtNothingAndFullAtOne() {
        #expect(SpaceStyleControls.waveAmplitude(value: 0) == 0)
        #expect(SpaceStyleControls.waveAmplitude(value: 1) == 14.25)
        // Measured 20 pt from trough to crest at 0.54, 5 pt of it the line.
        #expect(abs(2 * SpaceStyleControls.waveAmplitude(value: 0.54) + 5 - 20) < 0.5)
        #expect(SpaceStyleControls.waveAmplitude(value: 3) == 14.25)
    }

    @Test func theThumbGrowsWithTheValue() {
        let none = SpaceStyleControls.thumbSize(value: 0, held: false)
        let full = SpaceStyleControls.thumbSize(value: 1, held: false)
        #expect(none.width == 11.5 && none.height == 40.5)
        #expect(full.width == 25.5 && abs(full.height - 53.2) < 0.001)
        // Held it is a tenth larger: 12.5 × 44.5 pt and 28 × 58.5 pt in the recording.
        let heldNone = SpaceStyleControls.thumbSize(value: 0, held: true)
        let heldFull = SpaceStyleControls.thumbSize(value: 1, held: true)
        #expect(abs(heldNone.width - 12.5) < 0.2 && abs(heldNone.height - 44.5) < 0.2)
        #expect(abs(heldFull.width - 28) < 0.1 && abs(heldFull.height - 58.5) < 0.1)
        // At rest at 0.8 it was 22 × 50.5 pt.
        let rest = SpaceStyleControls.thumbSize(value: 0.8, held: false)
        #expect(abs(rest.width - 22) < 0.8 && abs(rest.height - 50.5) < 0.3)
    }

    /// With no colour on the pad, Arc's colourless theme (#300), Arc disables the slider and the dial under Light,
    /// Dark and Auto, and the window keeps one fixed tint: Cra let both move and so gave the colourless theme a
    /// see-through or grainy look Arc's never has (#1214).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1214"), arguments: ["auto", "light", "dark"])
    func noColourDisablesTheSliderAndTheDial(appearance: String) {
        #expect(!SpaceStyleControls.enabled(key: []))
        #expect(SpaceStyleControls.enabled(key: ["#E63333"]))
        #expect(SpaceStyleControls.enabled(key: ["#E63333", "#2861B3"]))
        let fixed = SpaceThemeVariants.theme(key: [], intensity: SpaceThemeVariants.colourlessIntensity,
                                             noise: SpaceThemeVariants.colourlessNoise, appearance: appearance)
        for (intensity, noise) in [(0.0, 0.0), (1.0, 1.0), (0.2, 0.7), (0.93, 0.0)] {
            #expect(SpaceThemeVariants.theme(key: [], intensity: intensity, noise: noise, appearance: appearance) == fixed)
        }
        // A colour back on the pad uses them again.
        #expect(SpaceThemeVariants.theme(key: ["#E63333"], intensity: 0.2, noise: 0.7, appearance: appearance)
            != SpaceThemeVariants.theme(key: ["#E63333"], intensity: 0.9, noise: 0, appearance: appearance))
    }
}

/// The theme editor's hover, as Arc 1.175 has it (a 2x recording of Arc's editor, 5 Dec 2026, GitHub #1220).
struct SpaceStyleHoverTests {
    /// The report: in Arc the pointer on one colour dot grows all of them; Cra grew only the dot under it.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1220"))
    func thePointerOnOneDotGrowsEveryDot() {
        for knob in 0..<3 {
            #expect(SpaceStyleControls.knobScale(knob, hovered: 1, dragging: nil) == 1.1)
            #expect(SpaceStyleControls.knobScale(knob, hovered: nil, dragging: nil) == 1)
        }
        // A dragged dot still shrinks while it's held; the others stay grown.
        #expect(SpaceStyleControls.knobScale(0, hovered: 0, dragging: 0) == 0.92)
        #expect(SpaceStyleControls.knobScale(2, hovered: 0, dragging: 0) == 1.1)
    }

    /// The report: Arc's sun and moon move under the pointer. The chosen one's tile comes up behind the one under the
    /// pointer and its glyph grows a little; its ink stays as it was (Cra brightened it instead).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1220"))
    func theSunAndMoonGetATileAndGrowUnderThePointer() {
        #expect(SpaceStyleControls.toggleTileShown(chosen: false, hovered: true))
        #expect(!SpaceStyleControls.toggleTileShown(chosen: false, hovered: false))
        #expect(SpaceStyleControls.toggleTileShown(chosen: true, hovered: false))
        #expect(SpaceStyleControls.toggleGlyphScale(chosen: false, hovered: true) == 1.06)
        #expect(SpaceStyleControls.toggleGlyphScale(chosen: false, hovered: false) == 1)
        #expect(SpaceStyleControls.toggleGlyphScale(chosen: true, hovered: true) == 1)
    }

    /// With no colour Arc's slider and dial look empty, not set: one light tone for the whole wave, every dot of the
    /// dial alike and an empty ring, on the light card 15 % black with an 8 % track (manonstreet's Arc 1.175
    /// screenshot). Cra 0.1.68 kept the wave dark up to the intensity and the dial's grain disc and lit dot.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1214"))
    func noColourControlsLookEmptyAsArcs() {
        let light = SpaceStyleControls.disabledLook(lightCard: true)
        #expect(light == .init(track: 0.08, wave: 0.15, dots: 0.15, ring: 0.15))
        #expect(light.wave > light.track, "the wave still shows on its track")
        for card in [true, false] {
            let look = SpaceStyleControls.disabledLook(lightCard: card)
            // Lighter than the faintest of what an enabled control draws lit: the wave up to the thumb (36 % / 75 %)
            // and a lit dot (55 %).
            #expect(look.wave < (card ? 0.36 : 0.75) && look.dots < 0.55)
            #expect([look.track, look.wave, look.dots, look.ring].allSatisfy { $0 > 0 && $0 < 0.3 })
        }
    }

    /// Arc's dial at no grain is an empty ring in the unlit dots' tone, every dot unlit (#1293's Arc 1.175 captures: ring
    /// and dots both 82 on the dark card's 42, white at 19 %); the grain disc only comes with some grain. Cra drew the disc
    /// at 15 % grain even at none, so an imported space with no grain looked grainy in the editor (ikoshura, macOS 27).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1304"))
    func noGrainLeavesTheDialEmptyAsArcs() {
        #expect(SpaceStyleControls.dialCentre(noise: 0) == .emptyRing)
        #expect(SpaceStyleControls.dialCentre(noise: -0.1) == .emptyRing)
        for noise in [0.01, 0.15, 0.5, 1] { #expect(SpaceStyleControls.dialCentre(noise: noise) == .grain) }
        #expect(SpaceStyleControls.unlitDotTone == 0.18)
        // The ring takes the unlit dots' tone, as Arc's does.
        #expect(SpaceStyleControls.emptyRingTone == SpaceStyleControls.unlitDotTone)
        // Every dot is unlit at no grain, the one at twelve o'clock too.
        #expect(SpaceStyleControls.dotLit(0, of: 24, noise: 0) == false)
        #expect((0..<24).filter { SpaceStyleControls.dotLit($0, of: 24, noise: 0.5) }.count == 13)
        #expect((0..<24).allSatisfy { SpaceStyleControls.dotLit($0, of: 24, noise: 1) })
    }
}
