import Foundation
import Testing
@testable import CraCore

/// Settings ▸ AI ▸ Agents ▸ Show what agents do (msilikale05, #1557): agents' pages in front of the user, or out of sight.
struct MCPOpenInViewTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1557"))
    func withTheSwitchOnAnAgentsPagesComeToTheFront() {
        // Off: as the agent asks, a hidden page or a tab behind.
        #expect(MCPOpenInView.open(windowless: true, select: false, clean: false, showsWork: false) == .init(windowless: true, select: false))
        #expect(MCPOpenInView.open(windowless: false, select: false, clean: false, showsWork: false) == .init(windowless: false, select: false))
        // On: a sidebar tab, picked.
        #expect(MCPOpenInView.open(windowless: true, select: false, clean: false, showsWork: true) == .init(windowless: false, select: true))
        #expect(MCPOpenInView.open(windowless: false, select: false, clean: false, showsWork: true) == .init(windowless: false, select: true))
        // A clean page has an empty profile of its own and no sidebar to be in: it stays windowless.
        #expect(MCPOpenInView.open(windowless: true, select: false, clean: true, showsWork: true) == .init(windowless: true, select: false))
    }

    @Test func redirectedFromWindowlessTracksSettingOverride() {
        #expect(MCPOpenInView.redirectedFromWindowless(askedWindowless: true, opened: .init(windowless: false, select: true)))
        #expect(!MCPOpenInView.redirectedFromWindowless(askedWindowless: false, opened: .init(windowless: false, select: true)))
        #expect(!MCPOpenInView.redirectedFromWindowless(askedWindowless: true, opened: .init(windowless: true, select: false)))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1557"))
    func anMcpJsonFromBeforeTheSwitchKeepsAgentsOutOfSight() throws {
        let old = try JSONDecoder().decode(MCPSettings.self, from: Data(#"{"pageGlow": true}"#.utf8))
        #expect(!old.showsWork)
        var on = old
        on.showsWork = true
        let saved = try JSONDecoder().decode(MCPSettings.self, from: JSONEncoder().encode(on))
        #expect(saved.showsWork)
        #expect(saved.pageGlow)
        let damaged = try JSONDecoder().decode(MCPSettings.self, from: Data(#"{"showsWork": "yes"}"#.utf8))
        #expect(!damaged.showsWork)
    }
}
