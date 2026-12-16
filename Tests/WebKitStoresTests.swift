import Foundation
import WebKit

/// WebKitStores in a process where nothing has touched WebKit yet, which is Cra at launch.
@main
enum WebKitStoresTests {
    @MainActor
    static func main() {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-webkit-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: data) }
        setenv("CRA_DATA_DIR", data.path, 1)

        // ProfileCleanup runs before Chromium starts and drops a deleted profile's WebKit data.
        // WebKit's main run loop isn't set up until its first object, so its reply crashed Cra
        // at launch (three crash reports, 0.1.42 to 0.1.44, in WebsiteDataStore::removeDataStoreWithIdentifierImpl).
        var removed = false
        WebKitStores.removeProfile(folderName: "Profile 7") { removed = true }
        let deadline = Date().addingTimeInterval(10)
        while !removed, Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        guard removed else {
            print("FAIL: a deleted profile's WebKit data is removed before WebKit has started")
            exit(1)
        }

        // Chrome's Delete browsing data in a container's tab (#1753): the container's WebKit store loses its cookies, the
        // space's keeps its own.
        let container = data.appendingPathComponent("Container 1753").path
        func cookie(_ value: String) -> HTTPCookie {
            HTTPCookie(properties: [.domain: "localhost", .path: "/", .name: "who", .value: value, .expires: Date().addingTimeInterval(3600)])!
        }
        func wait(_ done: () -> Bool) {
            let deadline = Date().addingTimeInterval(10)
            while !done(), Date() < deadline { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        }
        func cookies(_ path: String?) -> [String]? {
            var got: [String]?
            WebKitStores.store(profilePath: path, incognito: false).httpCookieStore.getAllCookies { got = $0.map(\.value) }
            wait { got != nil }
            return got
        }
        var added = 0
        WebKitStores.add([cookie("work")], profilePath: container, incognito: false) { added += 1 }
        WebKitStores.add([cookie("plain")], profilePath: nil, incognito: false) { added += 1 }
        wait { added == 2 }
        guard cookies(container) == ["work"], cookies(nil) == ["plain"] else {
            print("FAIL: cookies set in two WebKit stores: \(cookies(container) ?? []) \(cookies(nil) ?? [])")
            exit(1)
        }
        var cleared = false
        WebKitStores.clear(.init(kinds: [.siteData], since: .distantPast), profilePath: container) { cleared = true }
        wait { cleared }
        let left = cookies(container), kept = cookies(nil)
        for key in ["Container 1753", "Default"] {
            var gone = false
            WKWebsiteDataStore.remove(forIdentifier: WebKitStores.identifier(forProfileKey: key)) { _ in gone = true }
            wait { gone }
        }
        guard cleared, left == [], kept == ["plain"] else {
            print("FAIL: Clear Data… in a container empties its WebKit store only (cleared \(cleared), left \(left ?? []), kept \(kept ?? []))")
            exit(1)
        }
        print("WebKit stores: 2 checks passed")
    }
}
