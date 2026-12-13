import AppKit

extension NSMenuItem {
    nonisolated(unsafe) private static var visibleImageKey: UInt8 = 0

    /// Space identifiers, layout previews and extension icons are part of the choice itself, even with decorative
    /// menu icons hidden (macOS 27).
    func setVisibleImage(_ image: NSImage?) {
        self.image = image
        objc_setAssociatedObject(self, &Self.visibleImageKey, image == nil ? nil : true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        if #available(macOS 27, *) {
            preferredImageVisibility = image == nil ? .automatic : .visible
        }
    }

    /// Whether the row asked for its picture to show where macOS 27 hides menu icons. Older macOS shows every
    /// picture, so there it reads the request itself, and a test there still sees a row that forgot to ask.
    var requestsVisibleImage: Bool {
        guard image != nil else { return false }
        if #available(macOS 27, *) { return preferredImageVisibility == .visible }
        return objc_getAssociatedObject(self, &Self.visibleImageKey) != nil
    }
}
