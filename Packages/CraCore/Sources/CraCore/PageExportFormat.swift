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
