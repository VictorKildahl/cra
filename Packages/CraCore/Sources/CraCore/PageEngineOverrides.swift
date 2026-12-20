import Foundation

/// The Space menu can reopen a single page without editing the site's saved rule.
/// Keep the choice through reloads and fragment jumps, but never carry it to a new page.
public struct PageEngineOverrides {
    private struct Choice {
        let address: String
        let engine: PageEngine
    }
    private var choices: [UUID: Choice] = [:]

    public init() {}

    public static func allows(_ url: String) -> Bool {
        ProtectedMediaSites.webHost(of: url) != nil
    }

    private static func address(_ url: String) -> String {
        String(url.prefix { $0 != "#" })
    }

    public mutating func choose(_ engine: PageEngine, tab: UUID, url: String) {
        guard Self.allows(url) else { return }
        choices[tab] = Choice(address: Self.address(url), engine: engine)
    }

    public func engine(tab: UUID, url: String) -> PageEngine? {
        guard let choice = choices[tab], choice.address == Self.address(url) else { return nil }
        return choice.engine
    }

    public mutating func navigated(tab: UUID, to url: String) {
        guard !url.isEmpty, url != "about:blank", engine(tab: tab, url: url) == nil else { return }
        clear(tab: tab)
    }

    public mutating func clear(tab: UUID) { choices[tab] = nil }

    public mutating func forgetMissingTabs(exists: (UUID) -> Bool) {
        choices = choices.filter { exists($0.key) }
    }
}
