import CraCore
import Foundation
import Testing

/// What Settings ▸ Max ▸ Notify Me says about each watched page.
struct PageWatchStatusTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func watch(lookFor: String = "price below $100", title: String = "Sneakers", last: TimeInterval? = nil,
                       event: PageWatchEvent.Outcome? = nil, summary: String? = nil) -> PageWatch {
        let checked = last.map { now.addingTimeInterval(-$0) }
        return PageWatch(url: "https://shop.example.com/p/1", title: title, lookFor: lookFor, createdAt: now.addingTimeInterval(-90_000),
                         lastCheckedAt: checked,
                         history: event.map { [PageWatchEvent(checkedAt: checked ?? now, outcome: $0, summary: summary)] } ?? [])
    }

    @Test func recentFailureIncludesTheTime() {
        #expect(PageWatchStatus.line(for: watch(last: 10, event: .failed), now: now) == "Couldn't load the page just now")
    }

    @Test func neverChecked() {
        #expect(PageWatchStatus.line(for: watch(), now: now) == "Not checked yet")
    }

    @Test func baselineOnly() {
        #expect(PageWatchStatus.line(for: watch(last: 120), now: now) == "Checked 2 minutes ago: now watching")
    }

    @Test func unchanged() {
        #expect(PageWatchStatus.line(for: watch(last: 7200, event: .unchanged), now: now) == "Checked 2 hours ago: no change")
    }

    @Test func justNow() {
        #expect(PageWatchStatus.line(for: watch(last: 10, event: .unchanged), now: now) == "Checked just now: no change")
    }

    @Test func matchedCarriesTheSummary() {
        #expect(PageWatchStatus.line(for: watch(last: 90_000, event: .matched, summary: "The price dropped to $89."), now: now)
                == "Matched yesterday: The price dropped to $89.")
        #expect(PageWatchStatus.line(for: watch(last: 3600, event: .matched, summary: ""), now: now) == "Matched 1 hour ago")
    }

    @Test func changedButNotWhatWasAskedFor() {
        #expect(PageWatchStatus.line(for: watch(last: 10_800, event: .changed), now: now) == "Changed 3 hours ago, not what you asked for")
        #expect(PageWatchStatus.line(for: watch(lookFor: "", last: 10_800, event: .changed), now: now)
                == "Changed 3 hours ago, only in small details")
    }

    @Test func failed() {
        #expect(PageWatchStatus.line(for: watch(last: 300, event: .failed), now: now) == "Couldn't load the page 5 minutes ago")
    }

    @Test func aClockSetBackReadsAsJustNow() {
        #expect(PageWatchStatus.line(for: watch(last: -3600, event: .unchanged), now: now) == "Checked just now: no change")
    }

    @Test func lookForAndName() {
        #expect(PageWatchStatus.lookFor(watch()) == "price below $100")
        #expect(PageWatchStatus.lookFor(watch(lookFor: "")) == "Any change")
        #expect(PageWatchStatus.name(watch()) == "Sneakers")
        #expect(PageWatchStatus.name(watch(title: "")) == "shop.example.com")
    }

    @Test func aFailedCheckSaysWhy() {
        let lines: [(PageWatchFailure?, String)] = [
            (nil, "Couldn't load the page"), (.load, "Couldn't load the page"), (.signIn, "The page asked to sign in"),
            (.errorStatus, "The page answered with an error"), (.notAllowed, "The page led somewhere Cra doesn't watch"),
            (.model, "Couldn't judge a change"), (.timeout, "The check took too long"),
        ]
        for (reason, words) in lines {
            let checked = now.addingTimeInterval(-300)
            let w = PageWatch(url: "https://shop.example.com/p/1", title: "Sneakers", createdAt: checked, lastCheckedAt: checked,
                              failures: 1, history: [PageWatchEvent(checkedAt: checked, outcome: .failed, reason: reason)])
            #expect(PageWatchStatus.line(for: w, now: now) == "\(words) 5 minutes ago")
        }
    }
}
