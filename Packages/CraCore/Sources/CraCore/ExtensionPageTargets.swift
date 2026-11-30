import Foundation

/// The owners of Chromium page targets queried while extension requests were waiting.
@MainActor
public struct ExtensionPageTargets {
    /// Current owners for future extension events.
    public let live: [String: UUID]
    private let observed: [String: UUID]

    /// A queued request stays specific to its tab if the page closed during the lookup.
    public func tab(forQueuedTarget target: String) -> UUID? { live[target] ?? observed[target] }

    public static func resolve<Page: AnyObject>(liveTabs: () -> [(tab: UUID, browser: Page)],
                                                targetID: (Page) async -> String?) async -> Self {
        // Keep each queried browser alive so its identity cannot be reused during this lookup.
        var queried: [ObjectIdentifier: (browser: Page, target: String?)] = [:]
        var observed: [String: UUID] = [:]
        while true {
            let live = liveTabs()
            let pending = live.filter { queried[ObjectIdentifier($0.browser)] == nil }
            guard !pending.isEmpty else {
                var owners: [String: UUID] = [:]
                for (tab, browser) in live {
                    if let target = queried[ObjectIdentifier(browser)]?.target { owners[target] = tab }
                }
                return Self(live: owners, observed: observed)
            }
            for (tab, browser) in pending {
                let target = await targetID(browser)
                queried[ObjectIdentifier(browser)] = (browser, target)
                if let target { observed[target] = tab }
            }
        }
    }
}
