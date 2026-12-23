import CoreGraphics
import CraCore
import Testing

/// The Site Control Center under the pointer, against giladgd's recordings of Arc (#1815).
struct SiteControlCenterMotionTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func aRowsCircleGrowsUnderThePointer() {
        // 0.39 pt out all round on a 32 pt circle.
        let out = 16 * (SiteControlCenterMotion.circleScale(hovered: true) - 1)
        #expect(abs(out - 0.39) < 0.05)
        #expect(SiteControlCenterMotion.circleScale(hovered: false) == 1)
        #expect(abs(SiteControlCenterMotion.duration - 0.1) < 0.02)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func theFootersButtonsGrowAndGiveUnderAPress() {
        let rest = SiteControlCenterMotion.footerScale(hovered: false, pressed: false)
        let hovered = SiteControlCenterMotion.footerScale(hovered: true, pressed: false)
        let pressed = SiteControlCenterMotion.footerScale(hovered: true, pressed: true)
        #expect(rest == 1 && hovered > rest && pressed < rest)
        // The 84 pt pill was 82.1 wide pressed.
        #expect(abs(84.25 * pressed - 82.1) < 0.5)
        // The hover steps, the press and the release ease.
        #expect(!SiteControlCenterMotion.footerEases(wasPressed: false, pressed: false))
        #expect(SiteControlCenterMotion.footerEases(wasPressed: false, pressed: true))
        #expect(SiteControlCenterMotion.footerEases(wasPressed: true, pressed: false))
    }

    /// Pressed, the pill went from 83 to 99 over a popover at 74, and the "…" from 45 to 64 over one at 39.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func aPressBrightensTheFootersFill() {
        func over(_ bg: Double, _ white: Double) -> Double { bg + white * (255 - bg) }
        let white = SiteControlCenterTones.darkFooterWhite + SiteControlCenterMotion.footerPressedOpacity
        #expect(abs(over(74, white) - 99) <= 3)
        #expect(abs(over(39, white) - 64) <= 4)
        #expect(white > SiteControlCenterTones.darkFooterHoverWhite)
    }

    /// The badge read 135 over 85, and 120 over 74 in the recording.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func theUnpinnedBadgeShowsWhatIsBehindIt() {
        func over(_ bg: Double) -> Double { bg + SiteControlCenterMotion.badgeOpacity * (255 - bg) }
        #expect(abs(over(85) - 135) <= 5)
        #expect(abs(over(74) - 120) <= 5)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func anExtensionsTipHangsFromTheTilesTopRightCorner() {
        let tile = CGRect(x: 100, y: 200, width: 48, height: 32)
        for size in [CGSize(width: 40, height: 27), CGSize(width: 180, height: 27)] {
            let at = SiteControlTip.tile(tile, size: size)
            #expect(tile.contains(at) && tile.maxX - at.x < 8 && tile.maxY - at.y < 8, "its corner is on the tile's")
            #expect(at.y + size.height > tile.maxY, "and it stands above the tile")
        }
        let badge = CGRect(x: 137, y: 197, width: 14, height: 14)
        let size = CGSize(width: 38, height: 27), at = SiteControlTip.badge(badge, size: size)
        #expect(badge.contains(CGPoint(x: at.x, y: at.y + size.height)), "Pin's top left corner is on its badge")
        #expect(at.x > badge.midX && at.y + size.height < badge.midY, "and it hangs below and to the right")
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1815"))
    func theSparksAreHolesInABoostsCircle() {
        let circle = CGRect(x: 0, y: 0, width: 32, height: 32)
        func holes(_ t: Double, flipped: Bool = false) -> Int {
            let path = BoostSparks.circle(circle, at: t, spread: 0.8, flipped: flipped)
            return BoostSparks.sparks.filter { s in
                let dy = (s.y - 9) * 0.8
                // Beside its middle, where a spark that isn't out leaves a speck.
                return !path.contains(CGPoint(x: 16.2 + (s.x - 9) * 0.8, y: 16 + (flipped ? dy : -dy)), using: .evenOdd)
            }.count
        }
        #expect(holes(0) == 0, "none before the burst, the circle is whole")
        #expect(holes(0.8) == 3 && holes(0.8, flipped: true) == 3, "all three are out")
        #expect(holes(2) == 0)
        func elements(_ t: Double) -> Int {
            var n = 0
            BoostSparks.circle(circle, at: t, spread: 0.8, flipped: false).applyWithBlock { _ in n += 1 }
            return n
        }
        #expect(elements(0) == elements(0.8) && elements(0.8) == elements(2))
    }
}
