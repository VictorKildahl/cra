import CraCore
import WebKit

/// The added lists' page rules (#2641) with the Mac's scripts around them, ready for pages. Built away from the main
/// thread: a list can name thousands of sites.
struct PageRuleScripts {
    let rules: MobilePageRules
    /// The user script with every list's scriptlets, nil without any.
    let scriptlets: String?

    static let none = PageRuleScripts(lists: [])

    /// Where procedural hiding runs: out of the page's own scripts' sight.
    @MainActor static let world = WKContentWorld.world(name: "CraPageRules")

    private static let scriptletRuntime = bundled("scriptlets")
    private static let hostGate = bundled("scriptlet-host-gate")
    private static let proceduralRunner = bundled("procedural")

    init(lists: [MobilePageRules.List]) {
        rules = MobilePageRules(lists: lists)
        scriptlets = rules.scriptletScript(runtime: Self.scriptletRuntime, hostGate: Self.hostGate)
    }

    func procedural(for host: String?) -> String? {
        rules.proceduralScript(for: host, runner: Self.proceduralRunner)
    }

    private static func bundled(_ name: String) -> String {
        Bundle.main.url(forResource: name, withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
