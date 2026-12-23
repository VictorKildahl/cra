import Foundation

/// The question Cra's permission sheet asks for a page's request. `kinds` is CraEngine's bit set:
/// 1 camera, 2 microphone, 4 location, 8 notifications, 16 a type CraEngine can't name, and from
/// 1 << 5 Chrome's other types. Notifications ask like the others (Arc asks too; Messenger and
/// the like need them), up to 0.1.27 they were denied without a sheet. Every type has Chrome's
/// own words, so the sheet says what Allow gives (#137: Calendar's sheet said only "a browser
/// permission").
public enum PermissionPrompt {
    /// Chrome's wording (its *_PERMISSION_FRAGMENT strings), in the order the sheet lists them.
    public static let requests: [(kind: UInt, wants: String)] = [
        (8, L10n.key("show notifications")),
        (1 << 5, L10n.key("see text and images copied to the clipboard")),
        (1 << 6, L10n.key("manage windows on all your displays")),
        (1 << 7, L10n.key("access other devices on your local network")),
        (1 << 8, L10n.key("access other apps and services on this device")),
        (1 << 9, L10n.key("use its cookies and site data on this page")),
        (1 << 10, L10n.key("let the sites it embeds use their cookies and site data")),
        (1 << 11, L10n.key("use the fonts on your computer")),
        (1 << 12, L10n.key("know when you're actively using this device")),
        (1 << 13, L10n.key("control and reprogram your MIDI devices")),
        (1 << 14, L10n.key("download multiple files")),
        (1 << 15, L10n.key("override some keys on your keyboard, like Esc")),
        (1 << 16, L10n.key("lock and use your mouse")),
        (1 << 17, L10n.key("play protected content")),
        (1 << 18, L10n.key("open a kind of link, like email or calendar links")),
        (1 << 19, L10n.key("create a 3D map of your surroundings and track camera position")),
        (1 << 20, L10n.key("use virtual reality devices and data")),
        (1 << 21, L10n.key("track your hands")),
        (1 << 22, L10n.key("use your motion sensors")),
        (1 << 23, L10n.key("store files on this device")),
        (1 << 24, L10n.key("use your accounts to log in to websites")),
        (1 << 25, L10n.key("scroll and zoom the contents of your shared tab")),
        (1 << 26, L10n.key("install web apps")),
        (1 << 27, L10n.key("edit files on this device")),
        (1 << 28, L10n.key("sign you in automatically")),
    ]

    public static func message(origin: String, kinds: UInt) -> String {
        var devices: [String] = []
        if kinds & 1 != 0 { devices.append(L10n.tr("camera")) }
        if kinds & 2 != 0 { devices.append(L10n.tr("microphone")) }
        if kinds & 4 != 0 { devices.append(L10n.tr("location")) }
        var wants = devices.isEmpty ? [] : [L10n.tr("use your \(list(devices))")]
        wants += requests.filter { kinds & $0.kind != 0 }.map { L10n.lookup($0.wants) }
        if kinds & 16 != 0, !wants.isEmpty { wants.append(L10n.tr("use another browser permission")) }
        return wants.isEmpty ? L10n.tr("\(origin) is asking for a browser permission")
                             : L10n.tr("\(origin) wants to \(list(wants))")
    }

    /// Arc 1.174's question in the popover that hangs from the address field's site controls (#943): "Allow
    /// meet.google.com to access your camera, microphone?". The camera, microphone and location are what it
    /// accesses, listed with commas as Arc does; every other kind keeps Chrome's words. The site is its host.
    public static func question(origin: String, kinds: UInt) -> String {
        var devices: [String] = []
        if kinds & 1 != 0 { devices.append(L10n.tr("camera")) }
        if kinds & 2 != 0 { devices.append(L10n.tr("microphone")) }
        if kinds & 4 != 0 { devices.append(L10n.tr("location")) }
        var wants = devices.isEmpty ? [] : [L10n.tr("access your \(devices.joined(separator: L10n.tr(", ")))")]
        wants += requests.filter { kinds & $0.kind != 0 }.map { L10n.lookup($0.wants) }
        if kinds & 16 != 0, !wants.isEmpty { wants.append(L10n.tr("use another browser permission")) }
        let site = host(origin)
        return wants.isEmpty ? L10n.tr("Allow \(site) to use a browser permission?") : L10n.tr("Allow \(site) to \(list(wants))?")
    }

    /// The site as the popover names it: the origin's host, with its port when it has one.
    public static func host(_ origin: String) -> String {
        guard let parts = URLComponents(string: origin), let host = parts.host, !host.isEmpty else {
            return origin.hasSuffix("/") ? String(origin.dropLast()) : origin
        }
        return parts.port.map { "\(host):\($0)" } ?? host
    }

    /// The SF Symbol in the popover's round badge: the first thing the request asks for (Arc: a camera).
    public static func symbol(kinds: UInt) -> String {
        let symbols: [(UInt, String)] = [(1, "camera.fill"), (2, "mic.fill"), (4, "location.fill"), (8, "bell.fill"),
                                         (1 << 13, "pianokeys"), (1 << 5, "doc.on.clipboard.fill"), (1 << 7, "network")]
        return symbols.first { kinds & $0.0 != 0 }?.1 ?? "hand.raised.fill"
    }

    /// "a", "a and b", "a, b and c".
    private static func list(_ items: [String]) -> String {
        guard let last = items.last, items.count > 1 else { return items.first ?? "" }
        let first = items.dropLast().joined(separator: L10n.tr(", "))
        return L10n.tr("\(first) and \(last)")
    }
}
