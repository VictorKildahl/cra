import CraCore
import Testing

@Suite("Key window mismatch")
struct KeyWindowMismatchTests {
    @Test("The app's key window that says it isn't key is told so", .bug("https://github.com/crabrowser/cra/issues/2585"))
    func tellsTheAppsKeyWindow() {
        let told = KeyWindowMismatch.tellsWindow(appActive: true, isAppsKeyWindow: true, saysItIsKey: false)
        #expect(told)
    }

    @Test("Every other window is left alone", .bug("https://github.com/crabrowser/cra/issues/2585"),
          arguments: [(true, true, true), (true, false, false), (false, true, false), (false, false, false)])
    func leavesOthers(appActive: Bool, isAppsKeyWindow: Bool, saysItIsKey: Bool) {
        let told = KeyWindowMismatch.tellsWindow(appActive: appActive, isAppsKeyWindow: isAppsKeyWindow, saysItIsKey: saysItIsKey)
        #expect(!told)
    }
}
