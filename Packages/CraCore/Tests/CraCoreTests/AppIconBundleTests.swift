import CraCore
import Testing

struct AppIconBundleTests {
    @Test func retiredIconIDsResolveToTheirReplacements() {
        #expect(AppIconBundle.currentID(for: "midnight") == "segments")
        #expect(AppIconBundle.currentID(for: "violet") == "colorful")
        for id in ["segments", "colorful", "mono", "custom", "unknown"] {
            #expect(AppIconBundle.currentID(for: id) == id)
        }
    }

    @Test func clearAndTintedBackingsMatchTheDockReferences() {
        func check(tinted: Bool, dark: Bool, native: SIMD3<Float>, dock: SIMD3<Float>, expected: SIMD3<Float>) {
            let backing = AppIconBundle.dockBacking(native, tinted: tinted, dark: dark)
            let shown = backing.premultiplied + dock * (1 - backing.opacity)
            for channel in 0..<3 {
                #expect(abs(shown[channel] - expected[channel]) <= 2, "Dock color \(shown) for \(native), expected \(expected)")
            }
        }
        // Native 512 px samples and Apple Dock references. The backdrop is inferred from the old rendered tile.
        check(tinted: false, dark: true, native: [43, 43, 43], dock: [37, 37, 37], expected: [22, 22, 22])
        check(tinted: false, dark: false, native: [125, 125, 125], dock: [38, 38, 38], expected: [93, 93, 93])
        check(tinted: true, dark: true, native: [43, 31, 31], dock: [23, 33, 33], expected: [33, 25, 31])
        check(tinted: true, dark: false, native: [255, 69, 83], dock: [0, 72, 50], expected: [125, 0, 0])
        check(tinted: true, dark: false, native: [69, 83, 255], dock: [72, 50, 0], expected: [0, 0, 125])
        check(tinted: true, dark: true, native: [31, 31, 43], dock: [33, 33, 23], expected: [25, 31, 33])
        check(tinted: true, dark: false, native: [100, 100, 100], dock: [30, 30, 30], expected: [75, 75, 75])
    }

    /// GitHub #724: a picked icon on Cra.app (Finder's `Icon\r` file and its com.apple.FinderInfo flag) breaks the
    /// app's signature: `codesign --strict` refuses the attribute, and lsd kept registering the app launch-disabled
    /// with trustd busy. The app never puts an icon on itself, whatever is picked; the Dock tile (applicationIconImage
    /// and the CraDockTile plug-in) shows the pick.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/724")) func theAppNeverPutsAnIconOnItself() {
        #expect(AppIconBundle.change(bundleHasFinderIcon: false) == .none)
    }

    /// One that 0.1.54 or 0.1.55 put there comes off at the next launch or pick, so the signature holds again.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/724")) func anIconAnEarlierCraPutOnTheAppComesOff() {
        #expect(AppIconBundle.change(bundleHasFinderIcon: true) == .takeOff)
    }

    /// `codesign --strict` refuses a com.apple.FinderInfo attribute on the bundle whatever it holds, and the
    /// `Icon\r` file is outside the sealed Contents: either counts as an icon on the app.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/724")) func anythingOfAFinderIconCounts() {
        #expect(!AppIconBundle.hasFinderIcon(finderInfo: nil, iconFile: false))
        #expect(AppIconBundle.hasFinderIcon(finderInfo: [UInt8](repeating: 0, count: 32), iconFile: false))
        #expect(AppIconBundle.hasFinderIcon(finderInfo: nil, iconFile: true))
    }

    /// Finder's custom icon flag (kHasCustomIcon, 0x0400) is in the finder flags, bytes 8-9 of the
    /// com.apple.FinderInfo attribute, big-endian.
    @Test func findersCustomIconFlag() {
        var info = [UInt8](repeating: 0, count: 32)
        #expect(!AppIconBundle.hasCustomIcon(finderInfo: info))
        info[8] = 0x04
        #expect(AppIconBundle.hasCustomIcon(finderInfo: info))
        info[8] = 0x00
        info[9] = 0x04
        #expect(!AppIconBundle.hasCustomIcon(finderInfo: info))
        #expect(!AppIconBundle.hasCustomIcon(finderInfo: []))
        #expect(!AppIconBundle.hasCustomIcon(finderInfo: [0, 0, 0, 0, 0, 0, 0, 0, 0x04]))
    }

    /// GitHub #739: Segments, the bundle's own icon, is left to the Dock, which draws it in the icon style picked in
    /// System Settings ▸ Appearance (Default, Dark, Clear, Tinted), as it does every app's. A picture the app hands
    /// the Dock is drawn as it is, so from 0.1.55, which gave the Dock Segments' picture, Cra's icon stayed light in
    /// a dark Dock. A pick is still given to the Dock: it isn't the bundle's icon, so only the app can show it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/739")) func segmentsIsLeftToTheDockSoItFollowsTheIconStyle() {
        #expect(AppIconBundle.dockImage(picked: "segments", defaultID: "segments", bundleIconStale: false) == nil)
        #expect(AppIconBundle.dockImage(picked: "original", defaultID: "segments", bundleIconStale: false) == "original")
        #expect(AppIconBundle.dockImage(picked: "custom", defaultID: "segments", bundleIconStale: false) == "custom")
    }

    /// macOS draws the primary icon itself. For a native alternate Cra refreshes the image it gives the Dock
    /// when the system appearance changes (AppIconResourcesTests).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/884")) func onlyThePrimaryIconIsDrawnByTheDockItself() {
        for picked in ["segments", "canary", "early-birds", "custom"] {
            let drawnByDock = AppIconBundle.dockImage(picked: picked, defaultID: "segments", bundleIconStale: false) == nil
            #expect(drawnByDock == (picked == "segments"), "\(picked)")
        }
    }

    /// The one case the Dock is given Segments' picture: this launch found a Finder icon an earlier Cra put on
    /// Cra.app (0.1.54, 0.1.55; #724). The Dock's cache of the bundle's icon can then still be the icon picked
    /// before, so Segments picked after Original kept Original (Victor, 23 Nov 2026), until the next launch.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/739")) func segmentsIsGivenToTheDockWhileItsCacheMayBeStale() {
        #expect(AppIconBundle.dockImage(picked: "segments", defaultID: "segments", bundleIconStale: true) == "segments")
        #expect(AppIconBundle.dockImage(picked: "original", defaultID: "segments", bundleIconStale: true) == "original")
    }

    /// Setting applicationIconImage, even to nil, hands the Dock a picture of the bundle's icon, drawn outside the
    /// icon style: a launch with Segments never touches it, and picking Segments after a pick takes the pick back.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/739")) func aLaunchWithSegmentsLeavesTheApplicationIconAlone() {
        #expect(!AppIconBundle.setsApplicationIcon(giving: false, gaveBefore: false))
        #expect(AppIconBundle.setsApplicationIcon(giving: true, gaveBefore: false))
        #expect(AppIconBundle.setsApplicationIcon(giving: false, gaveBefore: true))
    }

    /// Settings ▸ Icon's Segments tile is the icon the Dock shows: on macOS 26 the Dock draws the Icon Composer icon
    /// (the glass Segments, #739), so the tile is its picture; on macOS 14 and 15 AppIcon.icns, the sticker. 3225cbae
    /// changed the Dock's and left the tile the sticker (giladgd on #690). The other icons are the same everywhere.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/865")) func theSegmentsTileIsTheIconTheDockShows() {
        #expect(AppIconBundle.previewName(for: "segments", defaultID: "segments", macOSMajor: 26) == "segments-glass")
        #expect(AppIconBundle.previewName(for: "segments", defaultID: "segments", macOSMajor: 27) == "segments-glass")
        #expect(AppIconBundle.previewName(for: "segments", defaultID: "segments", macOSMajor: 15) == "segments")
        #expect(AppIconBundle.previewName(for: "segments", defaultID: "segments", macOSMajor: 14) == "segments")
        #expect(AppIconBundle.previewName(for: "original", defaultID: "segments", macOSMajor: 26) == "original")
    }
}
