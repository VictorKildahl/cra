import CraCore
import CryptoKit
import XCTest

/// The way into the Mac's Spaces on the phone (u/VonkOne on Reddit, 14 Dec 2026, not in Arc Search): App Settings ▸
/// Open To can open the app on the Spaces, a Space's New Tab pins the page picked to that Space, and a tab opened from
/// a Space goes back to it when swiped back past its first page.
final class SpacesHomeTests: BrowserTestCase {
    /// Answers "Save links to Cra from other apps!", which stands in front of the Spaces the first time they come.
    private func passSharePrompt() {
        let noThanks = app.buttons["share-prompt-no-thanks"]
        XCTAssertTrue(noThanks.waitForExistence(timeout: 8), "the Spaces sheet came up")
        noThanks.tap()
    }

    /// The share prompt's title and the line under it keep inside the screen in Chinese, which has no place to break them
    /// as English does: the line ran off both edges (#240).
    func testTheSharePromptKeepsItsTextOnScreenInChinese() {
        launch(["-CraOpenURL", Self.page("First"), "-CraOpenTo", "spaces", "-CraSyncDir", "demo",
                "-AppleLanguages", "(zh-Hans-CN)", "-AppleLocale", "zh_CN"])
        XCTAssertTrue(app.buttons["share-prompt-no-thanks"].waitForExistence(timeout: 8), "the Spaces sheet came up")
        XCTAssertNotEqual(app.buttons["share-prompt-no-thanks"].label, "No, thanks", "Cra is in Chinese")
        let screen = app.windows.firstMatch.frame
        for id in ["share-prompt-title", "share-prompt-body"] {
            let text = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(text.exists, id)
            XCTAssertGreaterThanOrEqual(text.frame.minX, screen.minX, id)
            XCTAssertLessThanOrEqual(text.frame.maxX, screen.maxX, id)
        }
    }

    private func openSpacesFromTheTabRow() {
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
    }

    /// Open To ▸ Spaces, picked in App Settings and kept in settings.json: the next launch opens on the Mac's Spaces
    /// instead of the search sheet, and closing them leaves the page that was open.
    func testOpenToSpacesOpensTheAppOnTheMacsSpaces() throws {
        let data = FileManager.default.temporaryDirectory.appendingPathComponent("cra-open-to-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: data) }
        app.launchArguments = ["-CraDataDir", data.path, "-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo"]
        app.launch()
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        let menu = app.buttons["setting-open-to"]
        scrollUntilHittable(menu)
        XCTAssertEqual(menu.label, "Search", "Search until picked, as Arc Search opens")
        menu.tap()
        // The menu's Spaces, not the tab row's Spaces button under the sheet.
        let spaces = app.buttons.matching(NSPredicate(format: "label == 'Spaces' AND identifier != 'bar-spaces'")).firstMatch
        XCTAssertTrue(spaces.waitForExistence(timeout: 5))
        spaces.tap()
        expectation(for: NSPredicate(format: "label == 'Spaces'"), evaluatedWith: menu)
        waitForExpectations(timeout: 5)
        let send = app.switches["setting-send-tabs"]
        scrollUntilHittable(send)
        XCTAssertEqual(send.value as? String, "1", "picking Spaces turned on Send Tabs to Your Mac")
        keep("open-to-setting")
        let saved = try JSONDecoder().decode(MobileSettings.self, from: Data(contentsOf: data.appendingPathComponent("settings.json")))
        XCTAssertEqual(saved.opensTo, .spaces)
        XCTAssertTrue(saved.sendsTabsToMac)

        // Launched again, with Auto-Open Keyboard still on: the Spaces, not the search sheet.
        app.terminate()
        app.launchArguments = ["-CraDataDir", data.path, "-CraSyncDir", "demo"]
        app.launch()
        passSharePrompt()
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 5), "the app opened on the Mac's Spaces")
        XCTAssertFalse(app.textFields["search-field"].exists, "not on the search sheet")
        keep("opened-on-spaces")
        app.buttons["spaces-close"].tap()
        waitForPage("First")
    }

    /// Open To ▸ Spaces on a phone whose Mac never synced opens the search sheet as before, not a sheet that only
    /// explains sync.
    func testOpenToSpacesWithoutTheMacOpensSearch() throws {
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("cra-no-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        launch(["-CraOpenURL", Self.page("First"), "-CraOpenTo", "spaces", "-CraSyncDir", empty.path])
        XCTAssertTrue(app.textFields["search-field"].waitForExistence(timeout: 8), "the search sheet, ready to type")
        XCTAssertFalse(app.buttons["share-prompt-no-thanks"].exists)
        XCTAssertFalse(app.buttons["spaces-close"].exists)
    }

    /// A temporary sync folder holding the Mac's cut-down sidebar ("Work", one Space).
    private func macFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cra-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(SpacesTests.macSidebar.utf8).write(to: folder.appendingPathComponent("sidebar.json"))
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// `macFolder()` as a whole bundle, with the manifest that lists it: what a Mac sends through CloudKit.
    private func macBundle(_ sidebar: String = SpacesTests.macSidebar, writtenAt: Date = Date()) throws -> URL {
        let folder = try macFolder()
        try Data(sidebar.utf8).write(to: folder.appendingPathComponent("sidebar.json"))
        let hash = SHA256.hash(data: Data(sidebar.utf8)).map { String(format: "%02x", $0) }.joined()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(SyncManifest(device: "Mac", deviceID: "mac", writtenAt: writtenAt, files: ["sidebar.json": hash]))
            .write(to: folder.appendingPathComponent("manifest.json"))
        return folder
    }

    // promise: #2814
    /// A Mac with iCloud Drive off syncs only through CloudKit, and the Spaces sheet stayed on Connecting. It shows that
    /// Mac's Spaces now, and a tab left for one of them goes back the same way. `-CraCloudZone` stands in for the zone.
    func testAMacWithoutICloudDriveShowsItsSpacesAndGetsAPhonesTab() throws {
        let zone = try macBundle()
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraCloudZone", zone.path])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        switchSendTabsOn()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        passSharePrompt()
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 8), "the Mac's pinned tab")
        XCTAssertTrue(app.buttons["space-folder-Projects"].exists)
        keep("spaces-through-cloudkit")
        XCTAssertTrue(try requests(in: zone, count: 0).isEmpty, "a phone that asks for nothing sends nothing")

        app.buttons["space-new-tab"].exists ? app.buttons["space-new-tab"].tap() : app.buttons["spaces-close"].tap()
        let field = app.textFields["search-field"]
        if !field.waitForExistence(timeout: 3) { app.buttons["bar-search"].tap() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let page = fixtureBase + "/plain"
        field.typeText(page + "\n")
        waitForPage("Plain HTTP Fixture")
        XCUIDevice.shared.press(.home)
        let sent = try requests(in: zone)
        XCTAssertEqual(sent.map(\.url), [page], "the tab left goes up as this phone's own record, as the app goes away")
        XCTAssertEqual(sent.first?.spaceID, UUID(uuidString: "00000000-0000-0000-0000-00000000000A"))
        XCTAssertEqual(try String(contentsOf: zone.appendingPathComponent("sidebar.json"), encoding: .utf8), SpacesTests.macSidebar,
                       "the Mac's records are never written")
    }

    // promise: #2814
    /// iCloud Drive turned off on the Mac leaves its last sidebar in the Documents container: the newer one, from CloudKit,
    /// is shown over it.
    func testTheNewerSidebarIsShownOverAnOldICloudDriveCopy() throws {
        let old = try macBundle(writtenAt: Date(timeIntervalSinceNow: -86400))
        let zone = try macBundle(SpacesTests.macSidebar.replacingOccurrences(of: "\"title\": \"Inbox\"", with: "\"title\": \"Newest\""))
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", old.path, "-CraCloudZone", zone.path])
        waitForPage("First")
        openSpacesFromTheTabRow()
        passSharePrompt()
        XCTAssertTrue(app.buttons["space-tab-Newest"].waitForExistence(timeout: 8), "the sidebar from CloudKit")
        XCTAssertFalse(app.buttons["space-tab-Inbox"].exists, "not the one iCloud Drive still has")
    }

    /// This phone's requests beside the Mac's bundle, once there are `count` of them (or after a few seconds).
    private func requests(in folder: URL, count: Int = 1) throws -> [PhonePins.Request] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var found: [PhonePins.Request] = []
        for _ in 0..<20 {
            found = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("phone-pins-") }.flatMap { name in
                (try? Data(contentsOf: folder.appendingPathComponent(name))).flatMap { try? decoder.decode(PhonePins.self, from: $0).requests } ?? []
            }
            if found.count >= count { break }
            usleep(250_000)
        }
        return found
    }

    /// App Settings ▸ Send Tabs to Your Mac, from the tab row and back to it.
    private func switchSendTabsOn() {
        XCTAssertTrue(app.buttons["bar-settings"].waitForExistence(timeout: 5))
        app.buttons["bar-settings"].tap()
        let send = app.switches["setting-send-tabs"]
        scrollUntilHittable(send)
        XCTAssertEqual(send.value as? String, "0", "off until switched on")
        send.switches.firstMatch.exists ? send.switches.firstMatch.tap() : send.tap()
        XCTAssertEqual(send.value as? String, "1")
        let done = app.buttons["Done"]
        scrollUntilHittable(done, scrollingDown: true)
        done.tap()
    }

    /// Leaves the tab on screen for the tab row's "First" card.
    private func switchToTheOtherTab() {
        app.buttons["bar-tabs"].tap()
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-' AND label == 'First'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        sleep(1)
    }

    /// With Open To ▸ Spaces, a Space's New Tab comes after its pinned rows: the search it starts opens a tab of that
    /// Space, which, left, goes to the top of that Space's Today on the Mac (this phone's request beside the Mac's
    /// untouched sidebar), not its pinned tabs; the Spaces sheet shows it there at once.
    func testASpacesNewTabSendsItsTabToThatSpacesToday() throws {
        let folder = try macFolder()
        launch(["-CraOpenURL", Self.page("First"), "-CraOpenTo", "spaces", "-CraSyncDir", folder.path])
        passSharePrompt()
        let newTab = app.buttons["space-new-tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(newTab.frame.minY, app.buttons["space-folder-Projects"].frame.minY, "after the Space's pinned rows")
        XCTAssertLessThan(newTab.frame.minY, app.buttons["space-tab-Story"].frame.minY, "before Today")
        newTab.tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "New Tab starts a search")
        let page = fixtureBase + "/plain"
        field.typeText(page + "\n")
        waitForPage("Plain HTTP Fixture")
        XCTAssertTrue(try requests(in: folder, count: 0).isEmpty, "nothing is sent while the tab is on screen")

        switchToTheOtherTab()
        waitForPage("First")
        let sent = try requests(in: folder)
        XCTAssertEqual(sent.map(\.action), [.today], "left, the tab goes to Today, not pinned")
        XCTAssertEqual(sent.first?.spaceID, UUID(uuidString: "00000000-0000-0000-0000-00000000000A"))
        XCTAssertEqual(sent.first?.url, page)
        XCTAssertEqual(sent.first?.title, "Plain HTTP Fixture")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("sidebar.json"), encoding: .utf8), SpacesTests.macSidebar,
                       "the Mac's sidebar is never written")

        openSpacesFromTheTabRow()
        let row = app.buttons["space-tab-Plain HTTP Fixture"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the tab shows in the Space at once")
        XCTAssertGreaterThan(row.frame.minY, newTab.frame.minY, "in Today")
        XCTAssertLessThan(row.frame.minY, app.buttons["space-tab-Story"].frame.minY, "on top of it")
        keep("sent-to-today")
    }

    /// With Send Tabs to Your Mac on, a tab opened from a Space's pinned row is the Mac's own while it stays on the row's site: left there, nothing is
    /// sent. Once it went on to another site it goes to that Space's Today, as an Arc pinned tab opens another site in a
    /// new tab.
    func testARowsTabGoesToTheMacOnceItLeavesTheRowsSite() throws {
        let folder = try macFolder()
        let sidebar = SpacesTests.macSidebar.replacingOccurrences(of: "data:text/html,<title>Inbox</title><h1>Inbox</h1>",
                                                                  with: fixtureBase + "/other-site")
        XCTAssertNotEqual(sidebar, SpacesTests.macSidebar)
        try Data(sidebar.utf8).write(to: folder.appendingPathComponent("sidebar.json"))
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", folder.path])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        switchSendTabsOn()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        passSharePrompt()
        let row = app.buttons["space-tab-Inbox"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        waitForPage("Row Page")
        switchToTheOtherTab()
        waitForPage("First")
        sleep(2)
        XCTAssertTrue(try requests(in: folder, count: 0).isEmpty, "on the row's own site it is the Mac's already")

        app.buttons["bar-tabs"].tap()
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tab-card-' AND label == 'Row Page'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        waitForPage("Row Page")
        app.webViews.links["Another site"].firstMatch.tap()
        waitForPage("Plain HTTP Fixture")
        switchToTheOtherTab()
        waitForPage("First")
        let sent = try requests(in: folder)
        XCTAssertEqual(sent.map(\.action), [.today], "on another site it goes to Today")
        XCTAssertEqual(sent.first?.spaceID, UUID(uuidString: "00000000-0000-0000-0000-00000000000A"))
        XCTAssertEqual(sent.first?.url.flatMap(URL.init(string:))?.host, "localhost")
    }

    /// Open To ▸ Search (the default) keeps the Spaces sheet as Arc Search's: no New Tab row. With Send Tabs to Your Mac
    /// off, a tab left sends nothing.
    func testByDefaultTheSheetAndTabsAreAsBefore() throws {
        let folder = try macFolder()
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", folder.path])
        waitForPage("First")
        openSpacesFromTheTabRow()
        passSharePrompt()
        XCTAssertTrue(app.buttons["space-tab-Story"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["space-new-tab"].exists, "no New Tab row")
        app.buttons["spaces-close"].tap()
        XCTAssertTrue(app.buttons["bar-search"].waitForExistence(timeout: 5))
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(fixtureBase + "/plain\n")
        waitForPage("Plain HTTP Fixture")
        switchToTheOtherTab()
        waitForPage("First")
        sleep(2)
        XCTAssertTrue(try requests(in: folder, count: 0).isEmpty, "nothing sent")
    }

    /// Send Tabs to Your Mac, switched on in App Settings: a tab from + goes to the Mac's Today when the app is left,
    /// to its first Space, once; an incognito tab never does.
    func testSendTabsToYourMacSendsATabWhenTheAppIsLeft() throws {
        let folder = try macFolder()
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", folder.path])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        switchSendTabsOn()
        let card = app.buttons["tab-card-0"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        waitForPage("First")

        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let page = fixtureBase + "/plain"
        field.typeText(page + "\n")
        waitForPage("Plain HTTP Fixture")
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        let sent = try requests(in: folder)
        XCTAssertEqual(sent.map(\.action), [.today])
        XCTAssertEqual(sent.first?.url, page)
        XCTAssertEqual(sent.first?.spaceID, UUID(uuidString: "00000000-0000-0000-0000-00000000000A"))
        // Left again on the same page: nothing more.
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        sleep(1)
        XCTAssertEqual(try requests(in: folder, count: 2).count, 1, "sent once")
    }

    /// With Open To ▸ Spaces, a pinned tab opened from a Space, swiped back past its first page, goes back to that Space:
    /// the tab goes to the archive as any tab's first page does, and the Space's sheet comes up on the Space it came from.
    func testSwipingBackFromASpacesTabReturnsToTheSpace() {
        launch(["-CraOpenURL", Self.page("First"), "-CraOpenTo", "spaces", "-CraSyncDir", "demo"])
        passSharePrompt()
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 5))
        app.buttons["space-tab-Inbox"].tap()
        waitForPage("Inbox")
        sleep(1)

        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)), withVelocity: .fast,
                   thenHoldForDuration: 0)
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 5), "back on the Space's sheet")
        XCTAssertEqual(app.staticTexts["space-title"].firstMatch.label, "Personal")
        keep("back-to-space")

        // A tab that didn't come from a Space swipes back into the archive and stays on the page under it.
        app.buttons["spaces-close"].tap()
        waitForPage("First")
        app.buttons["bar-search"].tap()
        let field = app.textFields["search-field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(Self.page("Second") + "\n")
        waitForPage("Second")
        sleep(1)
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)), withVelocity: .fast,
                   thenHoldForDuration: 0)
        waitForPage("First")
        XCTAssertFalse(app.buttons["spaces-close"].waitForExistence(timeout: 2), "no Spaces sheet for an ordinary tab")
    }
}

/// Open To ▸ Search (the default): a tab opened from a Space swipes back into the archive as before.
final class SpacesHomeDefaultTests: BrowserTestCase {
    func testByDefaultSwipingBackFromASpacesTabArchivesIt() {
        launch(["-CraOpenURL", Self.page("First"), "-CraSearch", "NO", "-CraSyncDir", "demo"])
        waitForPage("First")
        app.buttons["bar-tabs"].tap()
        XCTAssertTrue(app.buttons["bar-spaces"].waitForExistence(timeout: 5))
        app.buttons["bar-spaces"].tap()
        let noThanks = app.buttons["share-prompt-no-thanks"]
        XCTAssertTrue(noThanks.waitForExistence(timeout: 8))
        noThanks.tap()
        XCTAssertTrue(app.buttons["space-tab-Inbox"].waitForExistence(timeout: 5))
        app.buttons["space-tab-Inbox"].tap()
        waitForPage("Inbox")
        sleep(1)
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)), withVelocity: .fast,
                   thenHoldForDuration: 0)
        waitForPage("First")
        XCTAssertFalse(app.buttons["spaces-close"].waitForExistence(timeout: 2), "no Spaces sheet")
    }
}
