import Foundation
import CraCore
import Testing

/// On-device translation on the Mac (GitHub #1201): Apple's Translation framework on macOS 15 and later,
/// Chromium (Google) on macOS 14 and for a pair Apple can't translate.
struct OnDeviceTranslationTests {
    @Test(.bug("https://github.com/crabrowser/cra/issues/1201"))
    func translatesOnTheMacFromMacOS15() {
        #expect(OnDeviceTranslation.engine(macOS: 15, source: "ru", target: "en", availability: .installed) == .onDevice)
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "fr", target: "en", availability: .installed) == .onDevice)
        // Not downloaded yet: the system asks to download the languages, the page stays on the Mac.
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "ja", target: "en", availability: .supported) == .onDevice)
    }

    /// Victor's decision (4 Dec 2026): macOS 14 keeps today's translation.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1201"))
    func macOS14KeepsChromiumsTranslation() {
        #expect(OnDeviceTranslation.engine(macOS: 14, source: "ru", target: "en", availability: nil) == .chromium)
        #expect(OnDeviceTranslation.engine(macOS: 14, source: "ru", target: "en", availability: .installed) == .chromium)
    }

    /// Victor's decision (4 Dec 2026): a pair Apple can't translate falls back to Google.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1201"))
    func aPairAppleCantTranslateFallsBackToChromium() {
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "cy", target: "en", availability: .unsupported) == .chromium)
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "und", target: "en", availability: nil) == .chromium)
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "en", target: "en", availability: .installed) == .chromium)
    }

    /// Settings ▸ Privacy ▸ "Translate with Google" (#1311): on, Google translates even what Apple has installed; off by
    /// default, so page text stays on the Mac.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1311"))
    func translateWithGoogleSendsEveryPageToChromium() throws {
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "ru", target: "en", availability: .installed, google: true) == .chromium)
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "ru", target: "en", availability: .installed, google: false) == .onDevice)
        #expect(!AppSettings().translateWithGoogle)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.translateWithGoogle)
        var s = AppSettings()
        s.translateWithGoogle = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).translateWithGoogle)
    }

    /// A page Chromium translated goes on with Chromium (its Show Original, its next language).
    @Test(.bug("https://github.com/crabrowser/cra/issues/1201"))
    func aPageChromiumTranslatedStaysWithChromium() {
        #expect(OnDeviceTranslation.engine(macOS: 26, source: "ru", target: "de", availability: .installed,
                                           chromiumTranslated: true) == .chromium)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1201"))
    func namesChromiumsLanguagesAsAppleDoes() {
        #expect(OnDeviceTranslation.appleLanguage("zh-CN") == "zh-Hans")
        #expect(OnDeviceTranslation.appleLanguage("zh-TW") == "zh-Hant")
        #expect(OnDeviceTranslation.appleLanguage("iw") == "he")
        #expect(OnDeviceTranslation.appleLanguage("tl") == "fil")
        #expect(OnDeviceTranslation.appleLanguage("pt-BR") == "pt-BR")
        #expect(OnDeviceTranslation.appleLanguage("und") == nil)
    }

    /// Arc's UI reads the page as translated while it shows Cra's translation, whatever Chromium pushes.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1201"))
    func arcsUIShowsATranslationMadeOnTheMac() {
        let chromium = PageTranslation(url: "https://example.ru/", source: "ru", current: "ru", target: "en", available: true, step: .offer)
        let pending = OnDeviceTranslation.state(chromium, page: .init(url: "https://example.ru/", target: "en", pending: true))
        #expect(pending.pending && !pending.translated && pending.offersTranslation)

        let page = OnDeviceTranslation.Page(url: "https://example.ru/", target: "en", pending: false)
        let done = OnDeviceTranslation.finished(chromium, page: page, succeeded: true)
        #expect(done.translated && done.current == "en" && done.step == .translated)
        #expect(done.toast == "Translated to English")
        #expect(done.primaryButton == "Use Original")
        #expect(done.prompt == "Translated from Russian.")

        // A later push from Chromium (it never saw the translation) doesn't undo it.
        var pushed = chromium
        pushed.step = nil
        #expect(OnDeviceTranslation.state(pushed, page: page).translated)
        // Another address is another page.
        pushed.url = "https://example.ru/next"
        #expect(!OnDeviceTranslation.state(pushed, page: page).translated)
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1201"))
    func aFailedTranslationGetsArcsErrorToast() {
        let chromium = PageTranslation(url: "https://example.ru/", source: "ru", current: "ru", target: "en", available: true)
        let failed = OnDeviceTranslation.finished(chromium, page: .init(url: chromium.url, target: "en", pending: true), succeeded: false)
        #expect(!failed.translated && failed.toast == "Translation error (translation)")
    }

    /// GitHub #2393: with Russian and English already on the Mac, Translate put up the system's download pop-up,
    /// failed, and left a pop-up that couldn't be closed. Languages that are there need no view, so nothing can pop up.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2393"))
    func languagesOnTheMacTranslateWithoutAPopUp() {
        #expect(OnDeviceTranslation.session(macOS: 26, ready: true, availability: .installed) == .installed)
        #expect(OnDeviceTranslation.session(macOS: 27, ready: true, availability: .installed) == .installed)
        // The session itself knows best: ready is enough, whatever the availability said a moment before.
        #expect(OnDeviceTranslation.session(macOS: 26, ready: true, availability: .supported) == .installed)
    }

    /// GitHub #2393: a language that is missing is still asked for, and only asked for: the page's words never go
    /// through the session that can open a pop-up.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2393"))
    func aMissingLanguageIsDownloadedBeforeTheWordsGo() {
        #expect(OnDeviceTranslation.session(macOS: 26, ready: false, availability: .supported) == .downloadThenInstalled)
        #expect(OnDeviceTranslation.session(macOS: 26, ready: false, availability: nil) == .downloadThenInstalled)
    }

    /// GitHub #2393: the languages were on the reporter's Mac and the system still wanted to ask. A session that says it
    /// isn't ready is tried first; the system asks only if that one says a language is missing.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/2393"))
    func installedLanguagesAreTriedBeforeTheSystemAsks() async throws {
        struct Missing: Error {}
        struct Other: Error {}
        #expect(OnDeviceTranslation.session(macOS: 26, ready: false, availability: .installed) == .installed)
        func steps(_ failures: [Error]) async -> (steps: [String], translated: Bool) {
            var steps: [String] = [], failures = failures
            let words = try? await OnDeviceTranslation.translate(
                with: .installed, missing: { $0 is Missing },
                installed: { steps.append("installed"); if !failures.isEmpty { throw failures.removeFirst() }; return [] },
                download: { steps.append("download") }, hosted: { _ in steps.append("hosted"); return [] })
            return (steps, words != nil)
        }
        let there = await steps([]), missing = await steps([Missing()]), other = await steps([Other()])
        #expect(there.steps == ["installed"] && there.translated)
        #expect(missing.steps == ["installed", "download", "installed"] && missing.translated)
        #expect(other.steps == ["installed"] && !other.translated)
    }

    /// GitHub #2393: macOS 15 has only the hosted session, which asks for a download only when a language is missing.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2393"))
    func macOS15AsksOnlyForAMissingLanguage() {
        #expect(OnDeviceTranslation.session(macOS: 15, ready: false, availability: .installed) == .hosted(asks: false))
        #expect(OnDeviceTranslation.session(macOS: 15, ready: false, availability: .supported) == .hosted(asks: true))
        #expect(OnDeviceTranslation.session(macOS: 15, ready: false, availability: nil) == .hosted(asks: true))
    }

    /// GitHub #2393: what each session does, in order. Only macOS 15's puts the words through one that can pop up.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/2393"))
    func theWordsGoThroughTheSessionThatWasChosen() async throws {
        func steps(_ session: OnDeviceTranslation.Session) async throws -> [String] {
            var steps: [String] = []
            _ = try await OnDeviceTranslation.translate(with: session, installed: { steps.append("installed"); return [] },
                                                        download: { steps.append("download") },
                                                        hosted: { steps.append("hosted asks=\($0)"); return [] })
            return steps
        }
        #expect(try await steps(.installed) == ["installed"])
        #expect(try await steps(.downloadThenInstalled) == ["download", "installed"])
        #expect(try await steps(.hosted(asks: false)) == ["hosted asks=false"])
        #expect(try await steps(.hosted(asks: true)) == ["hosted asks=true"])
    }

    /// GitHub #2393: a language that was only just downloaded is waited for, but not for ever.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/2393"))
    func aFreshDownloadIsWaitedFor() async throws {
        func pauses(readyAfter: Int) async throws -> Int {
            var pauses = 0
            _ = try await OnDeviceTranslation.translate(with: .downloadThenInstalled, ready: { pauses >= readyAfter }, pause: { pauses += 1 },
                                                        installed: { [] }, download: {}, hosted: { _ in [] })
            return pauses
        }
        #expect(try await pauses(readyAfter: 0) == 0)
        #expect(try await pauses(readyAfter: 3) == 3)
        #expect(try await pauses(readyAfter: 100) == 20)
    }

    /// GitHub #2393: a download that was turned down ends the translation.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/2393"))
    func aDownloadTurnedDownTranslatesNothing() async {
        struct TurnedDown: Error {}
        var translated = false
        await #expect(throws: TurnedDown.self) {
            _ = try await OnDeviceTranslation.translate(with: .downloadThenInstalled, installed: { translated = true; return [] },
                                                        download: { throw TurnedDown() }, hosted: { _ in [] })
        }
        #expect(!translated)
    }

    /// The answers come in any order and reach the page in parts; the end has every text in its place.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/1311"))
    func translationsLandInTheirPlaces() async throws {
        var parts: [[Int: String]] = []
        let out = try await OnDeviceTranslation.collect(["a", "b", "c"], now: { 0 }, progress: { parts.append($0) }) { batch in
            AsyncStream<(index: Int, text: String)> { stream in
                // Nothing for 1, and an index the page doesn't have.
                for index in batch.reversed() where index != 1 { stream.yield((index, "\(index)!")) }
                stream.yield((9, "?"))
                stream.finish()
            }
        }
        #expect(out == ["0!", "b", "2!"])
        #expect(parts == [[2: "2!"], [0: "0!"]])
    }

    /// GitHub #2393: the page hears once how the translation ended, a failure included, so it never stays pending.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/2393"))
    func theEndIsReportedOnce() async {
        struct Failed: Error {}
        func ending(_ work: @escaping () async throws -> [String]) async -> (words: [String]?, failures: Int) {
            var failures = 0
            let words = await withCheckedContinuation { ended in
                OnDeviceTranslation.report(done: { ended.resume(returning: $0) }, failed: { _ in failures += 1 }, work)
            }
            return (words, failures)
        }
        let good = await ending { ["Hello"] }
        #expect(good.words == ["Hello"] && good.failures == 0)
        let bad = await ending { throw Failed() }
        #expect(bad.words == nil && bad.failures == 1)
    }

    /// GitHub #2393: SwiftUI's second run of the same task neither works nor answers (a second answer ends the app).
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/2393"))
    func onlyTheFirstRunAnswers() async throws {
        struct Failed: Error {}
        var runs = 0
        let answer: Int = try await withCheckedThrowingContinuation { continuation in
            let first = OnDeviceTranslation.FirstRun(continuation)
            Task { @MainActor in
                await first.run { runs += 1; return 1 }
                await first.run { runs += 1; return 2 }
            }
        }
        #expect(answer == 1)
        await #expect(throws: Failed.self) {
            let _: Int = try await withCheckedThrowingContinuation { continuation in
                let first = OnDeviceTranslation.FirstRun(continuation)
                Task { @MainActor in await first.run { throw Failed() } }
            }
        }
        #expect(runs == 1)
    }

    /// GitHub #2131: a selection's popover closed while Apple was still asked, before its view ran and while it did. The
    /// wait ends at once, and an answer that comes later is dropped.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/2131"))
    func aCancelledRunStopsWaiting() async {
        var first: OnDeviceTranslation.FirstRun<Int>?, runs = 0
        for started in [false, true] {
            await #expect(throws: CancellationError.self) {
                let _: Int = try await withCheckedThrowingContinuation { continuation in
                    let run = OnDeviceTranslation.FirstRun(continuation)
                    first = run
                    Task { @MainActor in
                        if started { await run.run { runs += 1; run.cancel(); return 1 } } else { run.cancel() }
                    }
                }
            }
        }
        await first?.run { runs += 1; return 2 }
        #expect(runs == 1)
    }

    /// GitHub #2131: a popover that closed hears nothing more, neither words nor a failure.
    @MainActor
    @Test(.bug("https://github.com/crabrowser/cra/issues/2131"))
    func aCancelledTranslationReportsNothing() async {
        var worked = 0, heard = 0
        let before = OnDeviceTranslation.report(done: { _ in heard += 1 }, failed: { _ in heard += 1 }) { worked += 1; return [] }
        before.cancel()
        await before.value
        #expect(worked == 0 && heard == 0)
        var during: Task<Void, Never>?
        during = OnDeviceTranslation.report(done: { _ in heard += 1 }, failed: { _ in heard += 1 }) { worked += 1; during?.cancel(); return ["x"] }
        await during?.value
        #expect(worked == 1 && heard == 0)
    }
}
