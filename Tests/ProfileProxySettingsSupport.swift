import AppKit
import CraCore

/// Only the pieces ProfileProxySettings reaches while this harness exercises applyBeforeInitialLoad.
@MainActor final class SidebarStore {
    var profiles: [BrowserProfile] = []
}

@MainActor final class ExtensionStore {
    struct Entry { let extensionID: String }
    static let shared = ExtensionStore()
    var proxyControllers: [String: [Entry]] = [:]
}
