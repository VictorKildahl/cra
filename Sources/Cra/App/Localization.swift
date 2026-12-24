import Foundation

/// Cra's own text in the Mac's language or the one chosen in Settings ▸ General ▸ Language (Discussion #240, #2539):
/// installs the catalog from Cra.app's `Resources/l10n` before any menu or window is made. The choice is CraCore's
/// (`L10nLaunch`, `L10nLanguage`).
enum CraLocalization {
    private static var folder: URL? { Bundle.main.resourceURL?.appendingPathComponent("l10n", isDirectory: true) }

    static func installAtLaunch() {
        guard let folder else { return }
        // The data folder's files are decoded after this, so the one value is read from settings.json here.
        let settings = try? Data(contentsOf: AppPaths.readOnlyFile("settings.json"))
        L10n.install(L10nCatalog.load(language: language(chosen: L10nLaunch.chosen(settings: settings), in: folder), from: folder))
    }

    /// What Settings' Language menu offers under "Same as Mac".
    static var choices: [(code: String, name: String)] {
        L10nLanguage.choices(shipped: folder.map { L10nLaunch.shipped(in: $0, platform: "mac") } ?? [])
    }

    /// Whether Cra would start in another language than it runs in, with `chosen` in Settings.
    static func needsRestart(chosen: String?) -> Bool {
        folder.map { language(chosen: chosen, in: $0) != L10n.language } ?? false
    }

    private static func language(chosen: String?, in folder: URL) -> String {
        L10nLaunch.language(folder: folder, platform: "mac", preferred: Locale.preferredLanguages,
                            environment: ProcessInfo.processInfo.environment,
                            previewDefault: UserDefaults.standard.string(forKey: L10nLaunch.previewDefaultsKey), chosen: chosen)
    }
}
