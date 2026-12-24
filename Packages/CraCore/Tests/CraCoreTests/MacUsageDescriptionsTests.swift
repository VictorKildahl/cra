import CraCore
import Foundation
import Testing

struct MacUsageDescriptionsTests {
    /// Every permission a page can make the engine ask macOS for has its text in the Mac app's Info.plist. Without
    /// NSAudioCaptureUsageDescription macOS never asked to record the Mac's sound, which sharing a screen with its
    /// sound in Google Meet needs (#2586).
    @Test(.bug("https://github.com/crabrowser/cra/issues/2586"))
    func theInfoPlistDescribesEverythingAPageCanAskFor() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("resources/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(MacUsageDescriptions.required["NSAudioCaptureUsageDescription"] != nil)
        for (key, why) in MacUsageDescriptions.required {
            let text = (plist[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            #expect(!text.isEmpty, "Info.plist needs \(key), for \(why)")
        }
    }
}
