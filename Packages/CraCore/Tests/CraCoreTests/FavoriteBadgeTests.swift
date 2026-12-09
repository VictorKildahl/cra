import CoreGraphics
import CraCore
import Foundation
import Testing

/// Arc's Top App badging (Arc 1.176.1, read 9 Dec 2026): a dot on a Gmail, X or WhatsApp favorite while its title
/// counts something unread.
struct FavoriteBadgeTests {
    @Test(arguments: [
        ("https://mail.google.com/mail/u/0/#inbox", FavoriteBadge.App?.some(.gmail)),
        ("https://MAIL.google.com/mail/u/1/", .gmail),
        ("https://x.com/home", .x),
        ("https://twitter.com/notifications", .x),
        ("https://mobile.x.com/home", .x),
        ("https://web.whatsapp.com/", .whatsApp),
        ("https://www.messenger.com/", .messenger),
        ("https://www.messenger.com/e2ee/t/123", .messenger),
        ("https://messenger.com/t/123", .messenger),
        ("https://www.facebook.com/messages/t/123", .messenger),
        ("https://www.facebook.com/messages", .messenger),
        ("https://www.facebook.com/", nil),
        ("https://www.facebook.com/messagesfrom/someone", nil),
        ("https://www.facebook.com/notifications", nil),
        ("https://calendar.google.com/", nil),
        ("https://github.com/notifications", nil),
        ("https://notx.com/", nil),
        ("not a url", nil),
    ])
    func onlyArcsAppsAndMessengerAreBadged(url: String, app: FavoriteBadge.App?) {
        #expect(FavoriteBadge.app(for: url) == app)
    }

    @Test(arguments: [
        ("Inbox (3) - me@example.com - Gmail", FavoriteBadge.App.gmail, Int?.some(3)),
        ("Inbox (1,234) - me@example.com - Gmail", .gmail, 1234),
        ("Indbakke (12) - me@example.com - Gmail", .gmail, 12),
        ("Inbox - me@example.com - Gmail", .gmail, nil),
        ("Inbox (0) - me@example.com - Gmail", .gmail, nil),
        ("Re: Meeting (2) notes - me@example.com - Gmail", .gmail, nil),
        ("Gmail", .gmail, nil),
        ("(2) Home / X", .x, 2),
        ("(20+) Notifications / X", .x, 20),
        ("Home / X", .x, nil),
        ("Elon (2024) / X", .x, nil),
        ("(5) WhatsApp", .whatsApp, 5),
        ("WhatsApp", .whatsApp, nil),
        ("(1) Anna | Messenger", .messenger, 1),
        ("(3) Messenger | Facebook", .messenger, 3),
        ("Messenger", .messenger, nil),
        ("Sommerhus Rømø | Messenger", .messenger, nil),
    ])
    func countComesFromTheTitle(title: String, app: FavoriteBadge.App, count: Int?) {
        #expect(FavoriteBadge.unreadCount(title: title, app: app) == count)
    }

    @Test func aFavoriteWearsItsFirstCountingPanesDot() {
        let gmail = (url: "https://mail.google.com/mail/u/0/#inbox", title: "Inbox (3) - me@example.com - Gmail")
        let x = (url: "https://x.com/home", title: "(1) Home / X")
        let quietX = (url: "https://x.com/home", title: "Home / X")
        let other = (url: "https://www.facebook.com/", title: "(4) Facebook")
        #expect(FavoriteBadge.badge(pages: [gmail], offHosts: []) == .gmail)
        #expect(FavoriteBadge.badge(pages: [quietX], offHosts: []) == nil)
        #expect(FavoriteBadge.badge(pages: [other], offHosts: []) == nil)
        #expect(FavoriteBadge.badge(pages: [quietX, gmail], offHosts: []) == .gmail)
        #expect(FavoriteBadge.badge(pages: [x, gmail], offHosts: []) == .x)
        // Show Unread Badge off for a host takes that page's dot away, not the other pane's.
        #expect(FavoriteBadge.badge(pages: [gmail], offHosts: ["mail.google.com"]) == nil)
        #expect(FavoriteBadge.badge(pages: [x, gmail], offHosts: ["x.com"]) == .gmail)
        #expect(FavoriteBadge.badge(pages: [], offHosts: []) == nil)
        // A scenario's test server counted as Gmail.
        let local = (url: "http://127.0.0.1:8123/page.html", title: "Inbox (2) - me@example.com - Gmail")
        #expect(FavoriteBadge.badge(pages: [local], offHosts: []) == nil)
        #expect(FavoriteBadge.badge(pages: [local], offHosts: [], alsoHosts: ["127.0.0.1": .gmail]) == .gmail)
        #expect(FavoriteBadge.badge(pages: [local], offHosts: ["127.0.0.1"], alsoHosts: ["127.0.0.1": .gmail]) == nil)
    }

    @Test func colorsAreArcsAssets() {
        #expect(FavoriteBadge.color(.gmail, dark: false) == "#EA4335")
        #expect(FavoriteBadge.color(.gmail, dark: true) == "#EA4335")
        #expect(FavoriteBadge.color(.whatsApp, dark: true) == "#EA4335")
        #expect(FavoriteBadge.color(.messenger, dark: false) == "#EA4335")
        #expect(FavoriteBadge.color(.x, dark: false) == "#444444")
        #expect(FavoriteBadge.color(.x, dark: true) == "#FFFFFF")
    }

    /// Measured on Arc's 72 × 47 pt Gmail tile: a 5 pt dot centred 10.5 pt in from the right and bottom edges.
    @Test func dotSitsInTheBottomRightCorner() {
        #expect(FavoriteBadge.frame(tile: CGSize(width: 72, height: 47)) == CGRect(x: 59, y: 34, width: 5, height: 5))
        #expect(FavoriteBadge.frame(tile: CGSize(width: 47, height: 32)) == CGRect(x: 34, y: 19, width: 5, height: 5))
    }

    /// Arc 1.176.1's AppTrayChildItemView: an opacity fade, 0.3 s, ease-out, key "badge_opacity".
    @Test func dotFadesAsArcs() {
        #expect(FavoriteBadge.fadeDuration == 0.3)
        #expect(FavoriteBadge.fadeKey == "badge_opacity")
    }

    @Test func showUnreadBadgeIsKeptPerHost() throws {
        var s = AppSettings()
        #expect(s.showsFavoriteBadge(host: "mail.google.com"))
        s.toggleFavoriteBadge(host: "mail.google.com")
        #expect(!s.showsFavoriteBadge(host: "mail.google.com"))
        #expect(s.showsFavoriteBadge(host: "x.com"))
        let saved = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(saved.favoriteBadgeOffHosts == ["mail.google.com"])
        s.toggleFavoriteBadge(host: "mail.google.com")
        #expect(s.favoriteBadgeOffHosts == nil)
        // With every badge on, nothing new is written to settings.json.
        let json = String(decoding: try JSONEncoder().encode(s), as: UTF8.self)
        #expect(!json.contains("favoriteBadgeOffHosts"))
    }
}
