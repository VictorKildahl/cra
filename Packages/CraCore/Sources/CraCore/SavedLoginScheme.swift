/// Which kind of sign-in a saved password belongs to: Chromium's `scheme` in its Login Data (PasswordForm::Scheme).
/// Chromium only offers a password for the kind it was saved with, so one saved as a page form's never fills the
/// browser's own sign-in box (#2492).
public enum SavedLoginScheme {
    /// A form on a page.
    public static let form: Int64 = 0
    /// The browser's sign-in box, HTTP Basic.
    public static let basic: Int64 = 1
    /// The kinds Chromium knows: form, Basic, Digest, other (a proxy, NTLM) and a form with only a user name.
    private static let known: ClosedRange<Int64> = 0...4

    /// The kind to save an imported password as: the other browser's own when it names one, else what `realm` says. A
    /// form's realm is the site's origin and a slash; a sign-in box's has the server's realm after it. Nothing there
    /// tells Basic from Digest, and Basic is by far the common one.
    public static func forImport(source: Int64?, realm: String) -> Int64 {
        if let source, known.contains(source) { return source }
        return namesSignInBox(realm) ? basic : form
    }

    /// Whether a password in Cra's own store was imported as a form's though it's a sign-in box's. Chromium never
    /// writes that pair itself.
    public static func needsRepair(scheme: Int64, realm: String) -> Bool { scheme == form && namesSignInBox(realm) }

    /// Whether importing a password Cra already has puts its kind right: a sign-in box's, saved as another kind than the
    /// other browser says.
    public static func corrects(saved: Int64?, source: Int64, realm: String) -> Bool {
        source != form && known.contains(source) && saved != source && namesSignInBox(realm)
    }

    private static func namesSignInBox(_ realm: String) -> Bool {
        guard let slashes = realm.range(of: "://"), ["http", "https"].contains(realm[..<slashes.lowerBound].lowercased()),
              let slash = realm[slashes.upperBound...].firstIndex(of: "/") else { return false }
        return realm.index(after: slash) < realm.endIndex
    }
}
