import Foundation

/// The catalog an app installs at launch (Discussion #240), the same on the Mac and the iPhone: the app's
/// `l10n` folder holds `shipped.txt` and one `<lang>.lproj` per language.
///
/// - `CRA_PSEUDO_L10N=1` runs the pseudo-language (scenario `l10n-pseudo`).
/// - `CRA_L10N_LANGUAGE` (one run) or the `CraPreviewLanguage` default shows a language that isn't shipped yet, for
///   its translator.
/// - Otherwise the first of the device's languages that ships on `platform` ("mac" or "ios"), else English.
public enum L10nLaunch {
    public static let previewDefaultsKey = "CraPreviewLanguage"

    /// The languages `folder` has a table for, English left out.
    public static func available(in folder: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }.filter { $0 != "en" }.sorted()
    }

    public static func catalog(folder: URL, platform: String, preferred: [String], environment: [String: String],
                               previewDefault: String?) -> L10nCatalog {
        let shipped = (try? String(contentsOf: folder.appendingPathComponent("shipped.txt"), encoding: .utf8))
            .map { L10nLanguage.shipped(fromList: $0, platform: platform) } ?? []
        let language = L10nLanguage.startup(preferred: preferred, shipped: shipped,
                                            preview: environment["CRA_L10N_LANGUAGE"] ?? previewDefault,
                                            pseudo: environment["CRA_PSEUDO_L10N"] == "1", available: available(in: folder))
        return L10nCatalog.load(language: language, from: folder)
    }
}
