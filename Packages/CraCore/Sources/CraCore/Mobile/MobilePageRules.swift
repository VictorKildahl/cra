import Foundation

/// The added lists' scriptlets and procedural hiding as the iPhone's pages run them (#2641), by the Mac's own page
/// scripts (resources/blocklist): the scriptlets as a user script before the page's own scripts in every frame, the
/// procedural hiding once a page commits, in a world of Cra's own.
public struct MobilePageRules: Equatable, Sendable {
    /// One added list's lines (`ListPageRules.lines`), with whether its `trusted-` scriptlets and `:style()` run.
    public struct List: Equatable, Sendable {
        public var lines: [String]
        public var trusted: Bool

        public init(lines: [String], trusted: Bool) {
            self.lines = lines
            self.trusted = trusted
        }
    }

    public private(set) var scriptlets = ScriptletTable()
    public private(set) var procedural = ProceduralTable()

    public init(lists: [List] = []) {
        for list in lists {
            scriptlets.add(lines: list.lines, trusted: list.trusted)
            procedural.add(lines: list.lines, trusted: list.trusted)
        }
    }

    /// Whether a page on a site with `options` (nil: shown without blockers) runs them: they go with Block Ads, like
    /// the added lists' other rules (`MobileBlocklist.ruleLists`).
    public static func run(on options: MobileSiteOptions?) -> Bool { options?.blockAds == true }

    /// The user script for every frame: `runtime` (scriptlets.js) given the table of calls by site, nil when no list
    /// has a scriptlet. When the lists name only a few sites, frames elsewhere skip it (`hostGate`).
    public func scriptletScript(runtime: String, hostGate: String) -> String? {
        let table = scriptlets.json(paused: [])
        guard !table.isEmpty, !runtime.isEmpty else { return nil }
        let call = "(" + runtime + ")(" + table + ", globalThis);"
        guard let gate = ScriptletTable.hostGateExpression(for: table, gate: hostGate) else { return call }
        return "if(" + gate + "){" + call + "}"
    }

    /// What a page that committed on `host` evaluates: `runner` (procedural.js) given the site's selectors, nil when
    /// it has none.
    public func proceduralScript(for host: String?, runner: String) -> String? {
        guard let host, !runner.isEmpty, !procedural.isEmpty else { return nil }
        let selectors = procedural.selectors(for: host)
        guard !selectors.isEmpty, let data = try? JSONSerialization.data(withJSONObject: selectors),
              let list = String(data: data, encoding: .utf8) else { return nil }
        return "(" + runner + ")(" + list + ", globalThis)"
    }
}
