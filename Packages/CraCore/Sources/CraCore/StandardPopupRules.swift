import Foundation

/// Standard stops the ad tabs a click opens (Victor, 20 Dec 2026, after #2199), not only Strict. Those tabs come from
/// pop-up ad networks that EasyList's `$popup` rules name, about 2,800 of them, and Standard's built-in lists name
/// hosts, not pop-ups. So while Cra's built-in lists are on, Cra fetches EasyList as it fetches Strict's lists and uses
/// only its `$popup` rules (PopupFilters). The rest of EasyList stays Strict's. A person who subscribes to EasyList
/// (Strict) runs it whole instead.
public enum StandardPopupRules {
    /// The list the pop-up rules come from: EasyList.
    public static let sources = [DesktopFilterList.strictAddresses[0]]

    /// The lists Standard fetches for pop-ups: none while the built-in lists are off, and none the person subscribes
    /// to already. `sources` stands in for the default one (a scenario's local copy).
    public static func addresses(builtInSources: [String], subscribed: [String], sources: [String] = sources) -> [String] {
        StandardYouTubeRules.addresses(builtInSources: builtInSources, subscribed: subscribed, sources: sources)
    }

    /// The `$popup` rules of `list`, their exceptions and the `$badfilter` lines that switch one off; nothing else.
    public static func rules(_ list: CachedBlocklist) -> [String] {
        list.networkRules.filter { line in
            guard PopupFilters.mentionsPopup(line) else { return false }
            return PopupFilters.parse(line) != nil || DesktopNetworkRules.disabledRule(line).flatMap(PopupFilters.parse) != nil
        }
    }
}
