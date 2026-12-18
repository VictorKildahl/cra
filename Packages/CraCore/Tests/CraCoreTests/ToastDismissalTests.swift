import CraCore
import Foundation
import Testing

/// Settings ▸ Tabs & Links ▸ Behavior: the copied-URL toast's switch and how long toasts stay, both Arc's by default.
struct ToastSettingsTests {
    @Test func arcsByDefaultAndSaved() throws {
        #expect(AppSettings().copyURLToast)
        #expect(AppSettings().toastDuration == .arc)
        #expect(ToastDuration.arc.seconds == 4.85)
        let older = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(older.copyURLToast && older.toastDuration == .arc, "an older settings.json keeps Arc's toasts")
        let unknown = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"toastDuration": "aWeek"}"#.utf8))
        #expect(unknown.toastDuration == .arc)

        var changed = AppSettings()
        changed.copyURLToast = false
        changed.toastDuration = .twoSeconds
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(changed))
        #expect(!saved.copyURLToast && saved.toastDuration == .twoSeconds)
        #expect(UsageStats.reportedSettings.isSuperset(of: ["copyURLToast", "toastDuration"]))
    }

    @Test func theChoicesRunFromShortestToArcs() {
        #expect(ToastDuration.allCases.map(\.seconds) == [0.25, 0.5, 1, 2, 3, 4.85])
    }

    @Test func aToastThatOffersASecondPressStaysLongEnoughToTakeIt() {
        #expect(ToastDuration.allCases.map(\.offerSeconds) == [2, 2, 2, 2, 3, 4.85])
    }
}

struct ToastSwipeTests {
    @Test(arguments: [true, false]) func fingersUpSendItAwayOnce(inverted: Bool) {
        let up: CGFloat = inverted ? -1 : 1
        var swipe = ToastSwipe()
        swipe.begin()
        let first = swipe.move(dx: 0, dy: 10 * up, inverted: inverted)
        let second = swipe.move(dx: 2, dy: 6 * up, inverted: inverted)
        let third = swipe.move(dx: 0, dy: 20 * up, inverted: inverted)
        #expect([first, second, third] == [false, true, false])
    }

    @Test func downSidewaysAndScrollsFromElsewhereLeaveIt() {
        var swipe = ToastSwipe()
        let elsewhere = swipe.move(dx: 0, dy: -50, inverted: true)
        swipe.begin()
        let down = swipe.move(dx: 0, dy: 50, inverted: true)
        swipe.begin()
        let sideways = swipe.move(dx: 40, dy: -20, inverted: true)
        swipe.begin()
        swipe.end()
        let momentum = swipe.move(dx: 0, dy: -50, inverted: true)
        #expect([elsewhere, down, sideways, momentum] == [false, false, false, false])
    }
}
