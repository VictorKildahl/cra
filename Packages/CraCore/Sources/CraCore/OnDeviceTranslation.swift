import Foundation

/// On-device translation on the Mac (GitHub #1201). Arc's translate UI stays (#310), and so does Chromium's
/// language detection, but on macOS 15 and later the page's words are translated on the Mac by Apple's
/// Translation framework instead of being sent to Google, as the iPhone app does (`MobileTranslate` has the
/// scripts both use). Chromium (Google) still translates on macOS 14, and for a pair of languages Apple
/// can't translate (Victor's call, 4 Dec 2026).
public enum OnDeviceTranslation {
    public enum Engine: Equatable, Sendable {
        /// Apple's Translation framework, on the Mac.
        case onDevice
        /// Chromium's translate, which sends the page's text to Google.
        case chromium
    }

    /// What Apple's `LanguageAvailability` says about a pair of languages.
    public enum Availability: Equatable, Sendable {
        /// Ready to translate.
        case installed
        /// Apple translates it once the languages are downloaded (the system asks first).
        case supported
        case unsupported
    }

    /// The first macOS whose Translation framework hands out sessions to an app (SwiftUI's `.translationTask`).
    public static let firstMacOS = 15

    /// Who translates the page. `availability` is nil when Apple wasn't asked (macOS 14, or a language
    /// Apple has no name for). A page Chromium already translated goes on with Chromium, so its
    /// Show Original and its next language stay Chromium's.
    /// `google`: Settings ▸ Privacy ▸ "Translate with Google" (#1311, Victor's yes, 7 Dec 2026). Off by default; on,
    /// every page goes to Chromium's Google Translate, which is faster on a long page but sends its text to Google.
    public static func engine(macOS: Int, source: String, target: String, availability: Availability?,
                              chromiumTranslated: Bool = false, google: Bool = false) -> Engine {
        guard !google, macOS >= firstMacOS, !chromiumTranslated,
              let from = appleLanguage(source), let to = appleLanguage(target), from != to else { return .chromium }
        switch availability {
        case .installed?, .supported?: return .onDevice
        case .unsupported?, nil: return .chromium
        }
    }

    /// How a page gets its session with Apple's translator (GitHub #2393).
    public enum Session: Equatable, Sendable {
        /// Straight from the framework, for languages already on the Mac: no view, so no system pop-up can open. The
        /// system asks for a download only if this session then says a language isn't there.
        case installed
        /// The system asks to download the languages first; the words then go through `installed`.
        case downloadThenInstalled
        /// From SwiftUI's `.translationTask`, which macOS 15 has only. `asks`: the system may ask for a download first.
        case hosted(asks: Bool)
    }

    /// The first macOS that hands out a session for installed languages without a view
    /// (`TranslationSession(installedSource:target:)`).
    public static let firstMacOSWithInstalledSession = 26

    /// The session to translate with. A hosted session put up the system's download pop-up for languages that were
    /// already there, failed, and left a second pop-up nothing could close (#2393), so words go through one only where
    /// macOS has no other. Either word is enough: `availability`, or `ready`, what the installed session says of itself.
    /// The reporter's Mac had the languages and still asked, so "not ready" alone never brings the pop-up back.
    public static func session(macOS: Int, ready: Bool, availability: Availability?) -> Session {
        guard macOS >= firstMacOSWithInstalledSession else { return .hosted(asks: availability != .installed) }
        return ready || availability == .installed ? .installed : .downloadThenInstalled
    }

    /// The page's words through `session` (#2393). `installed` and `hosted` translate with that kind of session;
    /// `download` only asks the system for the languages, and throws when it is turned down. A language that was only
    /// just downloaded gets ten seconds to be `ready`; `pause` waits half a second. `missing`: the error means a
    /// language isn't on the Mac after all, the one failure that is followed by a download.
    @MainActor
    public static func translate(with session: Session, ready: () async -> Bool = { true },
                                 pause: () async throws -> Void = { try await Task.sleep(for: .milliseconds(500)) },
                                 missing: (Error) -> Bool = { _ in false },
                                 installed: () async throws -> [String], download: () async throws -> Void,
                                 hosted: (_ asks: Bool) async throws -> [String]) async throws -> [String] {
        switch session {
        case .installed:
            do { return try await installed() } catch where missing(error) {}
        case .downloadThenInstalled: break
        case .hosted(let asks): return try await hosted(asks)
        }
        try await download()
        for _ in 0..<20 {
            if await ready() { break }
            try await pause()
        }
        return try await installed()
    }

    /// Runs `work` and says how it ended: `done` gets the words, or nil after `failed` got the reason. Cancelling the
    /// task it returns stops the work, and then neither hears anything (a selection's popover that closed, #2131).
    @MainActor
    @discardableResult
    public static func report(done: @escaping ([String]?) -> Void, failed: @escaping (Error) -> Void,
                              _ work: @escaping () async throws -> [String]) -> Task<Void, Never> {
        Task { @MainActor in
            do {
                try Task.checkCancellation()
                let words = try await work()
                if !Task.isCancelled { done(words) }
            } catch {
                guard !Task.isCancelled else { return }
                failed(error)
                done(nil)
            }
        }
    }

    /// Answers a continuation once. SwiftUI runs `.translationTask` again when its view comes back, and answering a
    /// continuation twice ends the app: only the first run works and answers. `cancel` answers for a run that hasn't
    /// ended, or that never started because its view was gone first.
    @MainActor
    public final class FirstRun<Value> {
        private var waiting: CheckedContinuation<Value, Error>?
        private var started = false

        public init(_ continuation: CheckedContinuation<Value, Error>) { waiting = continuation }

        public func run(_ work: () async throws -> Value) async {
            guard !started, waiting != nil else { return }
            started = true
            do {
                answer(.success(try await work()))
            } catch {
                answer(.failure(error))
            }
        }

        public func cancel() { answer(.failure(CancellationError())) }

        private func answer(_ result: Result<Value, Error>) {
            waiting?.resume(with: result)
            waiting = nil
        }
    }

    /// `texts` translated in order, batch by batch (`MobileTranslate.batches`). `answers` starts a batch and hands over
    /// each text's index and translation as it is done; `progress` gets them in parts, as `TranslationFlush` says
    /// (#1311). A text with no answer stays as it was.
    @MainActor
    public static func collect<Answers: AsyncSequence>(
        _ texts: [String], now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        progress: ([Int: String]) -> Void, answers: ([Int]) -> Answers
    ) async throws -> [String] where Answers.Element == (index: Int, text: String) {
        var out = texts
        var flush = TranslationFlush()
        for batch in MobileTranslate.batches(texts) {
            for try await answer in answers(batch) where out.indices.contains(answer.index) {
                out[answer.index] = answer.text
                if let part = flush.add(answer.index, answer.text, now: now()) { progress(part) }
            }
        }
        let rest = flush.finish()
        if !rest.isEmpty { progress(rest) }
        return out
    }

    /// Apple's name (a BCP 47 identifier for `Locale.Language`) for a language as Chromium names it,
    /// nil for one Chromium couldn't tell ("und").
    public static func appleLanguage(_ chromium: String) -> String? {
        switch chromium {
        case "", "und": return nil
        case "zh-CN", "zh": return "zh-Hans"
        case "zh-TW", "zh-HK": return "zh-Hant"
        // Chromium's codes for languages that have newer ones.
        case "iw": return "he"
        case "jw": return "jv"
        case "tl": return "fil"
        case "no": return "nb"
        default: return chromium
        }
    }

    /// A page Cra translated on the Mac: the address it was translated at and the language it shows now.
    public struct Page: Equatable, Sendable {
        public var url: String
        public var target: String
        /// The words are still being translated (or the languages downloaded).
        public var pending: Bool

        public init(url: String, target: String, pending: Bool) {
            self.url = url
            self.target = target
            self.pending = pending
        }
    }

    /// The state Arc's translate UI draws: Chromium's, with a translation Cra made on the Mac on top while
    /// the page still shows it (Chromium knows nothing of it, so the states it pushes say "not translated").
    /// A page that went to another address shows Chromium's own state again.
    public static func state(_ chromium: PageTranslation, page: Page?) -> PageTranslation {
        guard let page, page.url == chromium.url else { return chromium }
        var state = chromium
        state.pending = page.pending
        state.translated = !page.pending
        state.current = page.pending ? chromium.source : page.target
        state.target = page.target
        if state.step == .reverted || state.step == .offer { state.step = nil }
        return state
    }

    /// The step a translation on the Mac reached, as Chromium's would report it, for Arc's toasts:
    /// translated, or Arc's error toast with Chromium's "translation" error.
    public static func finished(_ chromium: PageTranslation, page: Page, succeeded: Bool) -> PageTranslation {
        if succeeded {
            var state = Self.state(chromium, page: Page(url: page.url, target: page.target, pending: false))
            state.step = .translated
            return state
        }
        var state = chromium
        state.step = .error
        state.error = 6
        return state
    }
}
