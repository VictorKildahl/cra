import AppKit
import SwiftUI
import Translation

/// Apple's Translation framework for page translation on the Mac (#1201; OnDeviceTranslation decides when).
/// The framework hands out sessions only through SwiftUI's `.translationTask`, which also asks to download a
/// language the Mac doesn't have yet, so a session runs from a 1 pt view in the page's window (as the iPhone
/// app's TranslationRunner does). Scenarios set CRA_TEST_FAKE_TRANSLATE=1: capitals stand in for another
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
            let status = await LanguageAvailability().status(from: Locale.Language(identifier: from), to: Locale.Language(identifier: to))
            switch status {
            case .installed: done(.installed)
            case .supported: done(.supported)
            case .unsupported: done(.unsupported)
            @unknown default: done(nil)
            }
        }
    }

    /// `texts` translated in order, or nil when it failed (or the download was turned down). `progress` gets the
    /// translations in parts as Apple hands them over (index → translation; TranslationFlush says when), so the page
    /// can show them before the last is in (#1311); `done` comes after the last part.
    static func translate(_ texts: [String], from source: String, to target: String, in view: NSView?,
                          progress: @escaping ([Int: String]) -> Void = { _ in },
                          done: @escaping ([String]?) -> Void) {
        if isFake { return fakeTranslate(texts, progress: progress, done: done) }
        guard #available(macOS 15.0, *), let view,
              let from = OnDeviceTranslation.appleLanguage(source), let to = OnDeviceTranslation.appleLanguage(target) else { return done(nil) }
        var host: NSView?
        let finish: ([String]?) -> Void = { result in
            DispatchQueue.main.async {
                host?.removeFromSuperview()
                host = nil
                done(result)
            }
        }
        let task = TranslationTaskView(configuration: .init(source: Locale.Language(identifier: from), target: Locale.Language(identifier: to))) { session in
            do {
                try await session.prepareTranslation()
                var out = texts
                var flush = TranslationFlush()
                // translate(batch:) hands each text over as it is done; translations(from:) waited for the whole
                // batch, a quarter of a second for each short text, before the page showed any (#1311).
                for batch in MobileTranslate.batches(texts) {
                    let requests = batch.map { TranslationSession.Request(sourceText: texts[$0], clientIdentifier: String($0)) }
                    for try await response in session.translate(batch: requests) {
                        guard let id = response.clientIdentifier, let index = Int(id) else { continue }
                        out[index] = response.targetText
                        if let part = flush.add(index, response.targetText, now: ProcessInfo.processInfo.systemUptime) {
                            DispatchQueue.main.async { progress(part) }
                        }
                    }
                }
                let rest = flush.finish()
                if !rest.isEmpty { DispatchQueue.main.async { progress(rest) } }
                finish(out)
            } catch {
                CraLog.note("translate on the Mac failed: \(error.localizedDescription)")
                finish(nil)
            }
        }
        let hosting = NSHostingView(rootView: task)
        hosting.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
        view.addSubview(hosting)
        host = hosting
    }

    /// Translates a selected string on the Mac via `TranslationSession` (macOS 15+, #2131),
    /// auto-detecting the source language and translating into the Mac's preferred language.
    /// Nothing leaves the Mac. Returns a cancellation closure that tears down the host view early
    /// if the popover closes while translation is in flight.
    @discardableResult
    static func translateSelection(_ text: String, in view: NSView?, done: @escaping (String?) -> Void) -> () -> Void {
        if isFake {
            done(text.uppercased())
            return {}
        }
        guard #available(macOS 15.0, *), let view else {
            done(nil)
            return {}
        }
        let target = SelectionTranslation.targetLanguage(preferredLanguages: Locale.preferredLanguages)
        var host: NSView?
        var finished = false
        let finish: (String?) -> Void = { result in
            DispatchQueue.main.async {
                guard !finished else { return }
                finished = true
                host?.removeFromSuperview()
                host = nil
                done(result)
            }
        }
        let task = TranslationTaskView(configuration: .init(source: nil, target: Locale.Language(identifier: target))) { session in
            do {
                try await session.prepareTranslation()
                let response = try await session.translate(text)
                finish(response.targetText)
            } catch {
                CraLog.note("selection translate on the Mac failed: \(error.localizedDescription)")
                finish(nil)
            }
        }
        let hosting = NSHostingView(rootView: task)
        hosting.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
        view.addSubview(hosting)
        host = hosting
        return {
            finished = true
            host?.removeFromSuperview()
            host = nil
        }
    }
}

extension OnDeviceTranslator {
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

@available(macOS 15.0, *)
private struct TranslationTaskView: View {
    let configuration: TranslationSession.Configuration
    let work: (TranslationSession) async -> Void

    var body: some View {
        Color.clear.translationTask(configuration) { session in await work(session) }
    }
}
