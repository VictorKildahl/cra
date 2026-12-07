import AppKit

/// File promises a drag left on the drag pasteboard. An NSFilePromiseProvider (what AppKit, WebKit and SwiftUI
/// drags write for a file to come) stays there after the drop and holds its delegate weakly. When Chromium posts
/// NSApplicationWillTerminateNotification as the last window goes, AppKit's own observer resolves every promise
/// Cra still owns; a provider whose delegate is gone has no file name to give, and -[NSPasteboardItem
/// setString:forType:] raises "Invalid parameter not satisfying: string", so Cra ended in a crash report
/// (crash-quit-file-promise). AppKit's observer runs before any Cra could add, so Cra drops them as it decides to
/// quit. No drag is under way then, and nothing reads a finished drag's pasteboard.
enum DragPasteboardPromises {
    /// Written by every NSFilePromiseProvider.
    static let promiseID = NSPasteboard.PasteboardType("com.apple.pasteboard.NSFilePromiseID")

    /// Empties the drag pasteboard when it holds a file promise; true when it did.
    @discardableResult
    static func dropBeforeQuit(_ pasteboard: NSPasteboard = NSPasteboard(name: .drag)) -> Bool {
        guard pasteboard.types?.contains(promiseID) == true else { return false }
        pasteboard.clearContents()
        CraLog.note("quit: dropped a file promise left on the drag pasteboard")
        return true
    }

    /// For the staleFilePromise hook: the promise a finished drag leaves, its delegate already gone. True when the
    /// delegate is gone, as it is in the crash reports.
    static func leaveStalePromise(_ pasteboard: NSPasteboard = NSPasteboard(name: .drag)) -> Bool {
        let provider = { () -> NSFilePromiseProvider in
            let delegate = Delegate()
            return NSFilePromiseProvider(fileType: "public.png", delegate: delegate)
        }()
        pasteboard.clearContents()
        pasteboard.writeObjects([provider])
        return provider.delegate == nil
    }

    private final class Delegate: NSObject, NSFilePromiseProviderDelegate {
        func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { "Cra.png" }
        func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                 completionHandler: @escaping (Error?) -> Void) { completionHandler(nil) }
    }
}
