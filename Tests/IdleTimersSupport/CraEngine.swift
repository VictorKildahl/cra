import Foundation

@MainActor
@objc public final class CraEngineRuntime: NSObject {
    public static var supportsAdaptiveDark = false
    public static var loadedProfiles: Set<String> = ["Default"]
    public static var loadingProfiles: Set<String> = []
    public static var prefs: [String: [String: String]] = [:]
    public static var refuseResetProfiles: Set<String> = []

    public static var preferenceReads = 0
    public static var setPreferenceCalls: [(name: String, json: String, profile: String)] = []
    public static var resetPreferenceCalls: [(name: String, profile: String)] = []
    public static var adaptiveDarkCalls: [(dark: Bool, everywhere: Bool, sites: [String: Bool], lightSubdomainHosts: [String])] = []
    public static var profileLoadedHandler: ((String) -> Void)?

    public static func resetRecorder() {
        preferenceReads = 0
        setPreferenceCalls.removeAll()
        resetPreferenceCalls.removeAll()
        adaptiveDarkCalls.removeAll()
    }

    public static func fireProfileLoaded(_ path: String) {
        loadingProfiles.remove(path)
        loadedProfiles.insert(path)
        profileLoadedHandler?(path)
    }

    @objc public override class func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(setAdaptiveDarkMode(_:everywhere:sites:lightSubdomainHosts:)) {
            return supportsAdaptiveDark
        }
        return super.responds(to: aSelector)
    }

    @objc public static func setAdaptiveDarkMode(_ dark: Bool, everywhere: Bool,
                                                 sites: [String: NSNumber], lightSubdomainHosts: [String]) {
        adaptiveDarkCalls.append((dark, everywhere, sites.mapValues(\.boolValue), lightSubdomainHosts))
    }

    @objc public static func loadState(ofProfile profilePath: String?) -> Int {
        let key = profilePath ?? "Default"
        if loadedProfiles.contains(key) { return 2 }
        if loadingProfiles.contains(key) { return 1 }
        return 0
    }

    @objc public static func preference(_ name: String, forProfile profilePath: String?) -> String? {
        preferenceReads += 1
        return prefs[profilePath ?? "Default"]?[name]
    }

    @objc public static func setPreference(_ name: String, json: String, forProfile profilePath: String?) -> Bool {
        let key = profilePath ?? "Default"
        setPreferenceCalls.append((name, json, key))
        prefs[key, default: [:]][name] = json
        return true
    }

    @discardableResult @objc public static func resetPreference(_ name: String, forProfile profilePath: String?) -> Bool {
        let key = profilePath ?? "Default"
        resetPreferenceCalls.append((name, key))
        if refuseResetProfiles.contains(key) { return false }
        prefs[key]?[name] = nil
        return true
    }

    @objc public static func setProfileLoadedHandler(_ handler: ((String) -> Void)?) {
        profileLoadedHandler = handler
    }
}
