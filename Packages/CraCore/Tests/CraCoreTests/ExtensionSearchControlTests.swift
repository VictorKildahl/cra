import CraCore
import Foundation
import Testing

/// Which extension sets a profile's default search engine, read from extensions.settings (GitHub #1987).
struct ExtensionSearchControlTests {
    static let kagi: [String: Any] = [
        "short_name": "Kagi", "keyword": "@kagi", "url": "https://kagi.com/search?q={searchTerms}", "prepopulate_id": 0,
    ]

    static func ext(_ time: String, search: [String: Any]?, key: String = "preferences") -> [String: Any] {
        var s: [String: Any] = ["last_update_time": time, "state": 1]
        if let search { s[key] = [ExtensionSearchControl.pref: search] }
        return s
    }

    /// The Kagi Search extension from Arc's import sets the engine: Settings names it, so a pick can turn it off.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1987"))
    func kagiSearchExtensionSetsTheEngine() {
        let settings: [String: Any] = [
            "cdglnehniifkbagbbombnjghhcihifij": Self.ext("13400000000000000", search: Self.kagi),
            "ublock": Self.ext("13400000000009999", search: nil),
        ]
        let on: Set = ["cdglnehniifkbagbbombnjghhcihifij", "ublock"]
        #expect(ExtensionSearchControl.controller(settings: settings, enabled: on) == "cdglnehniifkbagbbombnjghhcihifij")
        #expect(ExtensionSearchControl.mustTurnOff(controller: "cdglnehniifkbagbbombnjghhcihifij", current: "@kagi", picked: "google.com"))
        #expect(!ExtensionSearchControl.mustTurnOff(controller: "cdglnehniifkbagbbombnjghhcihifij", current: "@kagi", picked: "@kagi"))
        #expect(!ExtensionSearchControl.mustTurnOff(controller: nil, current: "@kagi", picked: "google.com"))
    }

    /// Turned off, or with no search provider, an extension sets nothing; of two, the latest install wins.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1987"))
    func onlyEnabledLatestWins() {
        let settings: [String: Any] = [
            "aaa": Self.ext("13400000000000500", search: Self.kagi),
            "bbb": Self.ext("13400000000000100", search: Self.kagi, key: "regular_only_preferences"),
            "ccc": Self.ext("13400000000000900", search: nil),
            "ddd": ["last_update_time": "13400000000000999", "preferences": [ExtensionSearchControl.pref: "not a dictionary"]],
        ]
        #expect(ExtensionSearchControl.controller(settings: settings, enabled: ["aaa", "bbb", "ccc", "ddd"]) == "aaa")
        #expect(ExtensionSearchControl.controller(settings: settings, enabled: ["bbb", "ccc"]) == "bbb")
        #expect(ExtensionSearchControl.controller(settings: settings, enabled: ["ccc", "ddd"]) == nil)
        #expect(ExtensionSearchControl.controller(settings: [:], enabled: ["aaa"]) == nil)
    }
}
