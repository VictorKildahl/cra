import Testing
@testable import CraCore

/// Which kind of sign-in an imported password is saved for. Chromium only offers one of the same kind.
struct SavedLoginSchemeTests {
    @Test("An imported password keeps the kind its browser saved it with", .bug("https://github.com/crabrowser/cra/issues/2492"))
    func keepsTheSourcesKind() {
        #expect(SavedLoginScheme.forImport(source: 1, realm: "https://router.example/Admin") == 1)
        #expect(SavedLoginScheme.forImport(source: 2, realm: "https://router.example/Admin") == 2)
        #expect(SavedLoginScheme.forImport(source: 0, realm: "https://example.com/") == 0)
        #expect(SavedLoginScheme.forImport(source: 3, realm: "proxy.example:8080/Proxy") == 3)
        #expect(SavedLoginScheme.forImport(source: 4, realm: "https://example.com/") == 4)
    }

    @Test("Without a kind the realm tells: text after the origin is a sign-in box's", .bug("https://github.com/crabrowser/cra/issues/2492"))
    func readsTheRealm() {
        #expect(SavedLoginScheme.forImport(source: nil, realm: "https://router.example/Admin area") == 1)
        #expect(SavedLoginScheme.forImport(source: nil, realm: "http://127.0.0.1:8080/Grüße") == 1)
        #expect(SavedLoginScheme.forImport(source: nil, realm: "https://example.com/") == 0)
        #expect(SavedLoginScheme.forImport(source: nil, realm: "https://example.com") == 0)
        #expect(SavedLoginScheme.forImport(source: 9, realm: "https://router.example/Admin") == 1)
    }

    @Test("Importing again corrects a sign-in box's password saved as another kind", .bug("https://github.com/crabrowser/cra/issues/2492"))
    func importingAgainCorrects() {
        #expect(SavedLoginScheme.corrects(saved: 1, source: 2, realm: "https://router.example/Files"))
        #expect(SavedLoginScheme.corrects(saved: 0, source: 1, realm: "https://router.example/Files"))
        #expect(!SavedLoginScheme.corrects(saved: 2, source: 2, realm: "https://router.example/Files"))
        #expect(!SavedLoginScheme.corrects(saved: 1, source: 0, realm: "https://router.example/Files"))
        #expect(!SavedLoginScheme.corrects(saved: 0, source: 4, realm: "https://example.com/"))
    }

    @Test("Only a form's password with a sign-in box's realm needs repair", .bug("https://github.com/crabrowser/cra/issues/2492"))
    func needsRepair() {
        #expect(SavedLoginScheme.needsRepair(scheme: 0, realm: "https://router.example/Admin"))
        #expect(!SavedLoginScheme.needsRepair(scheme: 0, realm: "https://example.com/"))
        #expect(!SavedLoginScheme.needsRepair(scheme: 1, realm: "https://router.example/Admin"))
        #expect(!SavedLoginScheme.needsRepair(scheme: 2, realm: "https://router.example/Admin"))
        // An Android app's and a "Sign in with" password have other addresses.
        #expect(!SavedLoginScheme.needsRepair(scheme: 0, realm: "android://hash@com.example.app/"))
        #expect(!SavedLoginScheme.needsRepair(scheme: 0, realm: "federation://example.com/accounts.example.com"))
    }
}
