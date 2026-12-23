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

        public init(targetID: String, extensionID: String, kind: Kind) {
            self.targetID = targetID
            self.extensionID = extensionID
            self.kind = kind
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
            return Target(targetID: id, extensionID: host, kind: kind)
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
