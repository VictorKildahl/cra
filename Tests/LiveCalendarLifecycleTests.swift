import AppKit
import CraEngine
import Foundation

/// Compiles production LiveCalendarClient.swift and HiddenPage against the deterministic CraEngine
/// test double: verifies that closing a hidden page triggers the memory-reclaim hook once, and
/// that background calendar polling skips while the Mac is idle and catches up when input resumes.
@MainActor
@main
struct LiveCalendarLifecycleTests {
    static func main() {
        var failed = 0
        func check(_ ok: Bool, _ label: String) {
            if ok {
                print("ok - \(label)")
            } else {
                fputs("FAIL - \(label)\n", stderr)
                failed += 1
            }
        }

        // 1. HiddenPage.close() fires onClose once (and stays quiet on a second close).
        var reclaims = 0
        HiddenPage.onClose = { reclaims += 1 }
        let page = HiddenPage(url: "https://calendar.google.com/calendar/u/0/embed", profilePath: nil, script: "Promise.resolve('{}')") { _ in }
        check(reclaims == 0, "hidden page does not trigger reclaim before closing")
        page.close()
        check(reclaims == 1, "closing a hidden page triggers the memory-reclaim hook")
        page.close()
        check(reclaims == 1, "closing an already-closed hidden page does not trigger reclaim twice")

        // 2. LiveCalendarClient skips background polling while idle and catches up on return.
        let client = LiveCalendarClient.shared
        let favorite = "https://calendar.google.com/calendar/u/0/r"
        // Seed a fresh state so watch() registers the favorite without starting an immediate fetch.
        client.setDemo([], favorite: favorite, profilePath: nil)
        client.watch(favorite: favorite, profilePath: nil)
        check(client.runningCount == 0, "watched calendar starts with no in-flight hidden page")

        let later = Date().addingTimeInterval(CalendarPreview.pollInterval + 60)
        client.pollWatchedIfDue(now: later, secondsSinceInput: CalendarPreview.idleThreshold)
        check(client.runningCount == 0, "background poll skips spawning a hidden page while idle")

        client.pollWatchedIfDue(now: later, secondsSinceInput: 1)
        check(client.runningCount == 1, "background poll catches up once keyboard/mouse input resumes")

        HiddenPage.onClose = nil
        if failed > 0 { exit(1) }
        print("LiveCalendarLifecycleTests: all passed")
    }
}
