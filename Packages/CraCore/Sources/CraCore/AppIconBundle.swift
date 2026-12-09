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

    /// The layered picks with a committed picture (resources/app-icons/<id>.png): what the Dock shows on macOS 14 and
    /// 15, and for Midnight, Mono and Violet a flat drawing from before they were Icon Composer icons. The build draws
    /// each as macOS 26 shows it beside it, <id>-glass.png (scripts/compile-layered-app-icons.sh).
    public static let picturedBeforeLayered = ["original", "midnight", "mono", "violet"]

    /// The picture Settings ▸ Icon's tiles show for an icon, in the default icon style whatever style is picked: the
    /// icon as the Dock of this macOS draws it. On macOS 26 that is the glass drawing for every layered pick, so a row
    /// of backgrounds doesn't mix a flat Mono in among glass tiles (GitHub #1399); elsewhere it is previewName's.
    public static func tilePictureName(for id: String, defaultID: String, macOSMajor: Int) -> String {
        macOSMajor >= 26 && picturedBeforeLayered.contains(id)
            ? "\(id)-glass" : previewName(for: id, defaultID: defaultID, macOSMajor: macOSMajor)
    }

    /// The Dock tile plug-in shows the pick while Cra isn't running, and can't have macOS draw a layered pick: in the
    /// Dock's plug-in host NSWorkspace draws nothing for the pick's bundle, an empty black tile (GitHub #1399). So it
    /// shows the drawing Cra kept when it last gave the Dock this icon, in the icon style of then. `picked` is the icon
    /// shown (plugInIcon), which is what the drawing is kept under: an Auto pick's drawing from Dark isn't its icon in
    /// Light.
    public static func plugInShowsKeptDrawing(picked: String, keptID: String?) -> Bool {
        keptID == picked && layeredIDs.contains(picked)
    }

    /// The icon the plug-in shows for the pick in Cra's defaults, nil to leave the tile to the Dock (dockImage). An Auto
    /// pick has no picture or bundle under its own id, so the plug-in shows the icon it stands for in the Mac's
    /// appearance. That matters most on macOS 14 and 15, where Cra keeps no drawing and the plug-in looked for
    /// "mono-auto.png", found nothing and showed Segments. CraDockTile doesn't link CraCore and gets the same answer
    /// from the id (CraDockTilePlugIn.shown).
    public static func plugInIcon(picked: String, defaultID: String, systemIsDark: Bool) -> String? {
        let shown = AppIconComposition.shown(picked, systemIsDark: systemIsDark)
        return shown == defaultID ? nil : shown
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

    /// Without a kept drawing, the pictures in app-icons the plug-in shows, the first there is: on macOS 26 the build's
    /// drawing of the pick as macOS shows it, where a flat picture from before has the plain name.
    public static func plugInPictureNames(for id: String, macOSMajor: Int) -> [String] {
        macOSMajor >= 26 ? ["\(id)-glass", id] : [id]
    }

    /// The picks that ship as an Icon Composer bundle of their own, Contents/Resources/app-icons/<id>.prefPane: every
    /// composed icon (AppIconComposition) but Segments, which is Cra.app's own icon and needs none, and those on the
    /// Auto background, which show as the icon on sand or on midnight. They are generated
    /// by scripts/make-layered-app-icons.py from the two hand-made icons, resources/AppIcon.icon and
    /// resources/AppIcon-Original.icon. GitHub #1399.
    public static let layeredIDs = AppIconComposition.ids.filter {
        $0 != "segments" && AppIconComposition.halves(of: $0) == nil
    }

    /// The extension of the bundle each layered pick ships in, Contents/Resources/app-icons/<id>.prefPane: its catalog
    /// and an Info.plist naming it, nothing else (scripts/compile-layered-app-icons.sh). macOS reads the icon of a
    /// .prefPane from its catalog without an executable; a .bundle gets a generic one.
    public static let layeredBundleExtension = "prefPane"

    /// Whether the Dock is given `picked` as macOS draws its bundle's icon (NSWorkspace.icon(forFile:)), in the icon
    /// style picked in System Settings ▸ Appearance (Default, Dark, Clear, Tinted), glass included, and drawn again when
    /// that style changes, rather than its picture (resources/app-icons/<id>.png). A picture is drawn as it is, so
    /// Original sat in the Dock opaque and flat next to Arc's glass icon (GitHub #1399). macOS 14 and 15 can't draw an
    /// Icon Composer icon and keep the pictures. Still a picture the app hands the Dock (dockImage): the Dock draws only
    /// the bundle's own icon itself.
    public static func drawsLayered(_ picked: String, macOSMajor: Int) -> Bool {
        macOSMajor >= 26 && layeredIDs.contains(picked)
    }
}
