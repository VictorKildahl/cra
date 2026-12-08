import CraCore
import Foundation

/// `settings.json` in the app's data folder (`MobileSettings` in CraCore), and Kagi's session token in a file of its own
/// beside it (GitHub #1284): never in settings.json, as the Mac keeps it out of its settings.
final class MobileSettingsStore {
    private let fileURL: URL
    private let kagiURL: URL
    private(set) var value: MobileSettings

    init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("settings.json")
        kagiURL = directory.appendingPathComponent(KagiSessionLink.fileName)
        if let data = try? Data(contentsOf: fileURL), let loaded = try? JSONDecoder().decode(MobileSettings.self, from: data) {
            value = loaded
        } else {
            value = MobileSettings()
        }
        value.kagiToken = KagiSessionLink.saved(fromFile: try? Data(contentsOf: kagiURL))
        AnswerLanguage.setting = value.answerLanguage
        BrowseForMe.userWantsThem = value.appleIntelligence
    }

    func update(_ change: (inout MobileSettings) -> Void) {
        var next = value
        change(&next)
        guard next != value else { return }
        let previousKagi = value.kagiToken
        value = next
        AnswerLanguage.setting = next.answerLanguage
        BrowseForMe.userWantsThem = next.appleIntelligence
        if let data = try? JSONEncoder().encode(next) { try? data.write(to: fileURL, options: .atomic) }
        if next.kagiToken != previousKagi {
            if let token = next.kagiToken {
                try? KagiSessionLink.fileContents(token).write(to: kagiURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } else {
                try? FileManager.default.removeItem(at: kagiURL)
            }
        }
    }
}
