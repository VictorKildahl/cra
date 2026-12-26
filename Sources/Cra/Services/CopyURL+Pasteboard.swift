import AppKit

extension CopyURL {
    static func put(_ text: String, on pasteboard: NSPasteboard) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if let url = webAddress(text) {
            item.setString(url.absoluteString, forType: .URL)
        }
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
    }
}
