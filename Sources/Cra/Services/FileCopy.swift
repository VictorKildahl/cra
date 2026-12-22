import AppKit
import ImageIO
import UniformTypeIdentifiers

/// A file copied from the Library (a Media tile or its preview, a row of the downloads list or Library ▸ Downloads): one
/// thing on the clipboard, the file itself, which pastes into the Finder, Mail, a chat or a web page, and for a picture
/// also the picture, for apps that paste images and not files. As two things, the picture and the file, it pasted twice;
/// as the file alone, an app that takes only images pasted nothing (X DM, 22 Dec 2026).
final class FileCopy: NSObject, NSPasteboardWriting {
    private let url: URL
    /// The picture file's bytes, read when it is copied, so it still pastes once the file is moved or in the Trash.
    private let picture: Data?

    init(_ url: URL) {
        self.url = url
        let type = UTType(filenameExtension: url.pathExtension)
        picture = type?.conforms(to: .image) == true ? (try? Data(contentsOf: url)).flatMap { Self.isPicture($0) ? $0 : nil } : nil
    }

    static func put(_ url: URL, on pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.writeObjects([FileCopy(url)])
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        picture == nil ? [.fileURL] : [.fileURL, .png, .tiff]
    }

    /// The picture is converted only when an app asks for it: a screenshot is tens of megabytes as TIFF.
    func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == .fileURL ? [] : .promised
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        switch type {
        case .fileURL: (url as NSURL).pasteboardPropertyList(forType: type)
        case .png: picture.flatMap { Self.converted($0, to: .png) }
        case .tiff: picture.flatMap { Self.converted($0, to: .tiff) }
        default: nil
        }
    }

    /// Whether macOS can draw it: an SVG is an image by its type, but has no pixels to paste.
    private static func isPicture(_ data: Data) -> Bool {
        CGImageSourceCreateWithData(data as CFData, nil).map { CGImageSourceGetCount($0) > 0 } ?? false
    }

    /// The picture as `type`, its size on screen and its colours kept, and a photo taken sideways turned upright: the
    /// apps this is for don't all read the turn a photo's file carries.
    private static func converted(_ data: Data, to type: UTType) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        if type == .png, CGImageSourceGetType(source) as String? == UTType.png.identifier { return data }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        if (info[kCGImagePropertyOrientation] as? Int ?? 1) == 1 {
            CGImageDestinationAddImageFromSource(destination, source, 0, nil)
        } else {
            let side = max(info[kCGImagePropertyPixelWidth] as? Int ?? 0, info[kCGImagePropertyPixelHeight] as? Int ?? 0)
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: side]
            guard let upright = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            CGImageDestinationAddImage(destination, upright, info.filter { [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight].contains($0.key) } as CFDictionary)
        }
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}
