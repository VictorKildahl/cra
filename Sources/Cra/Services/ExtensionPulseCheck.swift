import CraEngine
import Foundation

/// Asks every running extension background for `1`, for the log when a page won't load and for Export Diagnostics, and
/// restarts one that holds the page and has stopped answering (#1766).
@MainActor
enum ExtensionPulseCheck {
    private static var turns = ExtensionPulse.Turns()
    private static var restarts = ExtensionPulse.Restarts()

    /// `browser`'s page is on screen and still loading long after it was opened: the log names the extensions that don't
    /// answer. One that still doesn't a while later, and can hold this page, is restarted if the page still waits.
    static func checkForStalledPage(_ browser: CraBrowser) {
        guard turns.begin(at: Date()) else { return }
        run { results in
            let silent = results.filter { $0.answer == .none }
            for r in silent { CraLog.note(line(r)) }
            guard silent.contains(where: { canHoldPages($0.target) }) else {
                turns.end(foundOne: !silent.isEmpty, at: Date())
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + ExtensionPulse.Restarts.patience) { [weak browser] in
                guard let browser, browser.isLoading else { turns.end(foundOne: true, at: Date()); return }
                run { again in
                    context(of: browser) { context in
                        turns.end(foundOne: true, at: Date())
                        guard browser.isLoading, !browser.isClosed else { return }
                        restart(first: silent.map(\.target), second: again.filter { $0.answer == .none }.map(\.target), for: browser, context: context)
                    }
                }
            }
        }
    }

    /// Off and on again in one go, as the switch in chrome://extensions does: nothing in between sees it turned off, so
    /// an extension shared between profiles stays on in all of them.
    private static func restart(first: [ExtensionPulse.Target], second: [ExtensionPulse.Target], for browser: CraBrowser, context: String?) {
        let path = browser.profilePath
        let profile = path.map { ($0 as NSString).lastPathComponent } ?? "Default"
        let holders = Set(second.filter(canHoldPages).map(\.extensionID))
        for id in restarts.pick(first: first, second: second, holders: holders, context: context, profile: profile, at: Date()) {
            let done = CraEngineRuntime.setExtensionEnabled(id, enabled: false, profilePath: path)
                && CraEngineRuntime.setExtensionEnabled(id, enabled: true, profilePath: path)
            CraLog.note("extension \(entry(id).map { $0.name + " " } ?? "")[\(id)] \(done ? "restarted" : "couldn't be restarted") in \(profile): a page waited and it didn't answer")
        }
    }

    /// The DevTools name of the page's profile; nil for an incognito page, whose context isn't its extensions'.
    private static func context(of browser: CraBrowser, _ done: @escaping (String?) -> Void) {
        guard !browser.isIncognito else { done(nil); return }
        browser.sendDevToolsMethod("Target.getTargetInfo", params: "{}") { result, _ in
            DispatchQueue.main.async {
                let info = result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                done((info?["targetInfo"] as? [String: Any])?["browserContextId"] as? String)
            }
        }
    }

    private static func canHoldPages(_ target: ExtensionPulse.Target) -> Bool {
        guard let folder = entry(target.extensionID)?.url,
              let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")) else { return false }
        return ExtensionPulse.canHoldPages(manifest: try? JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private static func entry(_ id: String) -> ExtensionStore.Entry? {
        ExtensionStore.shared.entries.first { $0.extensionID == id }
    }

    /// Every background's answer.
    static func report(_ done: @escaping ([String]) -> Void) {
        run { done($0.map(line)) }
    }

    private typealias Result = (target: ExtensionPulse.Target, answer: ExtensionPulse.Answer)

    private static func line(_ r: Result) -> String {
        ExtensionPulse.line(r.target, name: entry(r.target.extensionID)?.name, answer: r.answer)
    }

    private static func run(_ done: @escaping ([Result]) -> Void) {
        send("Target.getTargets", [:]) { result, _ in
            let targets = ExtensionPulse.targets(in: result?["targetInfos"] as? [[String: Any]] ?? [])
            var answers = [ExtensionPulse.Answer](repeating: .none, count: targets.count)
            let group = DispatchGroup()
            for (i, target) in targets.enumerated() {
                group.enter()
                ask(target) { answers[i] = $0; group.leave() }
            }
            group.notify(queue: .main) { done(zip(targets, answers).map { ($0, $1) }) }
        }
    }

    private static func ask(_ target: ExtensionPulse.Target, _ done: @escaping (ExtensionPulse.Answer) -> Void) {
        let start = DispatchTime.now().uptimeNanoseconds
        var session: String?
        var answered = false
        let finish: (ExtensionPulse.Answer) -> Void = { answer in
            guard !answered else { return }
            answered = true
            if let session { send("Target.detachFromTarget", ["sessionId": session]) { _, _ in } }
            done(answer)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + ExtensionPulse.timeout) { finish(.none) }
        send("Target.attachToTarget", ["targetId": target.targetID, "flatten": true]) { result, error in
            guard let id = result?["sessionId"] as? String else { finish(.failed(error ?? "no session")); return }
            session = id
            guard !answered else { send("Target.detachFromTarget", ["sessionId": id]) { _, _ in }; return }
            send("Runtime.evaluate", ["expression": "1", "returnByValue": true], session: id) { _, error in
                finish(error.map { .failed($0) } ?? .answered(ms: Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)))
            }
        }
    }

    private static func send(_ method: String, _ params: [String: Any], session: String? = nil,
                             _ done: @escaping ([String: Any]?, String?) -> Void) {
        let json = (try? JSONSerialization.data(withJSONObject: params)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        CraEngineRuntime.sendBrowserDevToolsMethod(method, params: json, sessionID: session) { result, error in
            DispatchQueue.main.async {
                done(result.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }, error)
            }
        }
    }
}
