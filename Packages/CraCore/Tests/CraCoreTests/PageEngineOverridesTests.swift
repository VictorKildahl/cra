import CraCore
import Foundation
import Testing

struct PageEngineOverridesTests {
    let tab = UUID()
    let url = "https://example.org/page?q=a"

    @Test func onlyTheChosenTabAndPage() {
        var choices = PageEngineOverrides()
        choices.choose(.webKit, tab: tab, url: url)
        #expect(choices.engine(tab: UUID(), url: url) == nil)
        #expect(choices.engine(tab: tab, url: url + "b") == nil)
        for address in ["", "about:blank", url, url + "#paragraph"] {
            choices.navigated(tab: tab, to: address)
            #expect(choices.engine(tab: tab, url: url) == .webKit)
        }
        choices.choose(.chromium, tab: tab, url: url + "#paragraph")
        #expect(choices.engine(tab: tab, url: url) == .chromium)
        choices.navigated(tab: tab, to: url + "b")
        #expect(choices.engine(tab: tab, url: url) == nil)
    }

    @Test func closesAndSavedSiteChoicesClearTheOverride() {
        var choices = PageEngineOverrides()
        let other = UUID()
        for id in [tab, other] { choices.choose(.chromium, tab: id, url: url) }
        choices.forgetMissingTabs { $0 == tab }
        #expect(choices.engine(tab: other, url: url) == nil)
        #expect(choices.engine(tab: tab, url: url) == .chromium)
        choices.clear(tab: tab)
        #expect(choices.engine(tab: tab, url: url) == nil)
    }

    @Test(arguments: ["about:blank", "file:///tmp/example", "chrome://settings", "cra://home", "https://", "data:text/plain,test"])
    func noInternalPages(_ address: String) {
        var choices = PageEngineOverrides()
        #expect(!PageEngineOverrides.allows(address))
        choices.choose(.webKit, tab: tab, url: address)
        #expect(choices.engine(tab: tab, url: address) == nil)
    }
}
