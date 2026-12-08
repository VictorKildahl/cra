import CraCore
import Testing

@Suite struct ChromeSyncPromosTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1344"))
    func theHistorySyncCardIsCountedAsShownEnough() {
        #expect(ChromeSyncPromos.historyPageShownCountPref == "signin.HistoryPageHistorySyncPromoShownCount")
        // A new profile (0, or a pref Chromium hasn't written) and one that saw the card a few times get the threshold.
        #expect(ChromeSyncPromos.historyPageCountJSON(current: nil) == "5")
        #expect(ChromeSyncPromos.historyPageCountJSON(current: "0") == "5")
        #expect(ChromeSyncPromos.historyPageCountJSON(current: "4") == "5")
        // At or past it Chrome already hides the card: Preferences stays as it is.
        #expect(ChromeSyncPromos.historyPageCountJSON(current: "5") == nil)
        #expect(ChromeSyncPromos.historyPageCountJSON(current: "12") == nil)
    }
}
