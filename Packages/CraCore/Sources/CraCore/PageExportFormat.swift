import Foundation

/// The DevTools request behind each format in File ▸ Save Page As.
public enum PageExportFormat: Sendable {
    case singleFile, htmlOnly

    public var request: (method: String, params: String) {
        switch self {
        case .singleFile:
            return ("Page.captureSnapshot", #"{"format":"mhtml"}"#)
        case .htmlOnly:
            // JSON decoding must leave the newline escape for JavaScript to interpret.
            return ("Runtime.evaluate", #"{"expression":"'<!DOCTYPE html>\\n'+document.documentElement.outerHTML","returnByValue":true}"#)
        }
    }
}

/// File ▸ Save Page As (⇧⌘S) on a PDF (GitHub #1699): Arc saves the PDF itself, as Chrome's ⌘S does, where a web
/// page gets the Format sheet. Cra asks the page what it holds first (its MIME type, which Chrome's PDF viewer keeps
/// as `application/pdf`); a PDF is downloaded from its own address as any download is, into the Downloads folder
/// or where Settings ▸ Downloads says to ask.
public enum SavePageAs {
    public enum Action: Equatable, Sendable { case chooseFormat, downloadDocument }

    /// The DevTools request that reads what the page holds.
    public static let probe = (method: "Runtime.evaluate",
                               params: #"{"expression":"document.contentType","returnByValue":true}"#)

    /// What Save Page As does with a page of that MIME type (the probe's answer; nil when the page didn't answer).
    public static func action(contentType: String?) -> Action {
        let mime = contentType?.split(separator: ";", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespaces).lowercased()
        return mime == "application/pdf" ? .downloadDocument : .chooseFormat
    }

    /// The probe's reply (Runtime.evaluate's JSON) as the page's MIME type.
    public static func contentType(fromProbeReply reply: String?) -> String? {
        guard let data = reply?.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (o["result"] as? [String: Any])?["value"] as? String
    }

    /// The DevTools request that downloads the page from its own address: a same-origin link with `download`,
    /// clicked as the user's, so Chromium saves the file rather than showing it again.
    public static let download = (method: "Runtime.evaluate",
                                  params: #"{"expression":"(()=>{const a=document.createElement('a');a.href=location.href;a.download='';document.documentElement.appendChild(a);a.click();a.remove();return 'downloading'})()","returnByValue":true,"userGesture":true}"#)
}
