import Foundation

/// The catalog an app installs at launch (Discussion #240), the same on the Mac and the iPhone: the app's
/// `l10n` folder holds `shipped.txt` and one `<lang>.lproj` per language.
///
/// - `CRA_PSEUDO_L10N=1` runs the pseudo-language (scenario `l10n-pseudo`).
/// - `CRA_L10N_LANGUAGE` (one run) or the `CraPreviewLanguage` default shows a language that isn't shipped yet, for
///   its translator.
/// - Then the language chosen in the Mac's Settings ▸ General ▸ Language (`chosen`, #2539).
/// - Otherwise the device's first language if it ships on `platform` ("mac" or "ios"), else English.
public enum L10nLaunch {
    public static let previewDefaultsKey = "CraPreviewLanguage"

    /// The languages `folder` has a table for, English left out.
    public static func available(in folder: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }.filter { $0 != "en" }.sorted()
    }

    /// The languages `folder`'s `shipped.txt` lists for `platform`.
    public static func shipped(in folder: URL, platform: String) -> [String] {
        (try? String(contentsOf: folder.appendingPathComponent("shipped.txt"), encoding: .utf8))
            .map { L10nLanguage.shipped(fromList: $0, platform: platform) } ?? []
    }

    /// The language chosen in Settings, read from settings.json's bytes: Cra's text is installed before the file is
    /// decoded. Nil for "Same as Mac", and for a file that doesn't read.
    public static func chosen(settings: Data?) -> String? {
        struct Choice: Decodable { var language: String? }
        return settings.flatMap { try? JSONDecoder().decode(Choice.self, from: $0) }?.language
    }

    /// The language an app starts in.
    public static func language(folder: URL, platform: String, preferred: [String], environment: [String: String],
                                previewDefault: String?, chosen: String? = nil) -> String {
        L10nLanguage.startup(preferred: preferred, shipped: shipped(in: folder, platform: platform),
                             preview: environment["CRA_L10N_LANGUAGE"] ?? previewDefault,
                             pseudo: environment["CRA_PSEUDO_L10N"] == "1", available: available(in: folder), chosen: chosen)
    }

    public static func catalog(folder: URL, platform: String, preferred: [String], environment: [String: String],
                               previewDefault: String?, chosen: String? = nil) -> L10nCatalog {
        L10nCatalog.load(language: language(folder: folder, platform: platform, preferred: preferred, environment: environment,
                                            previewDefault: previewDefault, chosen: chosen), from: folder)
    }
}
