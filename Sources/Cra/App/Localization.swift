import Foundation

/// Cra's own text in the Mac's language (Discussion #240): installs the catalog from Cra.app's `Resources/l10n`
/// before any menu or window is made. The choice is CraCore's (`L10nLaunch`, `L10nLanguage`).
enum CraLocalization {
    static func installAtLaunch() {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("l10n", isDirectory: true) else { return }
        L10n.install(L10nLaunch.catalog(folder: folder, platform: "mac", preferred: Locale.preferredLanguages,
                                        environment: ProcessInfo.processInfo.environment,
                                        previewDefault: UserDefaults.standard.string(forKey: L10nLaunch.previewDefaultsKey)))
    }
}
