import AppKit

/// The Site Control Center's lock opens macOS's certificate sheet (#90). The sheet lists the chain by fields an older
/// parser reads, and that parser finds none in an Ed25519 or ML-DSA certificate: drawing such a row's title threw, and
/// Cra quit (crash-certificate-sheet-unreadable). Real offscreen windows, Apple's real sheet, no Chromium.
@main
enum CertificateWindowTests {
    private static var checks = 0

    @MainActor
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        aReadableChainOpensTheSheet()
        anUnreadableIssuerOpensNoSheet()
        anUnreadableLeafOpensNoSheet()

        print("Certificate window: \(checks) checks passed")
    }

    // promise: #90
    /// The lock shows the page's chain, leaf first, in macOS's sheet over the browser window.
    @MainActor
    private static func aReadableChainOpensTheSheet() {
        let chain = [fixture("leaf"), fixture("rsa-ca")]
        expect(CertificateWindow.sheetCanList(chain), "macOS's sheet can list an RSA leaf and its RSA issuer")
        let browser = window()
        CertificateWindow.show(chain, host: "example.test", over: browser)
        guard let sheet = openSheet(over: browser) else { fail("the lock opens the certificate sheet over the browser window") }
        expect(titles(in: sheet).contains { $0.contains("example.test") }, "the sheet lists the page's certificate")
        expect(titles(in: sheet).contains { $0.contains("Cra Test RSA CA") }, "the sheet lists its issuer")
        close(sheet, over: browser)
    }

    // promise: crash-certificate-sheet-unreadable
    /// A leaf the parser reads, issued by an Ed25519 CA it can't: the CA's row has no title, and drawing it threw.
    @MainActor
    private static func anUnreadableIssuerOpensNoSheet() {
        let chain = [fixture("leaf-under-ed25519-ca"), fixture("ed25519-ca")]
        expect(!CertificateWindow.sheetCanList(chain), "macOS's sheet can't list a chain with an Ed25519 issuer")
        expect(CertificateWindow.sheetCanList([fixture("leaf-under-ed25519-ca")]), "the leaf alone is readable: the issuer decides")
        let browser = window()
        CertificateWindow.show(chain, host: "example.test", over: browser)
        drawWhatOpened(over: browser)
        expect(openSheet(over: browser) == nil, "a chain the sheet can't list opens no sheet")
        afterwardsAReadableChainStillOpens(over: browser)
    }

    // promise: crash-certificate-sheet-unreadable
    /// A post-quantum (ML-DSA) leaf: nothing in it is readable to the sheet.
    @MainActor
    private static func anUnreadableLeafOpensNoSheet() {
        let chain = [fixture("ml-dsa")]
        expect(!CertificateWindow.sheetCanList(chain), "macOS's sheet can't list an ML-DSA certificate")
        expect(!CertificateWindow.sheetCanList([fixture("ed25519-ca")]), "macOS's sheet can't list an Ed25519 certificate")
        let browser = window()
        CertificateWindow.show(chain, host: "example.test", over: browser)
        drawWhatOpened(over: browser)
        expect(openSheet(over: browser) == nil, "an ML-DSA certificate opens no sheet")
        afterwardsAReadableChainStillOpens(over: browser)
    }

    /// The refused chain leaves nothing behind: the next lock click shows its sheet.
    @MainActor
    private static func afterwardsAReadableChainStillOpens(over browser: NSWindow) {
        CertificateWindow.show([fixture("leaf"), fixture("rsa-ca")], host: "example.test", over: browser)
        guard let sheet = openSheet(over: browser) else { fail("after a refused chain, a readable one still opens its sheet") }
        close(sheet, over: browser)
    }

    // MARK: Helpers

    /// Draws any sheet that opened and asks its list for every row's title, as AppKit does on screen.
    @MainActor
    private static func drawWhatOpened(over browser: NSWindow) {
        guard let sheet = openSheet(over: browser) else { return }
        sheet.displayIfNeeded()
        _ = titles(in: sheet)
    }

    @MainActor
    private static func openSheet(over browser: NSWindow) -> NSWindow? {
        browser.childWindows?.lazy.compactMap(\.attachedSheet).first
    }

    @MainActor
    private static func titles(in sheet: NSWindow) -> [String] {
        guard let table = tables(in: sheet.contentView).first, let source = table.dataSource,
              let column = table.tableColumns.first else { return [] }
        let rows = source.numberOfRows?(in: table) ?? 0
        return (0..<rows).map { row in
            let value = source.tableView?(table, objectValueFor: column, row: row)
            return (value as? NSAttributedString)?.string ?? (value as? String) ?? ""
        }
    }

    private static func tables(in view: NSView?) -> [NSTableView] {
        guard let view else { return [] }
        return (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap { tables(in: $0) }
    }

    @MainActor
    private static func close(_ sheet: NSWindow, over browser: NSWindow) {
        sheet.sheetParent?.endSheet(sheet)
        sheet.orderOut(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        expect(openSheet(over: browser) == nil, "closing the sheet takes its overlay away")
    }

    private static func fixture(_ name: String) -> Data {
        guard let data = FileManager.default.contents(atPath: "Tests/Fixtures/Certificates/\(name).der") else {
            fail("fixture \(name).der is missing")
        }
        return data
    }

    /// Borderless at -10000 keeps the test off screen (AppKit pulls a titled window onto the display).
    @MainActor
    private static func window() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 900, height: 700), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.orderFront(nil)
        return w
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        guard condition() else { fail(message) }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("FAIL: \(message)\n".utf8))
        exit(1)
    }
}
