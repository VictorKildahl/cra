import Foundation

/// uBlock Origin as Cra installs it: the signed package from its own GitHub releases, which Chrome's installer checks and
/// Chrome then keeps current from the package's own update address (dist/chromium/update.xml), as it does a Web Store
/// extension. uBlock Origin left the Chrome Web Store with Manifest V2; Cra runs Manifest V2 (#228).
public enum UBlockOrigin {
    /// The ID uBlock Origin's own signing key gives its GitHub packages (not the old Web Store copy's).
    public static let extensionID = "fkgkibajhfbepljeaefdnfnegdcjomkh"
    /// The Chrome Web Store's copy, which no longer updates.
    public static let webStoreID = "cjpalhdlnbpafiamejdnhcphjbkeiagm"
    /// Where uBlock Origin says which package is current; Chrome asks the same address for updates.
    public static let updateManifest = URL(string: "https://cdn.jsdelivr.net/gh/gorhill/uBlock@master/dist/chromium/update.xml")!
    /// The only place a package is fetched from.
    static let releases = "https://github.com/gorhill/uBlock/releases/download/"
    private static let releasesPath = "/gorhill/uBlock/releases/download/"

    /// The package the update manifest names for uBlock Origin's ID; nil when it names another app, omits a valid
    /// version, or points anywhere but a package under uBlock Origin's own GitHub releases.
    public static func package(updateManifest xml: String) -> (url: URL, version: String)? {
        let reader = UpdateManifestReader(appID: extensionID)
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = reader
        guard parser.parse(), let codebase = reader.codebase, let version = reader.version,
              isValidVersion(version), let url = releaseURL(codebase) else { return nil }
        return (url, version)
    }

    private static func isValidVersion(_ version: String) -> Bool {
        !version.isEmpty && !version.unicodeScalars.contains {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }
    }

    private static func releaseURL(_ codebase: String) -> URL? {
        guard codebase.hasPrefix(releases),
              !codebase.contains("\\"),
              !codebase.unicodeScalars.contains(where: {
                  CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
              }),
              let components = URLComponents(string: codebase),
              components.scheme == "https",
              components.host == "github.com",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.query == nil,
              components.fragment == nil,
              components.percentEncodedPath.hasPrefix(releasesPath) else { return nil }
        let segments = codebase.dropFirst(releases.count)
            .split(separator: "/", omittingEmptySubsequences: false)
        // GitHub release downloads always have the form <tag>/<asset>.
        guard segments.count == 2, segments.allSatisfy(isValidReleaseSegment),
              let url = components.url,
              url.standardized.absoluteString.hasPrefix(releases) else { return nil }
        return url
    }

    private static func isValidReleaseSegment(_ segment: Substring) -> Bool {
        guard !segment.isEmpty, var decoded = segment.removingPercentEncoding else { return false }
        for _ in 0..<4 {
            if decoded == "." || decoded == ".." || decoded.contains("/") || decoded.contains("\\")
                || decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || decoded.unicodeScalars.contains(where: {
                    CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
                }) {
                return false
            }
            guard let next = decoded.removingPercentEncoding, next != decoded else { return true }
            decoded = next
        }
        return false
    }

    /// Which copies of uBlock Origin the profiles have: the one from its releases, which updates, and the Web Store's old
    /// one. `both` when some profile has the two.
    public enum Copies: Equatable, Sendable { case none, current, old, both }

    public static func copies(current: Set<String>, old: Set<String>) -> Copies {
        if !current.isDisjoint(with: old) { return .both }
        if !current.isEmpty { return .current }
        return old.isEmpty ? .none : .old
    }

    /// The switch each copy a profile has gets when the ad blocker is chosen, by extension ID. Only one ever runs: the old
    /// copy only where it is the only one.
    public static func switches(for choice: AdBlocker, hasCurrent: Bool, hasOld: Bool) -> [String: Bool] {
        var switches: [String: Bool] = [:]
        if hasCurrent { switches[extensionID] = choice == .uBlockOrigin }
        if hasOld { switches[webStoreID] = choice == .uBlockOrigin && !hasCurrent }
        return switches
    }

    private final class UpdateManifestReader: NSObject, XMLParserDelegate {
        let appID: String
        var inApp = false
        var codebase: String?
        var version: String?

        init(appID: String) { self.appID = appID }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if name == "app" { inApp = attributes["appid"] == appID }
            if name == "updatecheck", inApp, codebase == nil {
                codebase = attributes["codebase"]
                version = attributes["version"]
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "app" { inApp = false }
        }
    }
}

extension CrxPackage {
    /// The extension ID a CRX3 package says it is: its signed header's crx_id, as Chrome's letters (a–p for each half
    /// byte). Chrome refuses a package whose signature doesn't cover it, so a package that says uBlock Origin's ID and
    /// installs is uBlock Origin's. Nil for anything else, or a header cut short.
    public static func extensionID(_ bytes: [UInt8]) -> String? {
        guard check(header: bytes) == .crx3, bytes.count >= 12 else { return nil }
        let length = Int(bytes[8]) | Int(bytes[9]) << 8 | Int(bytes[10]) << 16 | Int(bytes[11]) << 24
        guard length > 0, bytes.count >= 12 + length else { return nil }
        // CrxFileHeader: field 10000 is the signed header data, whose field 1 is the crx_id.
        guard let signed = Protobuf.bytes(field: 10000, in: bytes[12..<(12 + length)]),
              let id = Protobuf.bytes(field: 1, in: signed), id.count == 16 else { return nil }
        let letters = Array("abcdefghijklmnop")
        return String(id.flatMap { [letters[Int($0 >> 4)], letters[Int($0 & 0xF)]] })
    }

    /// Just enough of protocol buffers to find a length-delimited field.
    private enum Protobuf {
        static func bytes(field wanted: Int, in message: ArraySlice<UInt8>) -> ArraySlice<UInt8>? {
            var i = message.startIndex
            func varint() -> Int? {
                var value = 0, shift = 0
                while i < message.endIndex, shift < 63 {
                    let byte = message[i]
                    i += 1
                    value |= Int(byte & 0x7F) << shift
                    if byte < 0x80 { return value }
                    shift += 7
                }
                return nil
            }
            while i < message.endIndex {
                guard let key = varint() else { return nil }
                switch key & 7 {
                case 0: guard varint() != nil else { return nil }
                case 2:
                    guard let length = varint(), length >= 0, message.endIndex - i >= length else { return nil }
                    if key >> 3 == wanted { return message[i..<(i + length)] }
                    i += length
                default: return nil
                }
            }
            return nil
        }
    }
}
