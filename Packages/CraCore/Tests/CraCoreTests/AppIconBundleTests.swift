import CraCore
import Testing

struct AppIconBundleTests {
    /// GitHub #724: a picked icon on Cra.app (Finder's `Icon\r` file and its com.apple.FinderInfo flag) breaks the
    /// app's signature: `codesign --strict` refuses the attribute, and lsd kept registering the app launch-disabled
    /// with trustd busy. The app never puts an icon on itself, whatever is picked; the Dock tile (applicationIconImage
    /// and the CraDockTile plug-in) shows the pick.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/724")) func theAppNeverPutsAnIconOnItself() {
        #expect(AppIconBundle.change(bundleHasFinderIcon: false) == .none)
    }

    /// GitHub #1393: Settings ▸ Icon changes the Dock's icon and not Cra.app's in Finder, /Applications or
    /// Launchpad, which Arc's does. On purpose (#724): with an icon on the bundle, the app fails its signature check
    /// and macOS can refuse to open it. Whatever is picked, and with nothing on the app yet, nothing goes on it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1393")) func aPickedIconStaysInTheDockAndOffTheApp() {
        #expect(AppIconBundle.change(bundleHasFinderIcon: false) == .none, "nothing is put on Cra.app")
        #expect(AppIconBundle.change(bundleHasFinderIcon: true) == .takeOff, "and one an earlier Cra put there comes off")
    }

    /// GitHub #1662: DockDoor shows Cra's own icon, not the pick. Apps like it read an app's icon from its bundle on
    /// disk (NSRunningApplication.icon, NSWorkspace.icon(forFile:)), and only the Dock tile carries the pick: putting
    /// it on Cra.app, as Arc does, breaks the signature (#724, #1393). So nothing goes on the app for them either.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1662")) func appsThatReadTheBundleSeeCrasOwnIcon() {
        #expect(AppIconBundle.change(bundleHasFinderIcon: false) == .none, "the pick never goes on Cra.app")
        #expect(AppIconBundle.change(bundleHasFinderIcon: true) == .takeOff, "and one an earlier Cra put there comes off")
    }

    /// GitHub #1746: a site's notification shows Cra's own icon, not the pick. macOS draws a notification with the
    /// icon of the app that posts it, read from its bundle; there is no icon of a notification's own to set. The pick
    /// could only get there on Cra.app, which breaks its signature (#724), so notifications keep Cra's icon.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1746")) func notificationsShowCrasOwnIcon() {
        #expect(AppIconBundle.change(bundleHasFinderIcon: false) == .none, "the pick never goes on Cra.app")
        #expect(AppIconBundle.change(bundleHasFinderIcon: true) == .takeOff, "and one an earlier Cra put there comes off")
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

    /// GitHub #884: the icon switches with macOS's light and dark (Icon & widget style Auto, or Dark) when macOS draws
    /// it from an Icon Composer icon with a light and a dark look (AppIconCatalogTests): Segments, the bundle's own, and
    /// since #1399 the picks that are Icon Composer icons too (every composed icon, AppIconComposition), which the app draws
    /// through macOS on 26 and later. The other picks are pictures the Dock draws as given, as Arc's are: Arc 1.174.3's
    /// AppIcon has no dark appearance in its Assets.car.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/884")) func onlyTheBundlesOwnIconSwitchesWithLightAndDark() {
        let composed = AppIconComposition.ids
        for picked in composed + ["candy", "custom"] {
            // A pick on the Auto background is drawn as the icon it stands for, which the app swaps itself.
            let shown = AppIconComposition.shown(picked, systemIsDark: true)
            let switches = AppIconBundle.dockImage(picked: shown, defaultID: "segments", bundleIconStale: false) == nil
                || AppIconBundle.drawsLayered(shown, macOSMajor: 26)
            #expect(switches == composed.contains(picked), "\(picked)")
        }
    }

    /// GitHub #1399: Original sat in the Dock opaque and flat beside Arc's glass icon, since the Dock draws a picture as
    /// given. The picks that are Icon Composer icons are drawn by macOS in the icon style on 26 and later; the rest stay
    /// pictures, and macOS 14 and 15, which can't draw an Icon Composer icon, keep every pick's picture.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func layeredPicksAreDrawnByMacOSInTheIconStyle() {
        for picked in ["original", "midnight", "mono", "violet", "original-sand", "mono-midnight", "violet-silver"] {
            #expect(AppIconBundle.drawsLayered(picked, macOSMajor: 26), "\(picked)")
            #expect(AppIconBundle.drawsLayered(picked, macOSMajor: 27), "\(picked)")
            #expect(!AppIconBundle.drawsLayered(picked, macOSMajor: 15), "\(picked)")
            #expect(!AppIconBundle.drawsLayered(picked, macOSMajor: 14), "\(picked)")
            // Still given to the Dock: only the bundle's own icon is drawn by the Dock itself.
            #expect(AppIconBundle.dockImage(picked: picked, defaultID: "segments", bundleIconStale: false) == picked)
        }
        for picked in ["segments", "candy", "hologram", "neon", "fluted-glass", "schoolbook", "colorful", "canary",
                       "early-birds", "custom"] {
            #expect(!AppIconBundle.drawsLayered(picked, macOSMajor: 27), "\(picked)")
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

    /// GitHub #1399: Settings ▸ Icon's tiles show each icon as the Dock of this macOS draws it in the default style. On
    /// macOS 26 the picks that kept an older picture (a flat Midnight, Mono and Violet) show their glass drawing, like
    /// the tiles beside them; macOS 14 and 15 show the picture the Dock gets there. Ready-made icons are pictures anyway.
    /// The plug-in never asks macOS to draw a layered pick (an empty tile in the Dock's plug-in host): it shows the
    /// drawing Cra kept of this pick, and otherwise a picture.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func thePlugInShowsAKeptDrawingOrAPicture() {
        #expect(AppIconBundle.plugInShowsKeptDrawing(picked: "midnight", keptID: "midnight"))
        #expect(!AppIconBundle.plugInShowsKeptDrawing(picked: "midnight", keptID: "mono-coral"))
        #expect(!AppIconBundle.plugInShowsKeptDrawing(picked: "midnight", keptID: nil))
        #expect(!AppIconBundle.plugInShowsKeptDrawing(picked: "candy", keptID: "candy"))
        #expect(AppIconBundle.plugInPictureNames(for: "midnight", macOSMajor: 26) == ["midnight-glass", "midnight"])
        #expect(AppIconBundle.plugInPictureNames(for: "mono-coral", macOSMajor: 27) == ["mono-coral-glass", "mono-coral"])
        #expect(AppIconBundle.plugInPictureNames(for: "midnight", macOSMajor: 15) == ["midnight"])
    }

    /// An Auto pick has no picture or bundle of its own, so the plug-in showed Segments for Mono on Auto once Cra had
    /// quit on macOS 14 and 15, where nothing is kept for it. It shows the icon the pick stands for in the Mac's
    /// appearance, and leaves Segments on sand, Cra.app's own icon, to the Dock.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func thePlugInShowsAnAutoPickAsTheIconItStandsFor() {
        #expect(AppIconBundle.plugInIcon(picked: "mono-auto", defaultID: "segments", systemIsDark: false) == "mono-sand")
        #expect(AppIconBundle.plugInIcon(picked: "mono-auto", defaultID: "segments", systemIsDark: true) == "mono-midnight")
        #expect(AppIconBundle.plugInIcon(picked: "segments-auto", defaultID: "segments", systemIsDark: false) == nil)
        #expect(AppIconBundle.plugInIcon(picked: "segments-auto", defaultID: "segments", systemIsDark: true) == "midnight")
        #expect(AppIconBundle.plugInIcon(picked: "segments", defaultID: "segments", systemIsDark: true) == nil)
        #expect(AppIconBundle.plugInIcon(picked: "violet-forest", defaultID: "segments", systemIsDark: true) == "violet-forest")
        #expect(AppIconBundle.plugInIcon(picked: "candy", defaultID: "segments", systemIsDark: false) == "candy")
        // The drawing Cra kept is named by the icon shown, so the one from Dark isn't shown for the pick in Light.
        #expect(AppIconBundle.plugInShowsKeptDrawing(picked: "mono-sand", keptID: "mono-sand"))
        #expect(!AppIconBundle.plugInShowsKeptDrawing(picked: "mono-sand", keptID: "mono-midnight"))
    }

    /// CraDockTile doesn't link CraCore, so it takes an Auto pick's id apart itself (CraDockTilePlugIn.shown):
    /// "<mark>-auto" is "<mark>-sand" or "<mark>-midnight", and Segments is "segments" or "midnight". If this fails, the
    /// ids or what Auto stands for changed, and the plug-in has to change with them.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func anAutoPicksIconCanBeReadFromItsID() {
        for mark in AppIconComposition.marks.map(\.id) {
            for dark in [false, true] {
                let fromID = mark == "segments" ? (dark ? "midnight" : "segments") : "\(mark)-\(dark ? "midnight" : "sand")"
                #expect(AppIconComposition.shown("\(mark)-auto", systemIsDark: dark) == fromID)
            }
        }
        #expect(AppIconComposition.ids.filter { $0.hasSuffix("-auto") }.count == AppIconComposition.marks.count)
    }

    /// A pick that isn't remembered (cra://debug?appIcon=, a test copy on another data folder) wrote the drawing's id
    /// and path to the defaults the installed Cra's plug-in reads. Only a remembered pick is recorded there; a drawing
    /// that replaced the recorded file is no longer the recorded pick's.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func onlyARememberedPicksDrawingIsRecordedForThePlugIn() {
        #expect(AppIconBundle.keptDrawingRecord(remembered: true, recordedPath: nil, path: "/data/AppIconDrawn.png") == .write)
        #expect(AppIconBundle.keptDrawingRecord(remembered: true, recordedPath: "/other/AppIconDrawn.png", path: "/data/AppIconDrawn.png") == .write)
        #expect(AppIconBundle.keptDrawingRecord(remembered: false, recordedPath: nil, path: "/tmp/test/AppIconDrawn.png") == .leave)
        #expect(AppIconBundle.keptDrawingRecord(remembered: false, recordedPath: "/data/AppIconDrawn.png", path: "/tmp/test/AppIconDrawn.png") == .leave)
        #expect(AppIconBundle.keptDrawingRecord(remembered: false, recordedPath: "/data/AppIconDrawn.png", path: "/data/AppIconDrawn.png") == .forget)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func aTileShowsTheIconAsThisMacOSDrawsIt() {
        for id in ["original", "midnight", "mono", "violet"] {
            #expect(AppIconBundle.tilePictureName(for: id, defaultID: "segments", macOSMajor: 26) == "\(id)-glass")
            #expect(AppIconBundle.tilePictureName(for: id, defaultID: "segments", macOSMajor: 15) == id)
        }
        #expect(AppIconBundle.tilePictureName(for: "segments", defaultID: "segments", macOSMajor: 26) == "segments-glass")
        #expect(AppIconBundle.tilePictureName(for: "segments", defaultID: "segments", macOSMajor: 15) == "segments")
        for id in ["mono-midnight", "original-sand", "candy", "custom"] {
            #expect(AppIconBundle.tilePictureName(for: id, defaultID: "segments", macOSMajor: 26) == id)
        }
    }

    /// GitHub #1399: every composed icon but Segments ships as a bundle of its own, derived from the composition so a
    /// new mark or background can't be left without one.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1399")) func everyComposedIconButSegmentsShipsLayered() {
        #expect(AppIconBundle.layeredIDs.count == 31)
        #expect(AppIconBundle.layeredIDs == AppIconComposition.ids.filter { $0 != "segments" && !$0.hasSuffix("-auto") })
        #expect(AppIconBundle.layeredIDs.starts(with: ["segments-silver", "midnight", "segments-blue"]))
    }
}
