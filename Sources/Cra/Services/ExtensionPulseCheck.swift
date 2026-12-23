import CraEngine
import Foundation

/// Asks every running extension background for `1`, for the log when a page won't load and for Export Diagnostics (#1766).
@MainActor
enum ExtensionPulseCheck {
    private static var turns = ExtensionPulse.Turns()

    /// A page on screen is still loading long after it was opened: the log names the extensions that don't answer.
    static func noteForStalledPage() {
        guard turns.begin(at: Date()) else { return }
        run { results in
            let silent = results.filter { $0.answer == .none }
            for r in silent { CraLog.note(line(r)) }
            turns.end(foundOne: !silent.isEmpty, at: Date())
        }
    }

    /// Every background's answer.
    static func report(_ done: @escaping ([String]) -> Void) {
        run { done($0.map(line)) }
    }

    private typealias Result = (target: ExtensionPulse.Target, answer: ExtensionPulse.Answer)

    private static func line(_ r: Result) -> String {
        let name = ExtensionStore.shared.entries.first { $0.extensionID == r.target.extensionID }?.name
        return ExtensionPulse.line(r.target, name: name, answer: r.answer)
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
