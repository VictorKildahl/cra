import AppKit
import Security
import Observation
import UniformTypeIdentifiers

/// The app icon picked in Settings ▸ Icon: a mark on a background (AppIconComposition; Segments on
/// Sand is the bundle's own), one of the ready-made pictures in resources/app-icons, or an image of
/// the user's own. Arc does the same
/// (AppIconClient + a Dock tile plug-in): the running app swaps
/// `NSApp.applicationIconImage`, and CraDockTile keeps the choice in the Dock after Cra
/// quits. The plug-in runs in the Dock's process, so the choice lives in Cra's defaults
/// (which it reads) rather than settings.json under the data folder (which it can't find).
@MainActor
@Observable
final class AppIconManager {
    private(set) var selectedID: String

    /// The user's own icon, kept even while a preset is selected.
    private(set) var customImage: NSImage?

    private init() {
        let stored = UserDefaults.standard.string(forKey: Keys.selected) ?? Self.defaultID
        let custom = FileManager.default.fileExists(atPath: Self.customURL.path) ? NSImage(contentsOf: Self.customURL) : nil
        let known = Self.isPreset(stored) || (stored == Self.customID && custom != nil)
        selectedID = known ? stored : Self.defaultID
        customImage = custom
        launchedWithArgument = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)[Keys.selected] != nil
    }

    /// The picked icon as the Dock tile gets it, nil while the Dock draws the bundle's own (Segments, in the
    /// system's icon style; AppIconBundle.dockImage). Chromium's download view draws it too (ChromiumDockTile).
    @ObservationIgnored private(set) var dockImage: NSImage?

    /// This launch found a Finder icon an earlier Cra put on Cra.app (#724), so the Dock's cache of the bundle's
    /// icon may still be that pick: Segments is given to the Dock until Cra quits (AppIconBundle.dockImage).
    @ObservationIgnored private var bundleIconStale = false

    /// The app has given the Dock a picture (applicationIconImage) that it hasn't taken back.
    @ObservationIgnored private var gaveDockImage = false

    /// How often applicationIconImage was set this launch, for cra://debug?dockTile (sets=, #739).
    @ObservationIgnored private var applicationIconSets = 0

    /// The Dock was given the pick as macOS draws it in the icon style, not its picture (#1399), for
    /// cra://debug?dockTileArt.
    @ObservationIgnored private var dockImageDrawnByMacOS = false

    /// Whether the drawing the plug-in shows after Cra quits is the pick as it is drawn now, and what was done to the
    /// defaults for it, for cra://debug?dockTileKept.
    @ObservationIgnored private var keptDrawing = false
    @ObservationIgnored private var keptDrawingRecord: AppIconBundle.KeptDrawingRecord?

    /// Whether the pick is the one in Cra's defaults, which the plug-in reads: not one a launch was given as an
    /// argument (-appIcon, as the scenarios pass it), and not one picked since without being remembered.
    private var remembered: Bool {
        AppIconBundle.pickIsRemembered(launchedWithArgument: launchedWithArgument, lastPickRemembered: lastPickRemembered)
    }
    @ObservationIgnored private let launchedWithArgument: Bool
    @ObservationIgnored private var lastPickRemembered: Bool?

    /// Counts the drawings handed to drawingQueue, so one that is saved after a later pick doesn't report as the
    /// current pick's.
    @ObservationIgnored private var drawingsKept = 0

    /// Counts the icon style changes (System Settings > Appearance), so Settings > Icon draws a layered pick again:
    /// image(for:) reads it.
    private var iconStyleChanges = 0

    /// The icons image(for:) has drawn or read, until the icon style changes: Settings ▸ Icon shows ten at once and
    /// asks again at every pick, and a layered one is a 512 px drawing by macOS each time.
    @ObservationIgnored private var images: [String: NSImage] = [:]

    /// The pictures picture(for:) has read; they ship with the app and don't change.
    @ObservationIgnored private var pictures: [String: NSImage] = [:]
    /// cra://debug?appIconSystemDark=1|0: macOS's Light or Dark as an Auto pick sees it, for a scenario.
    @ObservationIgnored var systemDarkForTest: Bool?

    @ObservationIgnored private var iconStyleObserver: IconStyleObserver?
}

extension AppIconManager {
    static let shared = AppIconManager()

    struct Option: Identifiable, Equatable {
        let id: String
        private let englishName: String

        /// In Cra's language; `readyMade` holds the English.
        var name: String { L10n.lookup(englishName) }

        init(id: String, name: String) {
            self.id = id
            englishName = name
        }
    }

    static let defaultID = "segments"

    static let customID = "custom"

    /// The pictures that aren't a mark on a background: Arc's own icon set in Arc's order (its AppIcon cases candy,
    /// hologram, neon, flutedGlass, schoolbook, colorful, and the canary and Early Birds channel icons), redrawn around
    /// Cra's C by Provok (github.com/mat-up/cra-icons, MIT; sources in brand/arc-icons). Arc's Original is a composed
    /// icon now, Gilad's C on Silver (resources/AppIcon-Original.icon, PR #935), as Midnight, Mono and Violet are.
    /// Then Cra's own scenes, Arcade and Landscape (#2511).
    static let readyMade = [
        Option(id: "candy", name: L10n.key("Candy")),
        Option(id: "hologram", name: L10n.key("Hologram")),
        Option(id: "neon", name: L10n.key("Neon")),
        Option(id: "fluted-glass", name: L10n.key("Fluted Glass")),
        Option(id: "schoolbook", name: L10n.key("Schoolbook")),
        Option(id: "colorful", name: L10n.key("Colorful")),
        Option(id: "canary", name: L10n.key("Canary")),
        Option(id: "early-birds", name: L10n.key("Early Birds")),
        Option(id: "arcade", name: L10n.key("Arcade")),
        Option(id: "landscape", name: L10n.key("Landscape")),
    ]

    /// Every mark on every background (AppIconComposition, #1399), whose ids include the five that shipped before,
    /// so a stored Midnight, Mono or Violet is still known; then the ready-made pictures.
    static func isPreset(_ id: String) -> Bool {
        AppIconComposition.ids.contains(id) || readyMade.contains { $0.id == id }
    }

    /// What Settings ▸ Icon calls an icon, nil for an id it doesn't know.
    static func name(of id: String) -> String? {
        if id == customID { return L10n.tr("Your own icon") }
        return AppIconComposition.name(of: id) ?? readyMade.first { $0.id == id }?.name
    }

    // Shared with Sources/CraDockTile.
    private enum Keys {
        static let selected = "appIcon"
        static let customPath = "appIconCustomPath"
        static let drawnID = "appIconDrawnID"
        static let drawnPath = "appIconDrawnPath"
    }

    private static var changedNotification: Notification.Name {
        Notification.Name((Bundle.main.bundleIdentifier ?? "dk.kildahl.cra") + ".appIconChanged")
    }

    private static var customURL: URL { AppPaths.file("AppIcon.png") }

    /// The layered pick as macOS last drew it for the Dock, kept for the Dock tile plug-in: in the Dock's plug-in host
    /// NSWorkspace draws nothing for the pick's bundle, which left an empty tile whenever the plug-in drew it.
    private static var drawnURL: URL { AppPaths.file("AppIconDrawn.png") }

    /// At start-up, before the Dock first draws the running app's tile. A Finder icon 0.1.54 or 0.1.55 put on
    /// Cra.app comes off (#724).
    func applyAtLaunch() {
        bundleIconStale = Self.hasFinderIcon(Bundle.main.bundleURL)
        // Before applyToBundle: its note is lost if the take-off finishes before CraLog.startSession opens the log, which
        // is how long the main thread takes from here, and registering the observer took long enough to lose it.
        iconStyleObserver = IconStyleObserver { [weak self] in self?.iconStyleChanged() }
        if AppIconBundle.dockImage(picked: shownID, defaultID: Self.defaultID, bundleIconStale: bundleIconStale) != nil {
            setDockImage()
        }
        if bundleIconStale { applyToBundle() }
        // Posted before the global default says the new appearance, so read a moment later.
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { AppIconManager.shared.systemAppearanceChanged() } }
            }
    }

    /// The icon style changed. The Dock redraws the bundle's own icon by itself, but a pick macOS drew for the app is a
    /// picture of the style it was drawn in, so it is drawn and given again (#1399).
    func iconStyleChanged() {
        images = [:]
        iconStyleChanges += 1
        guard AppIconBundle.drawsLayered(shownID, macOSMajor: Self.macOSMajor) else { return }
        setDockImage()
        notifyDockTile()
        CraLog.note("app icon: \(selectedID) drawn again in the icon style")
    }

    /// Cra just came back to the Dock (Keep Cra in the menu bar, #231). macOS registers the app
    /// anew with the bundle's icon, so the ⌘-Tab switcher shows Segments until the icon is set
    /// again (GitHub #319).
    func applyAfterReturningToDock() {
        setDockImage()
        CraLog.note("app icon: \(selectedID) set again, back in the Dock")
    }

    /// macOS's own Light or Dark, whatever View ▸ Appearance makes of Cra's windows: the Dock is the system's. macOS
    /// writes AppleInterfaceStyle "Dark" in Dark and none in Light.
    private var systemIsDark: Bool {
        systemDarkForTest ?? (UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark")
    }

    /// The icon the Dock and the preview show for the pick: the pick, or for one on the Auto background the same mark
    /// on sand or midnight (AppIconComposition.shown).
    var shownID: String { AppIconComposition.shown(selectedID, systemIsDark: systemIsDark) }

    /// macOS went to Light or Dark: an Auto pick is the other of its two icons now.
    func systemAppearanceChanged() {
        guard AppIconComposition.halves(of: selectedID) != nil else { return }
        iconStyleChanges += 1
        setDockImage()
        notifyDockTile()
        CraLog.note("app icon: \(selectedID) shown as \(shownID)")
    }

    func image(for id: String) -> NSImage? {
        // app-icons/segments.png (macOS 14, 15) and segments-glass.png (macOS 26, the Icon Composer icon) are the bundled
        // icon on the grid, for the picker; the Dock draws the bundle's own icon itself (apply(), #865).
        if id == Self.customID { return customImage }
        _ = iconStyleChanges
        let id = AppIconComposition.shown(id, systemIsDark: systemIsDark)
        if let image = images[id] { return image }
        let image = Self.layeredBundle(for: id).flatMap(Self.drawnByMacOS) ?? imageURL(for: id).flatMap(NSImage.init(contentsOf:))
        images[id] = image
        return image
    }

    /// The icon as the Dock shows it now, for Settings ▸ Icon's preview: Segments is Cra.app's own icon, which the Dock
    /// draws itself in the icon style on macOS 26, so the preview draws the app's icon the same way (#739, #1399).
    func dockLook(for id: String) -> NSImage? {
        _ = iconStyleChanges
        let id = AppIconComposition.shown(id, systemIsDark: systemIsDark)
        guard id == Self.defaultID, Self.macOSMajor >= 26 else { return image(for: id) }
        _ = iconStyleChanges
        let key = Bundle.main.bundlePath
        if let image = images[key] { return image }
        let image = Self.drawnByMacOS(Bundle.main.bundleURL) ?? image(for: id)
        images[key] = image
        return image
    }

    /// The icon's picture (app-icons/<id>.png, Segments in the default style on macOS 26), whatever the icon style:
    /// Settings ▸ Icon's tiles. In the Clear and Tinted styles macOS draws every background its own way, so tiles
    /// drawn by it couldn't show the backgrounds there is to pick from.
    func picture(for id: String) -> NSImage? {
        if id == Self.customID { return customImage }
        if let image = pictures[id] { return image }
        if let halves = AppIconComposition.halves(of: id) {
            pictures[id] = Self.splitPicture(light: picture(for: halves.light), dark: picture(for: halves.dark))
            return pictures[id] ?? nil
        }
        // A build without the drawings scripts/build.sh makes (`swift build` alone) has the committed pictures only.
        let name = AppIconBundle.tilePictureName(for: id, defaultID: Self.defaultID, macOSMajor: Self.macOSMajor)
        let image = (Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "app-icons") ?? imageURL(for: id))
            .flatMap(NSImage.init(contentsOf:))
        pictures[id] = image
        return image
    }

    /// An Auto pick's tile: the left half of the icon it is in Light and the right half of the one in Dark.
    private static func splitPicture(light: NSImage?, dark: NSImage?) -> NSImage? {
        guard let light, let dark else { return light ?? dark }
        let size = light.size
        return NSImage(size: size, flipped: false) { rect in
            for (image, half) in [(light, rect.divided(atDistance: rect.width / 2, from: .minXEdge).slice),
                                  (dark, rect.divided(atDistance: rect.width / 2, from: .minXEdge).remainder)] {
                NSGraphicsContext.saveGraphicsState()
                half.clip()
                image.draw(in: rect)
                NSGraphicsContext.restoreGraphicsState()
            }
            return true
        }
    }

    private static var macOSMajor: Int { ProcessInfo.processInfo.operatingSystemVersion.majorVersion }

    /// app-icons/<id>.prefPane when macOS draws the pick from its Icon Composer icon (AppIconBundle.drawsLayered). A
    /// build without it (`swift build` alone; scripts/build.sh and scripts/dev.sh make it) gets the picture.
    private static func layeredBundle(for id: String) -> URL? {
        guard AppIconBundle.drawsLayered(id, macOSMajor: macOSMajor) else { return nil }
        return Bundle.main.url(forResource: id, withExtension: AppIconBundle.layeredBundleExtension, subdirectory: "app-icons")
    }

    /// The bundle's icon as macOS draws it now, in the icon style, at the pictures' 512 px. Drawn into a bitmap here:
    /// the image NSWorkspace gives draws in whatever style is current each time it's drawn, and what the Dock got should
    /// change only when it is given again (iconStyleChanged).
    private static func drawnByMacOS(_ bundle: URL) -> NSImage? {
        let px = 512
        guard let rep = bitmap(px), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        NSWorkspace.shared.icon(forFile: bundle.path).draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: NSSize(width: px, height: px))
        image.addRepresentation(rep)
        return image
    }

    private func imageURL(for id: String) -> URL? {
        id == Self.customID ? Self.customURL
            : Bundle.main.url(forResource: AppIconBundle.previewName(for: id, defaultID: Self.defaultID,
                                                                     macOSMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion),
                              withExtension: "png", subdirectory: "app-icons")
    }

    /// `remember` false (cra://debug?appIcon=) shows the icon without writing the defaults, which a test
    /// copy shares with the installed Cra.
    func select(_ id: String, remember: Bool = true) {
        guard id == Self.customID || Self.isPreset(id) else { return }
        guard id != Self.customID || customImage != nil else { return }
        selectedID = id
        lastPickRemembered = remember
        if remember { UserDefaults.standard.set(id, forKey: Keys.selected) }
        apply()
    }

    /// Settings ▸ Icon's mark row: the mark on the background in use (AppIconComposition.picking).
    func pick(mark: String, remember: Bool = true) {
        AppIconComposition.picking(mark: mark, from: selectedID).map { select($0, remember: remember) }
    }

    /// Settings ▸ Icon's background row: the mark in use on that background.
    func pick(background: String, remember: Bool = true) {
        AppIconComposition.picking(background: background, from: selectedID).map { select($0, remember: remember) }
    }

    /// Makes an icon of any image file and selects it. Throws when it isn't an image.
    func setCustom(from url: URL) throws {
        guard let source = NSImage(contentsOf: url), source.size.width > 0, source.size.height > 0,
              let png = Self.iconPNG(from: source) else {
            throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        try png.write(to: Self.customURL, options: .atomic)
        customImage = NSImage(data: png)
        UserDefaults.standard.set(Self.customURL.path, forKey: Keys.customPath)
        select(Self.customID)
    }

    func removeCustom() {
        try? FileManager.default.removeItem(at: Self.customURL)
        customImage = nil
        UserDefaults.standard.removeObject(forKey: Keys.customPath)
        if selectedID == Self.customID { select(Self.defaultID) } else { notifyDockTile() }
    }

    private func apply() {
        setDockImage()
        notifyDockTile()
        applyToBundle()
    }

    /// Cra.app's own changes, off the main thread and one after another (AppIconBundle).
    private static let bundleQueue = DispatchQueue(label: "dk.kildahl.cra.app-icon-bundle", qos: .utility)

    /// Cra.app never carries the picked icon (GitHub #724): Finder's custom icon on the bundle (an `Icon\r` file and
    /// com.apple.FinderInfo, as 0.1.54 and 0.1.55 put it there) breaks the app's signature, and lsd kept registering
    /// it launch-disabled. The Dock tile shows the pick. One an earlier Cra put on comes off, at launch or at a pick.
    private func applyToBundle() {
        let id = selectedID
        let bundle = Bundle.main.bundleURL
        Self.bundleQueue.async {
            guard AppIconBundle.change(bundleHasFinderIcon: Self.hasFinderIcon(bundle)) == .takeOff else { return }
            var done = NSWorkspace.shared.setIcon(nil, forFile: bundle.path, options: [])
            // setIcon(nil) clears both; anything it left would still fail `codesign --strict`.
            removexattr(bundle.path, "com.apple.FinderInfo", 0)
            try? FileManager.default.removeItem(at: bundle.appendingPathComponent("Icon\r"))
            done = done && !Self.hasFinderIcon(bundle)
            CraLog.note("app icon: \(id) \(done ? "taken off the app" : "not taken off the app (can't write \(bundle.path))")")
            // LaunchServices reads the bundle's icon afresh, so the Dock's cache drops the pick that was on it. After
            // the note: registering a freshly built bundle can take LaunchServices half a minute.
            if done { LSRegisterURL(bundle as CFURL, true) }
        }
    }

    /// For cra://debug?bundleIconPut=<id> (#724): puts that icon on Cra.app as Finder's custom icon, the way 0.1.54
    /// and 0.1.55 did, so a scenario can check that a launch takes it off again.
    func putBundleIconForTest(_ id: String) {
        let bundle = Bundle.main.bundleURL
        let image = imageURL(for: id).flatMap(NSImage.init(contentsOf:))
        Self.bundleQueue.async {
            let done = image.map { NSWorkspace.shared.setIcon($0, forFile: bundle.path, options: []) } ?? false
            CraLog.note("app icon: \(id) \(done ? "put on the app for a test" : "not put on the app")")
        }
    }

    /// For cra://debug?bundleIcon=<label>: Finder's custom icon flag on the app, whether its `Icon\r` file holds
    /// an icon, and whether the app passes `codesign --strict` (#724), read after the changes queued before it.
    func logBundleIcon(_ label: String) {
        let bundle = Bundle.main.bundleURL
        Self.bundleQueue.async {
            let fork = bundle.appendingPathComponent("Icon\r").path + "/..namedfork/rsrc"
            let size = ((try? FileManager.default.attributesOfItem(atPath: fork))?[.size] as? Int) ?? 0
            CraLog.note("bundle icon \(label): custom=\(Self.hasCustomIcon(bundle) ? 1 : 0) file=\(size > 0 ? 1 : 0) strict=\(Self.strictSignature(bundle))")
        }
    }

    nonisolated private static func finderInfo(_ bundle: URL) -> [UInt8]? {
        var info = [UInt8](repeating: 0, count: 32)
        let n = getxattr(bundle.path, "com.apple.FinderInfo", &info, info.count, 0, 0)
        return n >= 0 ? Array(info.prefix(n)) : nil
    }

    nonisolated private static func hasCustomIcon(_ bundle: URL) -> Bool {
        finderInfo(bundle).map(AppIconBundle.hasCustomIcon(finderInfo:)) ?? false
    }

    nonisolated private static func hasFinderIcon(_ bundle: URL) -> Bool {
        AppIconBundle.hasFinderIcon(finderInfo: finderInfo(bundle),
                                    iconFile: FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Icon\r").path))
    }

    /// What `codesign --verify --strict` says of the app: "valid", or Security's error code (-66999 for Finder's
    /// icon on the bundle, "resource fork, Finder information, or similar detritus not allowed"). The sideband
    /// flag is the part of --strict that refuses it; strict validation alone passes such a bundle.
    nonisolated private static func strictSignature(_ bundle: URL) -> String {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(bundle as CFURL, [], &code) == errSecSuccess, let code else { return "unreadable" }
        let status = SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSRestrictSidebandData), nil)
        return status == errSecSuccess ? "valid" : "\(status)"
    }

    private func setDockImage() {
        dockImage = AppIconBundle.dockImage(picked: shownID, defaultID: Self.defaultID, bundleIconStale: bundleIconStale)
            .flatMap(image(for:))
        dockImageDrawnByMacOS = dockImage != nil && Self.layeredBundle(for: shownID) != nil
        keepDrawing()
        // Setting applicationIconImage puts AppKit's image view on the tile in place of
        // Chromium's download view, whose badge would then be gone until Cra quits; it goes
        // back, drawing the new icon. nil puts the bundle's icon back.
        // Untouched while nothing was given: setting it, even to nil, hands the Dock a picture of the bundle's icon,
        // which it draws outside the system's icon style (#739).
        guard AppIconBundle.setsApplicationIcon(giving: dockImage != nil, gaveBefore: gaveDockImage) else { return }
        gaveDockImage = dockImage != nil
        applicationIconSets += 1
        let chromiumView = NSApp.dockTile.contentView.flatMap { ChromiumDockTile.isChromiumView($0) ? $0 : nil }
        NSApp.applicationIconImage = Self.applicationIcon(from: dockImage)
        if let chromiumView {
            NSApp.dockTile.contentView = chromiumView
            NSApp.dockTile.display()
        }
    }

    /// Wraps a 512 px dock image at 128x128 pt (keeping the 512 px CGImage) so AppKit caches the Dock icon at
    /// 256x256 px on 2x displays instead of 1024x1024 px.
    static func applicationIcon(from dockImage: NSImage?) -> NSImage? {
        guard let dockImage, let cg = dockImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: 128, height: 128))
    }

    /// Encoding and writing the drawing, off the main thread and one after another, so an older drawing never lands on
    /// a newer one.
    private static let drawingQueue = DispatchQueue(label: "dk.kildahl.cra.app-icon-drawing", qos: .utility)

    /// The drawing goes into this copy's data folder. The defaults, which a test copy shares with the installed Cra,
    /// only name it for a remembered pick (AppIconBundle.keptDrawingRecord), and only once the file is written. It is kept
    /// under the icon shown, so the plug-in doesn't take an Auto pick's drawing from Dark for its icon in Light.
    private func keepDrawing() {
        keptDrawing = false
        keptDrawingRecord = nil
        drawingsKept += 1
        guard dockImageDrawnByMacOS, let drawing = dockImage?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let kept = drawingsKept, id = shownID, remembered = remembered, url = Self.drawnURL
        Self.drawingQueue.async {
            guard let png = NSBitmapImageRep(cgImage: drawing).representation(using: .png, properties: [:]),
                  (try? png.write(to: url, options: .atomic)) != nil else { return }
            let defaults = UserDefaults.standard
            let record = AppIconBundle.keptDrawingRecord(remembered: remembered, recordedPath: defaults.string(forKey: Keys.drawnPath),
                                                         path: url.path)
            switch record {
            case .write:
                defaults.set(id, forKey: Keys.drawnID)
                defaults.set(url.path, forKey: Keys.drawnPath)
            case .forget:
                defaults.removeObject(forKey: Keys.drawnID)
                defaults.removeObject(forKey: Keys.drawnPath)
            case .leave:
                break
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let manager = AppIconManager.shared
                    // The plug-in read the defaults at the pick, before this drawing was in them, and keeps what it
                    // showed then until it is told again.
                    manager.notifyDockTile()
                    CraLog.note("app icon: \(id) drawing kept, Dock tile told")
                    guard manager.drawingsKept == kept else { return }
                    manager.keptDrawing = true
                    manager.keptDrawingRecord = record
                }
            }
        }
    }

    /// For cra://debug?dockTileKept=<label>: whether the pick's drawing is kept for the plug-in, and what was done to
    /// the defaults (write, forget, leave; none when nothing was kept), read after the drawings queued before it.
    func logKeptDrawing(_ label: String) {
        Self.drawingQueue.async {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let manager = AppIconManager.shared
                    CraLog.note("dock tile kept \(label): \(manager.keptDrawing ? 1 : 0) record=\(manager.keptDrawingRecord.map { "\($0)" } ?? "none")")
                }
            }
        }
    }

    private func notifyDockTile() {
        DistributedNotificationCenter.default().postNotificationName(Self.changedNotification, object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// Apple's macOS icon grid: the tile is 824 of 1024 px, centred. The Dock fits the bundled
    /// AppIcon.icns (drawn edge to edge) into it by itself, but draws applicationIconImage and
    /// the plug-in's image as they are, so every alternate and custom icon is made on the grid.
    static let gridBody: CGFloat = 824.0 / 1024

    /// 512 px on Apple's grid, like the alternates. An opaque image (a photo, a logo on a
    /// background) fills Cra's rounded tile. One with transparent corners (a finished app
    /// icon, a cut-out logo) is scaled so its visible part fits the tile's square, bigger or
    /// smaller than it came. Either way nothing reaches past where other Dock icons end.
    static func iconPNG(from source: NSImage) -> Data? {
        let px = 512
        guard let rep = bitmap(px), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let canvas = NSRect(x: 0, y: 0, width: px, height: px)
        let body = canvas.insetBy(dx: CGFloat(px) * (1 - gridBody) / 2, dy: CGFloat(px) * (1 - gridBody) / 2)
        let shape = analyse(source)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        if let visible = shape.visible, shape.cutOut {
            let size = source.size
            let content = NSSize(width: visible.width * size.width, height: visible.height * size.height)
            let target = fit(content, in: body, fill: false)
            let scale = target.width / content.width
            source.draw(in: NSRect(x: target.minX - visible.minX * size.width * scale, y: target.minY - visible.minY * size.height * scale,
                                   width: size.width * scale, height: size.height * scale))
        } else {
            // AppIcon.icns's tile: 14.3-unit corners on 64.
            let radius = body.width * 14.3 / 64
            NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius).addClip()
            source.draw(in: fit(source.size, in: body, fill: true))
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Whether the image's corners are transparent, and its more-than-half-opaque part as
    /// fractions of its size (origin bottom left), nil when nothing is.
    private static func analyse(_ image: NSImage) -> (cutOut: Bool, visible: NSRect?) {
        let px = 256
        guard let rep = bitmap(px), let ctx = NSGraphicsContext(bitmapImageRep: rep), let data = rep.bitmapData else { return (false, nil) }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))  // stretched: only fractions are read
        NSGraphicsContext.restoreGraphicsState()
        // RGBA rows from the top.
        func alpha(_ x: Int, _ y: Int) -> UInt8 { data[y * rep.bytesPerRow + x * 4 + 3] }
        let cutOut = [(1, 1), (px - 2, 1), (1, px - 2), (px - 2, px - 2)].allSatisfy { alpha($0.0, $0.1) < 26 }
        var minX = px, minY = px, maxX = -1, maxY = -1
        for y in 0..<px {
            for x in 0..<px where alpha(x, y) > 127 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return (cutOut, nil) }
        let n = CGFloat(px)
        return (cutOut, NSRect(x: CGFloat(minX) / n, y: CGFloat(px - 1 - maxY) / n,
                               width: CGFloat(maxX - minX + 1) / n, height: CGFloat(maxY - minY + 1) / n))
    }

    /// What the Dock tile (and the ⌘-Tab switcher) gets while Cra runs, for
    /// cra://debug?dockTile (#319): "view=none" while the Dock draws the bundle's icon itself,
    /// else the tile's content view and whether its drawing is nearer the picked icon or the
    /// bundle's; then the downloads on Chromium's badge (#491).
    func dockTileReadout() -> String {
        guard let view = NSApp.dockTile.contentView else { return "view=none downloads=0 sets=\(applicationIconSets) given=\(dockImage == nil ? "none" : selectedID)" }
        let px = 32
        let drawn = Self.pixels(px) { rect in
            guard view.bounds.width > 0, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            rep.draw(in: rect)
        }
        let bundleIcon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        let picked = Self.pixels(px) { (self.image(for: self.selectedID) ?? bundleIcon).draw(in: $0) }
        let bundle = Self.pixels(px) { bundleIcon.draw(in: $0) }
        func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
            a.isEmpty || a.count != b.count ? Int.max : zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / a.count
        }
        let toPicked = distance(drawn, picked), toBundle = distance(drawn, bundle)
        // downloads: the count on Chromium's badge, 0 while its view isn't on the tile. A Web Store
        // install's CRX download, which no list shows, must not be one (#491).
        let downloads = ChromiumDockTile.isChromiumView(view) ? (view.value(forKey: "downloads") as? Int ?? 0) : 0
        // given: the picture the app gave the Dock, none when it left the tile to the Dock. sets: how often it set
        // applicationIconImage, which hands the Dock a picture even when set to nil (#739).
        return "view=\(type(of: view)) draws=\(toPicked < toBundle ? "picked" : "bundle") (\(toPicked) vs \(toBundle)) downloads=\(downloads) sets=\(applicationIconSets) given=\(dockImage == nil ? "none" : selectedID)"
    }

    /// For cra://debug?dockTileArt (#1399): "macos" when the Dock was given the pick as macOS draws it in the icon
    /// style, "picture" when it was given the pick's picture, "none" when it was given nothing.
    func dockTileArtReadout() -> String {
        dockImage == nil ? "none" : dockImageDrawnByMacOS ? "macos" : "picture"
    }

    private static func pixels(_ px: Int, _ draw: (NSRect) -> Void) -> [UInt8] {
        guard let rep = bitmap(px), let ctx = NSGraphicsContext(bitmapImageRep: rep), let data = rep.bitmapData else { return [] }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        draw(NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        return Array(UnsafeBufferPointer(start: data, count: rep.bytesPerRow * px))
    }

    private static func bitmap(_ px: Int) -> NSBitmapImageRep? {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    }

    private static func fit(_ size: NSSize, in rect: NSRect, fill: Bool) -> NSRect {
        let scale = fill ? max(rect.width / size.width, rect.height / size.height) : min(rect.width / size.width, rect.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }
}

/// Calls back on the main thread when the icon style (System Settings ▸ Appearance ▸ Icon & widget style: Default,
/// Dark, Clear, Tinted) changes. Nothing is posted for it; the global default that holds it changes, and macOS tells a
/// key-value observer of the standard defaults, which read the global domain (#1399). CraDockTile does the same.
private final class IconStyleObserver: NSObject {
    private static let key = "AppleIconAppearanceTheme"
    private let changed: @MainActor () -> Void

    init(_ changed: @escaping @MainActor () -> Void) {
        self.changed = changed
        super.init()
        UserDefaults.standard.addObserver(self, forKeyPath: Self.key, options: [], context: nil)
    }

    deinit { UserDefaults.standard.removeObserver(self, forKeyPath: Self.key) }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                               context: UnsafeMutableRawPointer?) {
        let changed = changed
        DispatchQueue.main.async { MainActor.assumeIsolated { changed() } }
    }
}
