import AppKit
import NaturalLanguage
import SwiftUI
import Translation

/// Apple's Translation framework for page translation on the Mac (#1201; OnDeviceTranslation decides when).
/// From macOS 26 the page's words go through a session for installed languages, which has no view and so can't open a
/// system pop-up (#2393; OnDeviceTranslation.session decides). macOS 15 hands out sessions only through SwiftUI's
/// `.translationTask`, which also asks to download a language the Mac doesn't have yet, so that one runs from a 1 pt
/// view in the page's window (as the iPhone app's TranslationRunner does).
///
/// Scenarios set CRA_TEST_FAKE_TRANSLATE=1: capitals stand in for another
/// language, every pair counts as installed, and no model is needed; CRA_TEST_FAKE_TRANSLATE_MS=<n> makes each text
/// take n ms, as Apple's do (about 250 on a short sentence, #1311). CRA_TEST_CHROMIUM_TRANSLATE=1 asks Apple
/// nothing, as on macOS 14, so a scenario reaches Chromium's translation (#310) without a download prompt.
@MainActor
enum OnDeviceTranslator {
    static var isFake: Bool { ProcessInfo.processInfo.environment["CRA_TEST_FAKE_TRANSLATE"] == "1" }
    static var isChromiumOnly: Bool { ProcessInfo.processInfo.environment["CRA_TEST_CHROMIUM_TRANSLATE"] == "1" }

    /// What Apple says about translating `source` to `target` (Chromium's codes), nil when it can't be asked.
    static func availability(from source: String, to target: String,
                             done: @escaping (OnDeviceTranslation.Availability?) -> Void) {
        guard let from = OnDeviceTranslation.appleLanguage(source), let to = OnDeviceTranslation.appleLanguage(target) else {
            return done(nil)
        }
        if isFake { return done(.installed) }
        guard !isChromiumOnly, #available(macOS 15.0, *) else { return done(nil) }
        Task { @MainActor in
            done(await availability(from: Locale.Language(identifier: from), to: Locale.Language(identifier: to)))
        }
    }

    @available(macOS 15.0, *)
    private static func availability(from source: Locale.Language, to target: Locale.Language) async -> OnDeviceTranslation.Availability? {
        switch await LanguageAvailability().status(from: source, to: target) {
        case .installed: return .installed
        case .supported: return .supported
        case .unsupported: return .unsupported
        @unknown default: return nil
        }
    }

    /// `texts` translated in order, or nil when it failed (or the download was turned down). `availability` is what
    /// Apple said about the pair. `progress` gets the translations in parts as Apple hands them over (index →
    /// translation; TranslationFlush says when), so the page can show them before the last is in (#1311); `done`
    /// comes after the last part.
    static func translate(_ texts: [String], from source: String, to target: String,
                          availability: OnDeviceTranslation.Availability?, in view: NSView?,
                          progress: @escaping ([Int: String]) -> Void = { _ in },
                          done: @escaping ([String]?) -> Void) {
        if isFake { return fakeTranslate(texts, progress: progress, done: done) }
        guard #available(macOS 15.0, *), let view,
              let from = OnDeviceTranslation.appleLanguage(source), let to = OnDeviceTranslation.appleLanguage(target) else { return done(nil) }
        let source = Locale.Language(identifier: from), target = Locale.Language(identifier: to)
        OnDeviceTranslation.report(done: done, failed: { CraLog.note("translate on the Mac failed: \($0.localizedDescription) (\(($0 as NSError).domain) \(($0 as NSError).code))") }) {
            try await translate(texts, from: source, to: target, availability: availability, in: view, progress: progress)
        }
    }

    @available(macOS 15.0, *)
    private static func translate(_ texts: [String], from source: Locale.Language, to target: Locale.Language,
                                  availability: OnDeviceTranslation.Availability?, in view: NSView, asks: @escaping () -> Void = {},
                                  progress: @escaping ([Int: String]) -> Void) async throws -> [String] {
        let macOS = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        var ready = false
        if #available(macOS 26.0, *) { ready = await TranslationSession(installedSource: source, target: target).isReady }
        let plan = OnDeviceTranslation.session(macOS: macOS, ready: ready, availability: availability)
        CraLog.note("translate session: \(plan), ready \(ready), availability \(availability.map { "\($0)" } ?? "unknown")")
        return try await OnDeviceTranslation.translate(with: plan, ready: {
            guard #available(macOS 26.0, *) else { return true }
            return await TranslationSession(installedSource: source, target: target).isReady
        }, missing: {
            guard #available(macOS 26.0, *) else { return false }
            return TranslationError.notInstalled ~= $0
        }) {
            guard #available(macOS 26.0, *) else { return texts }  // OnDeviceTranslation.session never says so there
            return try await run(texts, with: TranslationSession(installedSource: source, target: target), progress: progress)
        } download: {
            asks()
            try await hosted(from: source, to: target, in: view) { try await $0.prepareTranslation() }
        } hosted: { mayAsk in
            if mayAsk { asks() }
            return try await hosted(from: source, to: target, in: view) { session in
                if mayAsk { try await session.prepareTranslation() }
                return try await run(texts, with: session, progress: progress)
            }
        }
    }

    /// translate(batch:) hands each text over as it is done; translations(from:) waited for the whole batch, a quarter
    /// of a second for each short text, before the page showed any (#1311).
    @available(macOS 15.0, *)
    private static func run(_ texts: [String], with session: TranslationSession,
                            progress: @escaping ([Int: String]) -> Void) async throws -> [String] {
        try await OnDeviceTranslation.collect(texts, progress: progress) { batch in
            session.translate(batch: batch.map { .init(sourceText: texts[$0], clientIdentifier: String($0)) })
                .compactMap { answer in answer.clientIdentifier.flatMap(Int.init).map { (index: $0, text: answer.targetText) } }
        }
    }

    /// `work` with a session from a 1 pt view in `view`'s window, which stays until the work is over or cancelled.
    @available(macOS 15.0, *)
    private static func hosted<T>(from source: Locale.Language, to target: Locale.Language, in view: NSView,
                                  _ work: @escaping (TranslationSession) async throws -> T) async throws -> T {
        let host = SessionHost()
        defer { host.view?.removeFromSuperview() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let first = OnDeviceTranslation.FirstRun(continuation)
                host.cancel = { first.cancel() }
                let task = TranslationTaskView(configuration: .init(source: source, target: target)) { @MainActor session in
                    await first.run { try await work(session) }
                }
                let hosting = NSHostingView(rootView: task)
                hosting.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
                view.addSubview(hosting)
                host.view = hosting
            }
        } onCancel: {
            Task { @MainActor in host.cancel() }
        }
    }

    /// A selected text, translated on the Mac into its preferred language (#2131) the way a page is: with the installed
    /// session, so the system asks only for a language that is missing (#2393). SelectionTranslation.route decides from
    /// the text's language. The closure it returns stops the work and takes its view away, for a popover that closes
    /// first; `done` then hears nothing. `asks` comes just before the system may ask to download a language.
    @discardableResult
    static func translateSelection(_ text: String, in view: NSView?, asks: @escaping () -> Void = {},
                                   done: @escaping (SelectionTranslation.Answer) -> Void) -> () -> Void {
        let target = SelectionTranslation.targetLanguage(preferredLanguages: Locale.preferredLanguages)
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let from: String
        switch SelectionTranslation.route(detected: recognizer.dominantLanguage?.rawValue, target: target) {
        case .translate(let language): from = language
        case .alreadyIn(let language): done(.alreadyIn(language)); return {}
        case .unknownLanguage: done(.unknownLanguage); return {}
        }
        if isFake {
            if let seconds = fakeAsks, let view { return fakeDownload(seconds, in: view, asks: asks) { done(.translated(text.uppercased())) } }
            done(.translated(text.uppercased()))
            return {}
        }
        guard #available(macOS 15.0, *), let view else {
            done(.failed)
            return {}
        }
        let work = OnDeviceTranslation.report(done: { done(($0?.first).map { .translated($0) } ?? .failed) },
                                              failed: { CraLog.note("selection translate on the Mac failed: \($0.localizedDescription)") }) {
            let source = Locale.Language(identifier: from), target = Locale.Language(identifier: target)
            let availability = await availability(from: source, to: target)
            try Task.checkCancellation()
            guard SelectionTranslation.canTranslate(availability) else { throw TranslationError.unsupportedLanguagePairing }
            return try await translate([text], from: source, to: target, availability: availability, in: view, asks: asks, progress: { _ in })
        }
        return { work.cancel() }
    }
}

extension OnDeviceTranslator {
    /// CRA_TEST_FAKE_TRANSLATE_ASKS=<s>: a language has to be downloaded first, which takes s seconds.
    fileprivate static var fakeAsks: Double? { ProcessInfo.processInfo.environment["CRA_TEST_FAKE_TRANSLATE_ASKS"].flatMap(Double.init) }

    /// The system's question, for the scenarios: a sheet over the page's window, gone a moment after `done`. It goes, and
    /// nothing is translated, when the closure it returns is called, as the real one does with the view it is asked from.
    fileprivate static func fakeDownload(_ seconds: Double, in view: NSView, asks: @escaping () -> Void, done: @escaping () -> Void) -> () -> Void {
        asks()
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 260), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        view.window?.beginSheet(sheet)
        CraLog.note("translate download: asked")
        let end = DispatchWorkItem {
            CraLog.note("translate download: done")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { sheet.sheetParent?.endSheet(sheet) }
            done()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: end)
        return {
            guard !end.isCancelled, sheet.sheetParent != nil else { return }
            end.cancel()
            sheet.sheetParent?.endSheet(sheet)
            CraLog.note("translate download: taken away")
        }
    }

    /// Capitals for the scenarios, in parts as Apple's come when CRA_TEST_FAKE_TRANSLATE_MS asks each text to take time.
    fileprivate static func fakeTranslate(_ texts: [String], progress: @escaping ([Int: String]) -> Void,
                                          done: @escaping ([String]?) -> Void) {
        let out = texts.map { $0.uppercased() }
        guard let ms = ProcessInfo.processInfo.environment["CRA_TEST_FAKE_TRANSLATE_MS"].flatMap(Int.init), ms > 0 else { return done(out) }
        Task { @MainActor in
            var flush = TranslationFlush()
            for (index, text) in out.enumerated() {
                try? await Task.sleep(for: .milliseconds(ms))
                if let part = flush.add(index, text, now: ProcessInfo.processInfo.systemUptime) { progress(part) }
            }
            let rest = flush.finish()
            if !rest.isEmpty { progress(rest) }
            done(out)
        }
    }
}

/// The view a hosted session runs from, and what ends its work early.
@MainActor
private final class SessionHost {
    var view: NSView?
    var cancel: () -> Void = {}
}

@available(macOS 15.0, *)
private struct TranslationTaskView: View {
    let configuration: TranslationSession.Configuration
    let work: (TranslationSession) async -> Void

    var body: some View {
        Color.clear.translationTask(configuration) { session in await work(session) }
    }
}
