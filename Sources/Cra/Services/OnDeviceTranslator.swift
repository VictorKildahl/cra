import AppKit
import SwiftUI
import Translation

/// Apple's Translation framework for page translation on the Mac (#1201; OnDeviceTranslation decides when).
/// The framework hands out sessions only through SwiftUI's `.translationTask`, which also asks to download a
/// language the Mac doesn't have yet, so a session runs from a 1 pt view in the page's window (as the iPhone
/// app's TranslationRunner does). Scenarios set CRA_TEST_FAKE_TRANSLATE=1: capitals stand in for another
/// language, every pair counts as installed, and no model is needed. CRA_TEST_CHROMIUM_TRANSLATE=1 asks Apple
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

    /// `texts` translated in order, or nil when it failed (or the download was turned down).
    static func translate(_ texts: [String], from source: String, to target: String, in view: NSView?,
                          done: @escaping ([String]?) -> Void) {
        if isFake { return done(texts.map { $0.uppercased() }) }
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
                for batch in MobileTranslate.batches(texts) {
                    let requests = batch.map { TranslationSession.Request(sourceText: texts[$0], clientIdentifier: String($0)) }
                    for response in try await session.translations(from: requests) {
                        if let id = response.clientIdentifier, let index = Int(id) { out[index] = response.targetText }
                    }
                }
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
}

@available(macOS 15.0, *)
private struct TranslationTaskView: View {
    let configuration: TranslationSession.Configuration
    let work: (TranslationSession) async -> Void

    var body: some View {
        Color.clear.translationTask(configuration) { session in await work(session) }
    }
}
