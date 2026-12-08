import Foundation

/// Chrome's own sync promos that lead nowhere in Cra. "Sync history" on chrome://history ("See your history on other
/// devices") opens Google's Chrome sync sign-in, which answers any other Chromium with a 404 page: Google's sync serves
/// Chrome alone, and Cra's Chromium carries no Google keys (GitHub #1344). Chrome stops showing the card for good once
/// it has shown it `historyPageShownThreshold` times, a count it keeps in each profile's Preferences while no Google
/// account is signed in to Chrome (always, in Cra), so Cra sets that count in every profile.
public enum ChromeSyncPromos {
    /// `prefs::kHistoryPageHistorySyncPromoShownCountPerProfile` (chrome/browser/signin/chrome_signin_pref_names.h).
    public static let historyPageShownCountPref = "signin.HistoryPageHistorySyncPromoShownCount"
    /// `kHistorySyncPromoShownThreshold` in browsing_history_handler.cc: the card shows while the count is below it.
    public static let historyPageShownThreshold = 5

    /// The JSON to write for the count Chromium holds now (`nil` when the pref can't be read), or `nil` when the card
    /// is already hidden, so a profile's Preferences change once.
    public static func historyPageCountJSON(current: String?) -> String? {
        let count = current.flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
        return count >= historyPageShownThreshold ? nil : String(historyPageShownThreshold)
    }
}
