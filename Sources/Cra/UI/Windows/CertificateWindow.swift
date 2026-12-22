import AppKit
import SecurityInterface

/// The Site Control Center's lock (GitHub #90): the page's certificate chain in macOS's
/// certificate sheet, trust evaluated for the host, as Arc opens Chromium's viewer from it.
/// Like Chrome's SSLCertificateViewerMac, the sheet hangs off a clear window laid over the
/// browser window, so the page's own child windows can't cover it.
@MainActor
final class CertificateWindow: NSObject {
    private static var current: CertificateWindow?
    private let overlay: NSWindow

    /// `certificates`: DER, the server's first, then its issuers.
    static func show(_ certificates: [Data], host: String, over window: NSWindow) {
        let chain = certificates.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
        var trust: SecTrust?
        guard current == nil, !chain.isEmpty, sheetCanList(chain),
              SecTrustCreateWithCertificates(chain as CFArray, SecPolicyCreateSSL(true, host as CFString), &trust) == errSecSuccess,
              let trust else { return }
        // Only what Chromium already fetched; no revocation or issuer requests from here.
        SecTrustSetNetworkFetchAllowed(trust, false)
        let viewer = CertificateWindow(over: window)
        current = viewer
        SFCertificatePanel.shared().beginSheet(for: viewer.overlay, modalDelegate: viewer,
                                               didEnd: #selector(sheetDidEnd(_:returnCode:contextInfo:)), contextInfo: nil,
                                               trust: trust, showGroup: true)
    }

    /// Whether macOS's sheet can list these certificates. It titles each row from fields an older parser
    /// (SecurityFoundation's SFCertificateData) reads, and that parser finds none in an Ed25519 or ML-DSA certificate:
    /// drawing that row threw, and Cra quit (crash-certificate-sheet-unreadable). The Site Control Center offers the
    /// lock only for a chain the sheet can list.
    static func sheetCanList(_ certificates: [Data]) -> Bool {
        sheetCanList(certificates.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) })
    }

    private static func sheetCanList(_ chain: [SecCertificate]) -> Bool {
        // A macOS without the parser has a sheet that doesn't use it either.
        guard let parser = NSClassFromString("SFCertificateData") as? NSObject.Type else { return true }
        let read = NSSelectorFromString("setCertificate:")
        guard parser.instancesRespond(to: read), parser.instancesRespond(to: NSSelectorFromString("numCertFields")) else { return true }
        return chain.allSatisfy { certificate in
            let fields = parser.init()
            _ = fields.perform(read, with: certificate)
            return (fields.value(forKey: "numCertFields") as? Int ?? 0) > 0
        }
    }

    private init(over window: NSWindow) {
        overlay = NSWindow(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.ignoresMouseEvents = true
        overlay.isReleasedWhenClosed = false
        super.init()
        window.addChildWindow(overlay, ordered: .above)
    }

    @objc private func sheetDidEnd(_ sheet: NSWindow, returnCode: Int, contextInfo: UnsafeMutableRawPointer?) {
        overlay.parent?.removeChildWindow(overlay)
        overlay.orderOut(nil)
        Self.current = nil
    }
}
