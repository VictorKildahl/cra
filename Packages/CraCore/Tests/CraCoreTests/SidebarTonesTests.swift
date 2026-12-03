import CraCore
import Testing

/// GitHub #293: the sidebar's section titles, URL pill and favorite tiles in Arc 1.172.1's tones.
@Suite struct SidebarTonesTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/293")) func sectionTitlesAreDimmerThanSecondaryText() {
        #expect(SidebarTones.sectionTitle(dark: false) == .init(white: false, alpha: 0.46))
        #expect(SidebarTones.sectionTitle(dark: true) == .init(white: true, alpha: 0.45))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/293")) func pillAndTilesShareArcsHover() {
        #expect(SidebarTones.pill(dark: false) == .init(white: false, alpha: 0.045))
        #expect(SidebarTones.pill(dark: true) == .init(white: true, alpha: 0.095))
        // Hovered, the pill darkens on a light theme like a tile does; it no longer goes near-white.
        #expect(SidebarTones.pillHover(dark: false) == .init(white: false, alpha: 0.09))
        #expect(SidebarTones.pillHover(dark: true) == .init(white: true, alpha: 0.145))
    }

    /// Arc 1.176.0's ↓ Clear at rest, in the sidebar and on the Library ▸ Spaces cards: over a dark space dimmer than
    /// the palette's tertiary text (white 0.38), over a light one as dim.
    @Test func todayClearAtRestIsArcsGrey() {
        #expect(SidebarTones.todayClear(dark: true) == .init(white: true, alpha: 0.30))
        #expect(SidebarTones.todayClear(dark: false) == .init(white: false, alpha: 0.38))
    }
}
