import Foundation

/// The notice that a page plays with Safari's engine (docs/protected-media.md), and the compass in the address field it
/// folds into. The notice sat at the top right of the page, where most sites put Sign In (tv.apple.com's was under its
/// Why? and ✕), and it stayed there until its ✕ was pressed, also over the next tab's page. Now the first visit to a
/// service shows the words alone, hanging under the compass, for `foldsAfter` seconds; then they fold into the compass
/// and the service is told for good (`told` in protected-media.json, as the ✕ wrote it). A later visit shows only the
/// compass, whose tooltip says the same words and whose click opens the Safari part of the Site Control Center.
///
/// The notice belongs to the tab that showed it. A switch to another tab, a close, or that tab leaving the service's
/// page takes it away untold, so it comes again on the next visit and is seen whole once.
public struct SafariEngineNotice: Equatable, Sendable {
    /// How long the words hang under the compass before they fold into it.
    public static let foldsAfter: TimeInterval = 3
    /// A moment after the page shows, so the notice isn't lost in the tab switch.
    public static let delay: TimeInterval = 0.6

    /// The notice's words, and the compass's tooltip: "Apple TV plays with Safari's engine".
    public static func text(service: String) -> String { L10n.tr("\(service) plays with Safari's engine") }

    /// Whether the address field shows the compass for a page Safari's engine plays (`service`, nil for Chromium's
    /// page). With Safari's engine as the web engine every page is its, by the user's own choice, and nothing marks it.
    public static func showsCompass(service: String?, webEngine: PageEngine) -> Bool {
        service != nil && webEngine == .chromium
    }

    /// The notice of one window: its service, the tab it hangs over, and when it showed (nil while it waits its delay).
    public struct Notice: Equatable, Sendable {
        public let service: String
        public let tab: UUID
        public var shownAt: Date?
    }

    public private(set) var notice: Notice?

    public init() {}

    /// The window's visible tab is `tab`, and its page plays `service` in Safari's engine (nil: a Chromium page).
    /// True when the notice that is up goes now: it hangs over another tab, or its tab left the service's page. One
    /// still waiting its delay is dropped as well, and the caller lets its wait go.
    public mutating func follow(tab: UUID?, service: String?) -> Bool {
        guard let n = notice, n.tab != tab || n.service != service else { return false }
        notice = nil
        return n.shownAt != nil
    }

    /// True when a notice is offered for `tab` now: it shows after `delay` (`show`). Only on the first visit to a
    /// service: not told yet, Chromium as the web engine, not a page that moved for one video (that page asked first),
    /// and no notice up or waiting in the window.
    public mutating func offer(tab: UUID?, service: String?, told: Bool, webEngine: PageEngine, switchedForOneVideo: Bool) -> Bool {
        guard notice == nil, let tab, let service, !told, webEngine == .chromium, !switchedForOneVideo else { return false }
        notice = Notice(service: service, tab: tab, shownAt: nil)
        return true
    }

    /// The delay is up, and the window's visible tab is `tab` showing `service`'s page. True when the notice shows now;
    /// false drops it when its tab no longer shows that page.
    public mutating func show(tab: UUID?, service: String?, now: Date) -> Bool {
        guard let n = notice, n.shownAt == nil else { return false }
        guard n.tab == tab, n.service == service else {
            notice = nil
            return false
        }
        notice?.shownAt = now
        return true
    }

    /// When the notice that is up folds into the compass.
    public var foldsAt: Date? { notice?.shownAt?.addingTimeInterval(Self.foldsAfter) }

    /// The clock reached `now`: the service to tell when the notice folds now, nil while it has time left or none is up.
    public mutating func fold(now: Date) -> String? {
        guard let n = notice, let at = foldsAt, now.isAtOrAfter(at) else { return nil }
        notice = nil
        return n.service
    }

    /// The notice went another way (its window left full screen): untold, so it comes again on the next visit.
    public mutating func drop() { notice = nil }
}
