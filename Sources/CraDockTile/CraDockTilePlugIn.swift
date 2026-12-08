import AppKit

/// Cra's Dock tile plug-in (NSDockTilePlugIn in Info.plist): the Dock loads it while Cra
/// is in the Dock but not running, so the icon picked in Settings stays after Cra quits.
/// Arc and Dia ship the same kind of plug-in. It runs in the Dock's plug-in host, reads
/// the choice from Cra's defaults and the images from Cra's bundle or data folder, and
/// redraws when Cra posts "<bundle id>.appIconChanged" (AppIconManager).
@objc(CraDockTilePlugIn)
final class CraDockTilePlugIn: NSObject, NSDockTilePlugIn {
    private var tile: NSDockTile?
    private var observer: NSObjectProtocol?
    private var observingIconStyle = false
    /// The global default that holds the icon style (System Settings ▸ Appearance ▸ Icon & widget style). Nothing is
    /// posted when it changes, but a key-value observer of the standard defaults hears it (#1399).
    private static let iconStyleKey = "AppleIconAppearanceTheme"
    /// The global default that is "Dark" in Dark and absent in Light, observed the same way: a pick on the Auto
    /// background shows its other icon when it changes.
    private static let appearanceKey = "AppleInterfaceStyle"
    /// Cra.app, three levels up from Contents/PlugIns/CraDockTile.docktileplugin.
    private let app: Bundle? = Bundle(url: Bundle(for: CraDockTilePlugIn.self).bundleURL
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent())

    func setDockTile(_ dockTile: NSDockTile?) {
        tile = dockTile
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        if observingIconStyle {
            UserDefaults.standard.removeObserver(self, forKeyPath: Self.iconStyleKey)
            UserDefaults.standard.removeObserver(self, forKeyPath: Self.appearanceKey)
        }
        observingIconStyle = false
        guard dockTile != nil, let id = app?.bundleIdentifier else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(id + ".appIconChanged"), object: nil, queue: .main) { [weak self] _ in self?.update() }
        UserDefaults.standard.addObserver(self, forKeyPath: Self.iconStyleKey, options: [], context: nil)
        UserDefaults.standard.addObserver(self, forKeyPath: Self.appearanceKey, options: [], context: nil)
        observingIconStyle = true
        update()
    }

    /// The icon style changed: Cra, when it runs, has drawn the pick again and kept it (layeredImage). Or the Mac went
    /// to Light or Dark, and an Auto pick shows its other icon.
    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                               context: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { [weak self] in self?.update() }
    }

    private func update() {
        guard let tile else { return }
        if let image = selectedImage() {
            let view = NSImageView(frame: NSRect(origin: .zero, size: tile.size))
            view.image = image
            view.imageScaling = .scaleProportionallyUpOrDown
            tile.contentView = view
        } else {
            // No content view: the Dock draws the bundle's own icon.
            tile.contentView = nil
        }
        tile.display()
    }

    /// The keys AppIconManager writes; nil for Segments, the bundle's own, which the Dock draws in the system's icon
    /// style (Dark, Clear, Tinted) as it does every app's (GitHub #739, AppIconBundle.dockImage).
    private func selectedImage() -> NSImage? {
        guard let app, let id = app.bundleIdentifier as CFString? else { return nil }
        CFPreferencesAppSynchronize(id)
        guard let selected = CFPreferencesCopyAppValue("appIcon" as CFString, id) as? String else { return nil }
        if selected == "custom" {
            return (CFPreferencesCopyAppValue("appIconCustomPath" as CFString, id) as? String).flatMap(NSImage.init(contentsOfFile:))
        }
        let shown = Self.shown(selected, systemIsDark: UserDefaults.standard.string(forKey: Self.appearanceKey) == "Dark")
        guard shown != "segments" else { return nil }
        return layeredImage(shown, id: id)
            // AppIconBundle.plugInPictureNames in CraCore, which this plug-in doesn't link.
            ?? (ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? ["\(shown)-glass", shown] : [shown])
                .lazy.compactMap { app.url(forResource: $0, withExtension: "png", subdirectory: "app-icons") }
                .compactMap(NSImage.init(contentsOf:)).first
    }

    /// AppIconComposition.shown in CraCore, which this plug-in doesn't link, so the id is taken apart here. A pick on
    /// the Auto background ("<mark>-auto") has no picture or drawing of its own: it shows the mark on sand in Light and
    /// on midnight in Dark. Segments on sand and on midnight kept the ids they shipped with. If the ids change,
    /// scripts/test-dock-tile-plugin.sh, which compiles this beside AppIconBundle.plugInIcon, fails and this has to
    /// change with them.
    static func shown(_ selected: String, systemIsDark: Bool) -> String {
        guard selected.hasSuffix("-auto") else { return selected }
        let mark = String(selected.dropLast("-auto".count))
        if mark == "segments" { return systemIsDark ? "midnight" : "segments" }
        return mark + (systemIsDark ? "-midnight" : "-sand")
    }

    /// A mark on a background (every composed icon but Segments) as macOS drew it for Cra in the icon style, glass
    /// included: the drawing Cra kept when it last gave the Dock this pick (AppIconManager.keepDrawing, #1399). The
    /// plug-in can't draw it: in the Dock's plug-in host NSWorkspace.icon(forFile:) of the pick's bundle draws nothing,
    /// an empty tile. A pick Cra hasn't drawn yet gets its picture.
    private func layeredImage(_ selected: String, id: CFString) -> NSImage? {
        guard CFPreferencesCopyAppValue("appIconDrawnID" as CFString, id) as? String == selected else { return nil }
        return (CFPreferencesCopyAppValue("appIconDrawnPath" as CFString, id) as? String).flatMap(NSImage.init(contentsOfFile:))
    }
}
