import CraCore
import Testing

/// A pinned extension's right-click menu in the toolbar (GitHub #695), Arc's rows that need no engine.
struct ExtensionActionMenuTests {
    static let id = "aeblfdkhhhdcdjpifhhbdiojplfjncoa"

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/695"))
    func arcsRowsInArcsOrder() {
        // Arc 1.17x (the reporter's 1Password menu): the name, the extension's own items, the site access line, Remove from Arc and
        // Unpin, then Manage Extension and View Web Permissions; Options with an options page, as Chrome's menu
        // has; Cra's icon choices last.
        #expect(ExtensionActionMenu.rows(name: "1Password", hasOptions: false, fromWebStore: true) == [
            .name("1Password", opensWebStore: true), .separator, .ownItems, .siteAccess, .remove, .unpin, .separator, .manage, .webPermissions, .separator, .icon,
        ])
        #expect(ExtensionActionMenu.rows(name: "Fixture", hasOptions: true, fromWebStore: false) == [
            .name("Fixture", opensWebStore: false), .separator, .ownItems, .siteAccess, .options, .remove, .unpin, .separator, .manage, .webPermissions, .separator, .icon,
        ])
        #expect(ExtensionActionMenu.Row.remove.title == "Remove from Cra")
        #expect(ExtensionActionMenu.Row.manage.title == "Manage Extension")
        #expect(ExtensionActionMenu.Row.webPermissions.title == "View Web Permissions")
        #expect(ExtensionActionMenu.Row.unpin.title == "Unpin")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/695"))
    func eachRowOpensChromesPage() {
        #expect(ExtensionActionMenu.webStorePage(id: Self.id) == "https://chromewebstore.google.com/detail/\(Self.id)")
        #expect(ExtensionActionMenu.managePage(id: Self.id) == "chrome://extensions/?id=\(Self.id)")
        #expect(ExtensionActionMenu.webPermissionsPage(id: Self.id) == "chrome://settings/content/siteDetails?site=chrome-extension%3A%2F%2F\(Self.id)%2F")
        #expect(ExtensionActionMenu.optionsPage(id: Self.id, path: "options.html") == "chrome-extension://\(Self.id)/options.html")
        #expect(ExtensionActionMenu.optionsPage(id: Self.id, path: "/settings/index.html") == "chrome-extension://\(Self.id)/settings/index.html")
    }
}

/// Right-clicking an extension's tile in the Site Control Center (giladgd, #1769): Arc's menu there, from its screenshot:
/// the name, the site access line, Options, Remove, then Pin for one not in the toolbar (Unpin for one that is), Manage
/// Extension and View Web Permissions.
struct ExtensionActionMenuTileTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1769"))
    func anUnpinnedExtensionsMenuOffersPin() {
        #expect(ExtensionActionMenu.rows(name: "iCloud Passwords", hasOptions: true, fromWebStore: true, pinned: false)
                == [.name("iCloud Passwords", opensWebStore: true), .separator, .ownItems, .siteAccess, .options, .remove, .pin,
                    .separator, .manage, .webPermissions])
        #expect(ExtensionActionMenu.Row.pin.title == "Pin")
    }

    /// A pinned one's menu is the toolbar button's, Unpin and Cra's Icon choices included.
    @Test func aPinnedExtensionsMenuIsTheToolbarOne() {
        #expect(ExtensionActionMenu.rows(name: "A", hasOptions: false, fromWebStore: false, pinned: true)
                == ExtensionActionMenu.rows(name: "A", hasOptions: false, fromWebStore: false))
    }
}
