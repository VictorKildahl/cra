import CoreGraphics
import CraCore
import Testing

/// The bar's colour where no status band shows (an iPhone on its side, the iPhone Duo).
struct MobilePageColorTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1231")) func whereABandShowsTheDeclaredColourDecides() {
        // A portrait iPhone: the band paints the declared colour, so the bar follows it.
        #expect(MobilePageColor.fill(safeTop: 62, declared: "#FFFFFF", shown: "#212529") == "#FFFFFF")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1231")) func withNoBandThePageShownUnderTheBarDecides() {
        // A dark site that declares white: the closed Duo and a sideways iPhone had a white bar.
        let fill = MobilePageColor.fill(safeTop: 0, declared: "#FFFFFF", shown: "#212529")
        #expect(fill == "#212529")
        #expect(MobileStatusBand.lightContent(fill: fill!), "white time and a dark bar")
        #expect(!MobileBottomBar.pageIsLight(statusBarFill: fill, darkMode: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1231")) func withNothingOpaqueShownTheDeclaredColourStands() {
        #expect(MobilePageColor.fill(safeTop: 0, declared: "#FFFFFF", shown: nil) == "#FFFFFF")
        #expect(MobilePageColor.fill(safeTop: 0, declared: nil, shown: nil) == nil)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1231")) func readerOverThePageDecidesWhileItIsUp() {
        // A light article under dark Reader, with no band: Reader's dark.
        #expect(MobilePageColor.fill(safeTop: 0, declared: "#FFFFFF", shown: "#FFFFFF", over: "#1C1C1E") == "#1C1C1E")
        // Where a band shows, the band's colour still decides, as before.
        #expect(MobilePageColor.fill(safeTop: 62, declared: "#FFFFFF", shown: "#FFFFFF", over: "#1C1C1E") == "#FFFFFF")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1231")) func onlyScreensWithoutABandReadThePage() {
        #expect(MobilePageColor.readsShownColours(safeTop: 0))
        #expect(!MobilePageColor.readsShownColours(safeTop: 59))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1231")) func theBarsColourIsReadWhereTheBarStands() {
        let size = CGSize(width: 466, height: 678)
        // Along the bottom: the middle of the bottom edge.
        #expect(MobilePageColor.barReadPoint(at: nil, in: size) == (0.5, 1))
        // The closed Duo's dock in the bottom right corner: its middle.
        let dock = MobilePageColor.barReadPoint(at: CGPoint(x: 424, y: 560), in: size)
        #expect(abs(dock.x - 0.91) < 0.01 && abs(dock.y - 0.826) < 0.01)
        // Off the view, kept on it.
        #expect(MobilePageColor.barReadPoint(at: CGPoint(x: 500, y: -10), in: size) == (1, 0))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1231")) func cssColoursBecomeHex() {
        #expect(MobilePageColor.hex(css: "rgb(33, 37, 41)") == "#212529")
        #expect(MobilePageColor.hex(css: "rgba(255, 255, 255, 0.9)") == "#FFFFFF")
        #expect(MobilePageColor.hex(css: "rgb(33 37 41 / 80%)") == "#212529")
        #expect(MobilePageColor.hex(css: "rgba(0, 0, 0, 0)") == nil, "transparent")
        #expect(MobilePageColor.hex(css: "rgba(0, 0, 0, 0.2)") == nil, "too see-through to decide")
        #expect(MobilePageColor.hex(css: "transparent") == nil)
        #expect(MobilePageColor.hex(css: "color(srgb 1 1 1)") == nil)
    }
}
