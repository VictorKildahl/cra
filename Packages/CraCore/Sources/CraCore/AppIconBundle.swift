import Foundation

/// Cra.app itself never carries the picked app icon (GitHub #724). 0.1.54 and 0.1.55 put it there as Finder's
/// custom icon (an `Icon\r` file and a flag in com.apple.FinderInfo), as Arc's AppIconApplier does, so Finder and
/// /Applications showed it. That attribute on the bundle breaks the app's signature: `codesign --strict` refuses
/// it, and lsd kept registering the app launch-disabled while trustd checked it over and over. The pick shows in
/// the Dock (applicationIconImage, and the CraDockTile plug-in after Cra quits), which needs no change to the app.
public enum AppIconBundle {
    public enum Change: Equatable, Sendable {
        /// Take Finder's custom icon off: the app's signature holds again.
        case takeOff
        /// Leave the bundle alone.
        case none
    }

    /// What the app does to its bundle, at launch or at a pick: it writes to it only to take off a Finder icon an
    /// earlier Cra put there (an `Icon\r` file, or a com.apple.FinderInfo attribute, which `codesign --strict`
    /// refuses whatever it holds), whatever icon is picked.
    public static func change(bundleHasFinderIcon: Bool) -> Change {
        bundleHasFinderIcon ? .takeOff : .none
    }

    /// Whether the bundle has anything of a Finder custom icon on it: the com.apple.FinderInfo attribute (nil when
    /// it's absent) or the `Icon\r` file.
    public static func hasFinderIcon(finderInfo: [UInt8]?, iconFile: Bool) -> Bool {
        finderInfo != nil || iconFile
    }

    /// Finder's custom icon flag (kHasCustomIcon, 0x0400) in a com.apple.FinderInfo value: the finder
    /// flags are bytes 8-9, big-endian.
    public static func hasCustomIcon(finderInfo: [UInt8]) -> Bool {
        finderInfo.count >= 10 && (UInt16(finderInfo[8]) << 8 | UInt16(finderInfo[9])) & 0x0400 != 0
    }

    /// The picture the Dock tile is given for `picked` (the running app's applicationIconImage, Chromium's download
    /// badge view and the Dock tile plug-in), nil to leave the tile to the Dock. A pick is always given: only the app
    /// can show it. Segments, the bundle's own icon, is left to the Dock, which draws it in the icon style picked in
    /// System Settings ▸ Appearance (Dark, Clear, Tinted) as it does every app's; a picture the app hands over is
    /// drawn as it is, so 0.1.55's light Segments sat in a dark Dock (GitHub #739). Only when this launch found a
    /// Finder icon an earlier Cra put on Cra.app (0.1.54, 0.1.55; #724) is Segments given too: the Dock's cache of
    /// the bundle's icon can then still be the icon picked before, so Segments picked after Original kept Original
    /// (Victor, 23 Nov 2026).
    public static func dockImage(picked: String, defaultID: String, bundleIconStale: Bool) -> String? {
        picked != defaultID || bundleIconStale ? picked : nil
    }

    /// Whether the app sets NSApp.applicationIconImage at all: only to give the Dock a picture, or to take back one
    /// it gave. Setting it, even to nil, makes AppKit hand the Dock a picture of the bundle's icon, which the Dock
    /// draws as it is, outside the system's icon style (GitHub #739); a launch with Segments leaves it alone.
    public static func setsApplicationIcon(giving: Bool, gaveBefore: Bool) -> Bool {
        giving || gaveBefore
    }

    /// The picture (resources/app-icons/<name>.png) Settings ▸ Icon shows for an icon: the icon the Dock shows. Segments
    /// is the bundle's own icon, which macOS 26 draws from the Icon Composer icon (the glass Segments, GitHub #739) and
    /// macOS 14 and 15 from AppIcon.icns (the sticker), so its tile follows the system; the others are pictures the app
    /// hands the Dock, the same everywhere (#865).
    public static func previewName(for id: String, defaultID: String, macOSMajor: Int) -> String {
        id == defaultID && macOSMajor >= 26 ? "segments-glass" : id
    }

    /// The picks that ship as an Icon Composer bundle of their own, Contents/Resources/app-icons/<id>.prefPane, besides
    /// Cra.app's own icon: Original, from resources/AppIcon-Original.icon (scripts/compile-original-app-icon.sh).
    /// The rest are flat pictures. GitHub #1399.
    ///
    /// The Dock tile plug-in doesn't link CraCore and names "original" itself (CraDockTilePlugIn.layeredImage); if these ids
    /// change, AppIconLayeredTests.originalIsDrawnByMacOSFrom26 fails and the plug-in has to change with them.
    public static let layeredIDs = ["original"]

    /// The extension of the bundle a layered pick ships in: its catalog and an Info.plist naming it, nothing else.
    /// macOS reads the icon of a .prefPane from its catalog without an executable; a .bundle gets a generic one.
    public static let layeredBundleExtension = "prefPane"

    /// Whether the Dock is given `picked` as macOS draws its bundle's icon (NSWorkspace.icon(forFile:)), in the icon
    /// style picked in System Settings ▸ Appearance (Default, Dark, Clear, Tinted), glass included, rather than its
    /// picture (resources/app-icons/<id>.png), which the Dock draws as it is: Original sat in the Dock opaque and flat
    /// (GitHub #1399). macOS 14 and 15 can't draw an Icon Composer icon and keep the picture. It is still a picture the
    /// app hands the Dock (dockImage, and #884 stays true): the Dock only draws the bundle's own icon by itself.
    public static func drawsLayered(_ picked: String, macOSMajor: Int) -> Bool {
        macOSMajor >= 26 && layeredIDs.contains(picked)
    }

    /// Whether the pick on the Dock is the one in Cra's defaults. A launch given -appIcon shows a pick that isn't, until
    /// Settings ▸ Icon picks one; and cra://debug?appIcon= shows one that isn't after a launch that had the saved pick.
    /// So the last pick decides, and the launch only until there is one.
    public static func pickIsRemembered(launchedWithArgument: Bool, lastPickRemembered: Bool?) -> Bool {
        lastPickRemembered ?? !launchedWithArgument
    }

    public enum KeptDrawingRecord: Equatable, Sendable {
        /// Name the drawing and its file in Cra's defaults, for the plug-in.
        case write
        /// The file the defaults name holds this launch's drawing: take the name off it.
        case forget
        case leave
    }

    /// What happens to Cra's defaults when Cra has just kept a drawing in its data folder. The plug-in reads those
    /// defaults, and a test copy shares them with the installed Cra, so only a remembered pick is recorded. A pick that
    /// isn't (cra://debug?appIcon=, a launch with -appIcon) would point the installed Cra's plug-in at a drawing in a
    /// folder that may be gone by the time that Cra quits.
    public static func keptDrawingRecord(remembered: Bool, recordedPath: String?, path: String) -> KeptDrawingRecord {
        if remembered { return .write }
        return recordedPath == path ? .forget : .leave
    }
}
