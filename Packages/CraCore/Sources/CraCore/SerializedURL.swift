import Foundation

/// A link that has already been escaped by a browser or a URL template. Raw search terms
/// and local filenames still need their own escaping before they become addresses.
public enum SerializedURL {
    public static func parse(_ address: String, relativeTo base: URL? = nil) -> URL? {
        guard let original = URL(string: address, relativeTo: base) else { return nil }
        guard original.relativeString != address else { return original.absoluteURL }

        // A literal | in Office's ofe|u| or [] in a query makes URL(string:) escape that
        // whole component again on macOS 27 (%20 becomes %2520, https: becomes https%3A).
        // Reading the bytes escapes just the stray characters. It also accepts bad ports
        // and can spell a host differently, so keep Foundation's validation and authority.
        guard let encoded = URL(dataRepresentation: Data(address.utf8), relativeTo: base)?.absoluteString,
              let repaired = URL(string: encoded, encodingInvalidCharacters: false),
              let before = URLComponents(url: original, resolvingAgainstBaseURL: true),
              let after = URLComponents(url: repaired, resolvingAgainstBaseURL: false),
              before.scheme != nil, before.scheme == after.scheme,
              before.encodedHost == after.encodedHost, before.port == after.port,
              before.percentEncodedUser == after.percentEncodedUser,
              before.percentEncodedPassword == after.percentEncodedPassword else { return original.absoluteURL }
        return repaired
    }
}
