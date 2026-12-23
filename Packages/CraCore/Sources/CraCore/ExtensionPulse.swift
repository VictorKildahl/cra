import Foundation

/// Whether each extension's background page or service worker still answers. One with a blocking webRequest listener
/// that doesn't holds every page of its profile, and nothing on screen says which one it is (#1766).
public enum ExtensionPulse {
    public static let timeout: TimeInterval = 3

    public enum Kind: String, Sendable {
        case backgroundPage = "background_page"
        case serviceWorker = "service_worker"

        var label: String { self == .backgroundPage ? "background page" : "service worker" }
    }

    public struct Target: Equatable, Sendable {
        public var targetID: String
        public var extensionID: String
        public var kind: Kind
        /// The profile it runs in, as Chromium's DevTools names it (`browserContextId`).
        public var contextID: String?

        public init(targetID: String, extensionID: String, kind: Kind, contextID: String? = nil) {
            self.targetID = targetID
            self.extensionID = extensionID
            self.kind = kind
            self.contextID = contextID
        }
    }

    public enum Answer: Equatable, Sendable {
        case answered(ms: Int)
        case none
        case failed(String)
    }

    /// The backgrounds that run now, from Target.getTargets. A stopped service worker has no target.
    public static func targets(in infos: [[String: Any]]) -> [Target] {
        infos.compactMap { info in
            guard let id = info["targetId"] as? String, let kind = (info["type"] as? String).flatMap(Kind.init),
                  let url = (info["url"] as? String).flatMap(URL.init(string:)), url.scheme == "chrome-extension",
                  let host = url.host else { return nil }
            return Target(targetID: id, extensionID: host, kind: kind, contextID: info["browserContextId"] as? String)
        }
    }

    public static func line(_ target: Target, name: String?, answer: Answer) -> String {
        let what: String
        switch answer {
        case .answered(let ms): what = "answered in \(ms) ms"
        case .none: what = "no answer in \(Int(timeout)) s (busy or hung)"
        case .failed(let error): what = "couldn't be asked (\(error))"
        }
        return "extension \(name.map { $0 + " " } ?? "")[\(target.extensionID)] \(target.kind.label): \(what)"
    }

    /// Whether an extension's manifest lets it hold a page's requests until it has answered. Only Manifest V2 has it.
    public static func canHoldPages(manifest: [String: Any]?) -> Bool {
        (manifest?["manifest_version"] as? Int) == 2
            && (manifest?["permissions"] as? [Any] ?? []).contains { $0 as? String == "webRequestBlocking" }
    }

    /// Which hung extensions Cra turns off and on again, so the pages they hold load (#1766). An extension that is only
    /// busy, as an ad blocker reading its lists, gets `patience` to come back.
    public struct Restarts: Sendable {
        /// Between the check that found it silent and the one that must find it silent still.
        public static let patience: TimeInterval = 10
        /// One that hangs again right away isn't restarted over and over.
        public static let interval: TimeInterval = 600

        private var last: [String: Date] = [:]

        public init() {}

        /// The background pages silent in both checks that can hold the waiting page: in its profile, and with the
        /// permission for it (`holders`). An incognito page has a context of its own, so `context` is nil for it.
        public mutating func pick(first: [Target], second: [Target], holders: Set<String>, context: String?, profile: String,
                                  at now: Date) -> [String] {
            let ids = Set(second.filter { t in
                t.kind == .backgroundPage && holders.contains(t.extensionID) && first.contains { $0.targetID == t.targetID }
                    && (context == nil || t.contextID == nil || t.contextID == context)
            }.map(\.extensionID)).filter { id in
                last["\(profile)/\(id)"].map { now.timeIntervalSince($0) >= Self.interval } ?? true
            }
            for id in ids { last["\(profile)/\(id)"] = now }
            return ids.sorted()
        }
    }

    /// When a page that won't load gets the extensions checked: one check at a time, and none for a minute after one
    /// that named an extension, as every stalled page would name it again.
    public struct Turns: Sendable {
        private var running = false
        private var foundOneAt: Date?

        public init() {}

        public mutating func begin(at now: Date) -> Bool {
            if running { return false }
            if let foundOneAt, now.timeIntervalSince(foundOneAt) < 60 { return false }
            running = true
            return true
        }

        public mutating func end(foundOne: Bool, at now: Date) {
            running = false
            if foundOne { foundOneAt = now }
        }
    }
}
