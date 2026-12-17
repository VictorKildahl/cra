import CraCore
import Testing

/// A tab row's ✕ and speaker on a light theme take the tone Arc's glyphs have with Arc in front (#1790).
struct SidebarRowGlyphToneTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1790"))
    func lightRowsAreNoLongerTheBackgroundTone() {
        // Cra drew them at black 0.26, Arc's tone for a window in the background.
        #expect(SidebarTones.rowGlyph(dark: false, close: true) == .init(white: false, alpha: 0.59))
        #expect(SidebarTones.rowGlyph(dark: false, close: false) == .init(white: false, alpha: 0.59))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1790"))
    func darkRowsKeepArcsMeasuredTones() {
        #expect(SidebarTones.rowGlyph(dark: true, close: true) == .init(white: true, alpha: 0.6))
        #expect(SidebarTones.rowGlyph(dark: true, close: false) == .init(white: true, alpha: 0.55))
    }
}
