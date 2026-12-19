import CraCore
import Foundation
import Testing

/// With Settings ticked, the Arc import brings Arc's switches for Peek, Little Window and Max (GitHub #1726), each from
/// Arc's own preference key and only when Arc stored it. They came over as Cra's defaults.
/// Fixtures/arc-preferences.plist is a company.thebrowser.Browser.plist with only the keys the switches read: the key
/// names are a real Arc file's (shiftClickModalEntryPointEnabled the Shift-click Peek runs'), the values made up. Each
/// switch is the other way from Cra's default, and disableShiftClickToOpenLinksInModal, Arc's other Shift-click Peek key
/// and the opposite way round, is off, which says the opposite of shiftClickModalEntryPointEnabled beside it.
struct ArcHabitsImportTests {
    /// Cra's setting, its name in settings.json, Arc's key (docs/arc-reverse-engineering.md) and Cra's default.
    static let table: [(setting: WritableKeyPath<AppSettings, Bool>, name: String, arc: String, craDefault: Bool)] = [
        (\.peekLinksToOtherSites, "peekLinksToOtherSites", "modalEnabled", true),
        (\.peekOnShiftClick, "peekOnShiftClick", "shiftClickModalEntryPointEnabled", true),
        (\.littleWindowShortcutEverywhere, "littleWindowShortcutEverywhere", "globalLittleBrowserHotkeyEnabled", true),
        (\.littleWindowOnOptionCommandClick, "littleWindowOnOptionCommandClick", "optionCommandClickLittleArcEntryPointEnabled", true),
        (\.tidyTabs, "tidyTabs", "tidyTabsEnabled", true),
        (\.tidyTabTitles, "tidyTabTitles", "renamePinnedTabsEnabled", false),
        (\.tidyDownloads, "tidyDownloads", "renameDownloadsEnabled", false),
        (\.fiveSecondPreviews, "fiveSecondPreviews", "hoverCardsEnabled", false),
        (\.askOnPage, "askOnPage", "askOnPageEnabled", false),
        (\.instantLinks, "instantLinks", "instantLinksEnabled", false),
        (\.warnBeforeQuitting, "warnBeforeQuitting", "shouldWarnBeforeQuitting", true),
    ]

    /// The fixture's preferences, read as the app reads Arc's file under CRA_ARC_DIR (NSDictionary): a <true/> is a
    /// CFBoolean.
    static func fixture() throws -> [String: Any] {
        let url = try #require(Bundle.module.url(forResource: "arc-preferences", withExtension: "plist", subdirectory: "Fixtures"))
        return try #require(NSDictionary(contentsOf: url) as? [String: Any])
    }

    /// Preferences written inline, for what the fixture doesn't hold: a value of another type under a switch's key, as
    /// macOS hands it over (UserDefaults, NSDictionary), where an <integer> is an NSNumber too.
    static func prefs(_ entries: String) throws -> [String: Any] {
        let xml = #"<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>"# + entries + "</dict></plist>"
        return try #require(PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as? [String: Any])
    }

    static func arc(_ name: String, _ isOn: Bool) -> ArcHabitsImport.Value { ArcHabitsImport.Value(name: name, isOn: isOn) }

    /// Each switch takes the value under its own key in Arc's file, in the table's order whatever order the file holds
    /// them in, so two reads of one file are equal (an import plan is compared whole).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func everySwitchReadsItsArcKey() throws {
        #expect(ArcHabitsImport.all.map(\.name) == Self.table.map(\.name))
        let prefs = try Self.fixture()
        #expect(ArcHabitsImport.values(in: prefs) == Self.table.map { Self.arc($0.name, !$0.craDefault) })
        for row in Self.table {
            let alone: [String: Any] = [row.arc: try #require(prefs[row.arc])]
            #expect(ArcHabitsImport.values(in: alone) == [Self.arc(row.name, !row.craDefault)], "\(row.arc) alone sets \(row.name) and no other switch")
        }
    }

    /// The app reads exactly these from Arc's preferences, each once, and the fixture holds them and nothing else.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func arcKeysAreTheKeysRead() throws {
        let keys = ArcHabitsImport.arcKeys
        #expect(keys.count == Set(keys).count)
        #expect(Set(keys) == Set(Self.table.map(\.arc) + ["disableShiftClickToOpenLinksInModal"]))
        #expect(Set(try Self.fixture().keys) == Set(keys))
    }

    /// Arc's other key for Shift-click Peek stores the opposite, and the measured key wins when both are there.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func theDisableShiftClickKeyIsTheOpposite() throws {
        var prefs = try Self.fixture()
        func shiftClick() -> Bool? { ArcHabitsImport.values(in: prefs).first { $0.name == "peekOnShiftClick" }?.isOn }
        #expect(prefs["shiftClickModalEntryPointEnabled"] as? Bool == false && prefs["disableShiftClickToOpenLinksInModal"] as? Bool == false)
        #expect(shiftClick() == false, "shiftClickModalEntryPointEnabled wins over disableShiftClickToOpenLinksInModal")
        prefs["shiftClickModalEntryPointEnabled"] = nil
        #expect(shiftClick() == true, "without it, disableShiftClickToOpenLinksInModal off is Shift-click Peek on")
    }

    /// A key Arc never wrote says nothing about what was chosen, and nor does one holding something other than a Bool
    /// (UserDefaults hands a stored 1 over as an NSNumber that `as? Bool` would take). Either keeps Cra's value.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func onlyABoolArcStoredCounts() throws {
        #expect(ArcHabitsImport.values(in: [:]).isEmpty)
        #expect(ArcHabitsImport.values(in: try Self.prefs("<key>autoArchiveTimeThreshold</key><string>day</string>")).isEmpty)
        #expect(ArcHabitsImport.values(in: try Self.prefs("""
            <key>modalEnabled</key><integer>1</integer><key>tidyTabsEnabled</key><integer>0</integer>
            <key>hoverCardsEnabled</key><string>true</string><key>instantLinksEnabled</key><array><true/></array>
            <key>askOnPageEnabled</key><dict/><key>renamePinnedTabsEnabled</key><real>1</real>
            """)).isEmpty)
        #expect(ArcHabitsImport.values(in: ["modalEnabled": 1, "tidyTabsEnabled": "YES"]).isEmpty)
        // A key that isn't a Bool is passed over for the next one.
        #expect(ArcHabitsImport.values(in: try Self.prefs("""
            <key>shiftClickModalEntryPointEnabled</key><integer>1</integer><key>disableShiftClickToOpenLinksInModal</key><true/>
            """)) == [Self.arc("peekOnShiftClick", false)])
    }

    /// Each of Arc's values lands on its own setting, the settings.json key of that name, and nowhere else.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func eachValueSetsItsOwnSetting() throws {
        let prefs = try Self.fixture()
        let plain = AppSettings()
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        for row in Self.table {
            #expect(plain[keyPath: row.setting] == row.craDefault && decoded[keyPath: row.setting] == row.craDefault, "\(row.name)'s default")
            var settings = plain, expected = plain
            expected[keyPath: row.setting] = !row.craDefault
            let arc = ArcHabitsImport.values(in: [row.arc: try #require(prefs[row.arc])])
            #expect(ArcHabitsImport.apply(arc, to: &settings) == 1)
            #expect(settings == expected, "\(row.arc) changes \(row.name) only")
            let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
            #expect(json[row.name] as? Bool == !row.craDefault, "\(row.name) is the key settings.json saves")
        }
    }

    /// Importing again changes nothing more, and Arc's value equal to Cra's counts as no change.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func applyingAgainChangesNothing() throws {
        let arc = ArcHabitsImport.values(in: try Self.fixture())
        var settings = AppSettings()
        #expect(ArcHabitsImport.apply(arc, to: &settings) == Self.table.count, "the fixture has every switch the other way from Cra's")
        let once = settings
        #expect(ArcHabitsImport.apply(arc, to: &settings) == 0)
        #expect(settings == once)
        var plain = AppSettings()
        #expect(ArcHabitsImport.apply(Self.table.map { Self.arc($0.name, $0.craDefault) }, to: &plain) == 0)
        #expect(plain == AppSettings())
    }

    /// Only the switches here: another setting by name (showToolbar has its own import) or an unknown one is left alone.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1726"))
    func otherNamesAreLeftAlone() {
        var settings = AppSettings()
        #expect(ArcHabitsImport.apply([Self.arc("showToolbar", !settings.showToolbar), Self.arc("noSuchSetting", true)], to: &settings) == 0)
        #expect(settings == AppSettings())
    }
}
