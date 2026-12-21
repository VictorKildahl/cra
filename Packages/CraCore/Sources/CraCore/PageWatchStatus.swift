import Foundation

/// The words Settings ▸ Max ▸ Notify Me puts on a watched page's row. `now` comes from the caller so the line is a
/// function of the watch alone and tests don't wait for a clock.
public enum PageWatchStatus {
    /// What the page is watched for: the person's sentence, or "Any change".
    public static func lookFor(_ watch: PageWatch) -> String {
        watch.watchesAnyChange ? L10n.tr("Any change") : watch.lookFor
    }

    /// The name the row goes by: the page's title, or its host when it had none.
    public static func name(_ watch: PageWatch) -> String {
        if !watch.title.isEmpty { return watch.title }
        return URL(string: watch.url)?.host(percentEncoded: false) ?? watch.url
    }

    /// The result of the last check, as a line: "Checked 2 hours ago: no change", "Matched yesterday: $89.00,
    /// was $99.00", "Matched today: In stock - ships within 24 hours", "Changed 3 hours ago, not what you asked for",
    /// "Couldn't load the page 5 minutes ago", "The page asked to sign in 2 hours ago", "Not checked yet".
    public static func line(for watch: PageWatch, now: Date) -> String {
        guard let checked = watch.lastCheckedAt else { return L10n.tr("Not checked yet") }
        guard let event = watch.lastEvent else {
            // The first look at a page records no event: it is the baseline later checks are set against.
            return L10n.tr("Checked \(age(checked, now: now)): now watching")
        }
        let when = age(event.checkedAt, now: now)
        switch event.outcome {
        case .unchanged:
            return L10n.tr("Checked \(when): no change")
        case .matched:
            let summary = event.summary.map(PageWatch.oneLine) ?? ""
            return summary.isEmpty ? L10n.tr("Matched \(when)") : L10n.tr("Matched \(when): \(summary)")
        case .changed:
            // Watching for any change, a change that isn't a match was only noise (a date, a rotating teaser).
            return watch.watchesAnyChange ? L10n.tr("Changed \(when), only in small details") : L10n.tr("Changed \(when), not what you asked for")
        case .failed:
            return "\(failure(event.reason)) \(when)"
        }
    }

    /// A failed check in words, to go before when it was.
    static func failure(_ reason: PageWatchFailure?) -> String {
        switch reason {
        case .load, nil: L10n.tr("Couldn't load the page")
        case .signIn: L10n.tr("The page asked to sign in")
        case .errorStatus: L10n.tr("The page answered with an error")
        case .notAllowed: L10n.tr("The page led somewhere Cra doesn't watch")
        case .model: L10n.tr("Couldn't judge a change")
        case .timeout: L10n.tr("The check took too long")
        }
    }

    /// "just now", "5 minutes ago", "yesterday". English whatever the Mac's language, like the rest of Cra's wording.
    static func age(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return "just now" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "en_US")
        f.unitsStyle = .full
        f.dateTimeStyle = .named
        return f.localizedString(for: date, relativeTo: now)
    }
}
