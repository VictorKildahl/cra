import CraCore
import Testing

/// GitHub #1399: Original ships as an Icon Composer bundle, so macOS 26 and later draw it in the icon style (glass
/// included) where a flat picture stayed opaque in the Dock. Since PR #1410 (Victor, 9 Dec 2026) so does every mark on a
/// background Settings ▸ Icon composes; Segments, Arc's ready-made set and your own icon stay pictures.
struct AppIconLayeredTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func originalIsDrawnByMacOSFrom26() {
        for id in ["original", "midnight", "mono", "violet"] {
            #expect(AppIconBundle.layeredIDs.contains(id), "\(id)")
        }
        #expect(AppIconBundle.drawsLayered("original", macOSMajor: 26))
        #expect(AppIconBundle.drawsLayered("original", macOSMajor: 27))
    }

    /// macOS 14 and 15 can't draw an Icon Composer icon: Original keeps its picture there.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func macOS14And15KeepOriginalsPicture() {
        #expect(!AppIconBundle.drawsLayered("original", macOSMajor: 15))
        #expect(!AppIconBundle.drawsLayered("original", macOSMajor: 14))
        #expect(AppIconBundle.previewName(for: "original", defaultID: "segments", macOSMajor: 15) == "original")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func theOtherPicksStayPictures() {
        for id in ["segments", "candy", "hologram", "neon", "fluted-glass", "schoolbook",
                   "colorful", "canary", "early-birds", "custom"] {
            #expect(!AppIconBundle.drawsLayered(id, macOSMajor: 27), "\(id)")
        }
    }

    /// Original is still a picture the app hands the Dock (the Dock only draws the bundle's own icon by itself), so
    /// #884's rule that only Segments follows light and dark through the bundle holds.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func originalIsStillGivenToTheDock() {
        #expect(AppIconBundle.dockImage(picked: "original", defaultID: "segments", bundleIconStale: false) == "original")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func onlyARememberedPicksDrawingIsNamedInTheDefaults() {
        #expect(AppIconBundle.keptDrawingRecord(remembered: true, recordedPath: nil, path: "/a.png") == .write)
        #expect(AppIconBundle.keptDrawingRecord(remembered: false, recordedPath: "/a.png", path: "/a.png") == .forget)
        #expect(AppIconBundle.keptDrawingRecord(remembered: false, recordedPath: "/b.png", path: "/a.png") == .leave)
        #expect(AppIconBundle.keptDrawingRecord(remembered: false, recordedPath: nil, path: "/a.png") == .leave)
    }

    /// A pick in Settings after a launch with -appIcon is remembered, so its drawing is named for the plug-in and the
    /// Dock keeps it after quit; a pick that isn't remembered after an ordinary launch is not.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func theLastPickDecidesWhetherItIsRemembered() {
        #expect(AppIconBundle.pickIsRemembered(launchedWithArgument: false, lastPickRemembered: nil))
        #expect(!AppIconBundle.pickIsRemembered(launchedWithArgument: true, lastPickRemembered: nil))
        #expect(AppIconBundle.pickIsRemembered(launchedWithArgument: true, lastPickRemembered: true))
        #expect(!AppIconBundle.pickIsRemembered(launchedWithArgument: false, lastPickRemembered: false))
    }
}
