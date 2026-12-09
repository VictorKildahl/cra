import AppKit
import CraCEF
import CraCore

/// The production emulation applier against the deterministic bridge: no Chromium or renderer.
@main
enum ProfileEmulationSettingsTests {
    private static var checks = 0

    @MainActor
    static func main() {
        partialApplyStillResetsCase()
        print("Profile emulation settings: \(checks) checks passed")
    }

    /// A configuration application always starts by clearing every emulation group. If a renderer
    /// accepts that first command and then fails, removing the configuration must still send the
    /// reset sequence; otherwise a partial override can remain in the page forever.
    @MainActor
    private static func partialApplyStillResetsCase() {
        let browser = CraBrowser(frame: .zero, url: "https://example.test/emulation", delegate: nil, incognito: false, profilePath: nil)
        let emulation = try! ProfileEmulationConfiguration(timezoneID: "UTC")
        var completed: Bool?
        ProfileEmulationSettings.apply(emulation, to: browser) { completed = $0 }
        expect(browser.replies.count == 1 && browser.replies[0].method == "Emulation.setUserAgentOverride",
               "an override application starts with the reset sequence")
        browser.reply(to: "Emulation.setUserAgentOverride", with: "{}")
        expect(browser.replies.count == 1 && browser.replies[0].method == "Emulation.clearDeviceMetricsOverride",
               "the next reset command is sent after the first succeeds")
        browser.fail("Emulation.clearDeviceMetricsOverride", with: "renderer unavailable")
        expect(completed == false, "the interrupted application reports failure")
        browser.replies.removeAll()

        ProfileEmulationSettings.apply(nil, to: browser)
        expect(browser.replies.count == 1 && browser.replies[0].method == "Emulation.setUserAgentOverride",
               "removing the configuration still resets the partially applied renderer")
        ProfileEmulationSettings.forget(browser)
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else {
            FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
            exit(1)
        }
        checks += 1
    }
}
