import AppKit
import CryptoKit
import ImageIO
import Observation

/// Favicons keyed by host or by a tab's own icon (FaviconKey). Chromium hands us PNG bytes through the bridge;
/// we keep them in memory and on disk so the sidebar is populated on launch
/// before any tab has loaded (Arc: SidebarItemsFaviconCache).
@MainActor
@Observable
final class FaviconCache {
    nonisolated static let keysDidChange = Notification.Name("CraFaviconCacheKeysDidChange")
    nonisolated static let changedKeysUserInfoKey = "keys"

    /// Bumped only for real icon updates (`store`, `removeCustomIcon`, `reset`),
    /// never for disk read-throughs, LRU evictions, or memory-pressure trims, so
    /// reading more keys than `capacity` in one sidebar pass settles without thrashing.
    private var revision: UInt64 = 0

    var images: [String: NSImage] {
        _ = revision
        return cached
    }

    @ObservationIgnored private var cached: [String: NSImage] = [:]

    @ObservationIgnored private var attemptedDiskLoad: Set<String> = []

    @ObservationIgnored private var dominant: [String: String] = [:]

    @ObservationIgnored private var selectionPalettes: [String: [String]] = [:]

    @ObservationIgnored private var mainColors: [String: String] = [:]

    @ObservationIgnored private var glyphTone: [String: Bool?] = [:]

    @ObservationIgnored private var accessOrder: [String: UInt64] = [:]

    @ObservationIgnored private var accessCounter: UInt64 = 0

    @ObservationIgnored private var entryBytes: [String: Int] = [:]

    @ObservationIgnored private(set) var cachedBytes: Int = 0

    @ObservationIgnored let capacity: Int

    @ObservationIgnored let maxBytes: Int

    /// A fingerprint of what each key holds, so the same icon reported again changes nothing (#1374). Bookkeeping, not
    /// state anything draws from, so Observation ignores it.
    @ObservationIgnored fileprivate var storeCheck = FaviconStoreCheck()

    init(capacity: Int = 2048, maxBytes: Int = 32 * 1024 * 1024) {
        self.capacity = max(1, capacity)
        self.maxBytes = max(1, maxBytes)
    }

    var cachedCount: Int { cached.count }
}

extension FaviconCache {
    private static let persistenceQueue = DispatchQueue(label: "dk.kildahl.cra.favicons", qos: .utility)

    /// FaviconKey.key(for:), for code written before it moved to CraCore (#51).
    static func key(for urlString: String) -> String? { FaviconKey.key(for: urlString) }

    /// The icon under `key`, else under what it falls back to: a tab's own icon not on disk (cleared, or
    /// saved by an incognito page) shows its section's (#909), then its site's (#211).
    func image(forKey key: String?) -> NSImage? {
        guard let key else { return nil }
        return FaviconKey.chain(of: key).lazy.compactMap { self.storedImage($0) }.first
    }

    /// Whether the row reading `key` has its own icon, not only its host's, which any page on the host
    /// overwrites (#909): a row without asks SiteIconLoader for its section's.
    func hasOwnImage(forKey key: String?) -> Bool {
        guard let key else { return false }
        return FaviconKey.ownKeys(of: key).contains { storedImage($0) != nil }
    }

    /// What is stored under exactly `key`, in memory or on disk.
    func storedImage(_ key: String) -> NSImage? {
        _ = revision
        if let img = cached[key] {
            touch(key)
            return img
        }
        guard !attemptedDiskLoad.contains(key) else { return nil }
        if attemptedDiskLoad.count >= max(capacity * 4, 256) { attemptedDiskLoad.removeAll(keepingCapacity: true) }
        attemptedDiskLoad.insert(key)
        let maxSide = Self.isCustom(key) ? Self.maxCustomSide : Self.maxStoredSide
        guard let img = Self.loadFromDisk(at: AppPaths.favicons.appendingPathComponent(Self.fileName(key)), maxSide: maxSide) else { return nil }
        cached[key] = img
        recordBytes(img, forKey: key)
        touch(key)
        evictIfNeeded()
        return img
    }

    func image(for urlString: String) -> NSImage? { image(forKey: FaviconKey.sectionKey(for: urlString)) }

    /// Spatial logo colors for the selected favorite's outline, cached until the icon changes.
    func selectionColors(forKey key: String?) -> [String]? {
        guard let key else { return nil }
        if let colors = selectionPalettes[key] { return colors }
        guard let image = image(forKey: key),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let colors = Self.computeSelectionColors(cg) else { return nil }
        selectionPalettes[key] = colors
        return colors
    }

    /// The icon's main colour for the open favorite's rim (Arc's FaviconDominantColorFetcher, #1048),
    /// cached until the icon changes; nil for an icon without colour of its own.
    func mainColor(forKey key: String?) -> String? {
        guard let key else { return nil }
        if let c = mainColors[key] { return c.isEmpty ? nil : c }
        guard let image = image(forKey: key),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let pixels = Self.render32RGBA(cg) else { return nil }
        let color = FavoriteSelectionTint.mainColor(rgba: pixels, width: 32, height: 32)
        mainColors[key] = color ?? ""
        return color
    }

    /// Average colour of the favicon's opaque pixels as "#RRGGBB" (Arc tints
    /// the toolbar with the favicon's dominant colour when a page has no
    /// theme-color).
    func dominantColor(forKey key: String?) -> String? {
        guard let key else { return nil }
        if let c = dominant[key] { return c.isEmpty ? nil : c }
        guard let img = image(forKey: key), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = 16, h = 16
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var r = 0, g = 0, b = 0, n = 0
        for i in stride(from: 0, to: buf.count, by: 4) where buf[i + 3] > 200 {
            r += Int(buf[i]); g += Int(buf[i + 1]); b += Int(buf[i + 2]); n += 1
        }
        guard n > 40 else { dominant[key] = ""; return nil }
        let hex = String(format: "#%02X%02X%02X", r / n, g / n, b / n)
        dominant[key] = hex
        return hex
    }

    /// For a one-color gray glyph on a transparent background (GitHub's
    /// octocat, black or white depending on the page's color scheme): true when
    /// it is dark, false when light, nil for any other icon. Such glyphs vanish
    /// on a tile of their own tone. Custom icons are left as picked, but for a picked symbol (#640),
    /// drawn in black so that it turns light on a dark space as a site's glyph does.
    func glyphIsDark(forKey key: String?) -> Bool? {
        guard let key, !Self.isCustom(key) || TabCustomIcon.followsTheme(key: key) else { return nil }
        if let v = glyphTone[key] { return v }
        guard let img = image(forKey: key), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let buf = Self.render32RGBA(cg) else { return nil }
        let v = Self.glyphIsDark(from32RGBA: buf)
        glyphTone[key] = .some(v)
        return v
    }

    nonisolated private static func render32RGBA(_ cg: CGImage) -> [UInt8]? {
        let size = 32
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let ctx = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
        return pixels
    }

    nonisolated private static func glyphIsDark(from32RGBA buf: [UInt8]) -> Bool? {
        let w = 32, h = 32
        var opaque = 0, dark = 0, light = 0
        for i in stride(from: 0, to: buf.count, by: 4) where buf[i + 3] > 128 {
            let a = Double(buf[i + 3])
            let r = Double(buf[i]) / a, g = Double(buf[i + 1]) / a, b = Double(buf[i + 2]) / a
            opaque += 1
            guard max(r, g, b) - min(r, g, b) < 0.15 else { continue }
            let l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            if l < 0.3 { dark += 1 } else if l > 0.75 { light += 1 }
        }
        // Mostly see-through and almost every visible pixel the same gray.
        var v: Bool?
        if opaque > 20, opaque < w * h * 85 / 100 {
            if Double(dark) / Double(opaque) > 0.92 { v = true } else if Double(light) / Double(opaque) > 0.92 { v = false }
        }
        return v
    }

    nonisolated private static func computeSelectionColors(_ cg: CGImage) -> [String]? {
        let size = 16
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let context = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
        return FavoriteSelectionTint.sample(rgba: pixels, width: size, height: size)
    }

    /// Forget in-memory state so files added on disk (imports) are picked up.
    func reset() {
        cached = [:]
        attemptedDiskLoad = []
        dominant = [:]
        selectionPalettes = [:]
        mainColors = [:]
        glyphTone = [:]
        accessOrder = [:]
        accessCounter = 0
        entryBytes = [:]
        cachedBytes = 0
        storeCheck.forgetAll()
        revision &+= 1
        NotificationCenter.default.post(name: Self.keysDidChange, object: self)
    }

    func trimForMemoryPressure(keep: Int = 64) {
        let target = max(0, min(keep, capacity))
        dominant = [:]
        selectionPalettes = [:]
        mainColors = [:]
        glyphTone = [:]
        attemptedDiskLoad = []
        evict(to: target, maxBytes: .max)
    }

    private func touch(_ key: String) {
        accessCounter &+= 1
        accessOrder[key] = accessCounter
    }

    private func recordBytes(_ image: NSImage, forKey key: String) {
        if let old = entryBytes[key] { cachedBytes -= old }
        let bytes = Self.estimatedBytes(of: image)
        entryBytes[key] = bytes
        cachedBytes += bytes
    }

    @discardableResult
    private func removeCached(_ key: String) -> Bool {
        let removed = cached.removeValue(forKey: key) != nil
        dominant.removeValue(forKey: key)
        selectionPalettes.removeValue(forKey: key)
        mainColors.removeValue(forKey: key)
        glyphTone.removeValue(forKey: key)
        attemptedDiskLoad.remove(key)
        accessOrder.removeValue(forKey: key)
        if let bytes = entryBytes.removeValue(forKey: key) { cachedBytes -= bytes }
        storeCheck.forget(key)
        return removed
    }

    private func evictIfNeeded() {
        evict(to: capacity, maxBytes: maxBytes)
    }

    private func evict(to limit: Int, maxBytes byteLimit: Int) {
        guard cached.count > limit || cachedBytes > byteLimit else { return }
        let ordered = accessOrder.sorted { $0.value < $1.value }
        for (key, _) in ordered {
            let overCount = cached.count > limit
            let overBytes = cachedBytes > byteLimit && cached.count > 1
            guard overCount || overBytes else { break }
            removeCached(key)
        }
    }

    nonisolated static func isCustom(_ key: String) -> Bool { key.hasPrefix("custom-") }

    /// Fits an image the user picked into a 256px square and caches it under a
    /// fresh key, so a replaced icon never shows a stale copy.
    func importCustomIcon(from url: URL) -> String? {
        NSImage(contentsOf: url).flatMap { importCustomIcon($0, prefix: "custom-") }
    }

    /// A picture as a custom icon under a fresh key that starts with `prefix` (TabCustomIcon).
    func importCustomIcon(_ src: NSImage, prefix: String) -> String? {
        guard src.size.width > 0, src.size.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 256, pixelsHigh: 256, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        let side: CGFloat = 256
        let scale = min(side / src.size.width, side / src.size.height)
        let size = NSSize(width: src.size.width * scale, height: src.size.height * scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        src.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: 128, height: 128)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        let key = prefix + UUID().uuidString.lowercased()
        store(img, forKey: key)
        return key
    }

    /// The picture under `key` stored again under `copy`, for a group's Duplicate (TabGroupEdits.Duplicate.icons): each
    /// group owns its picture, so a later pick on one throws away only its own.
    func copyCustomIcon(_ key: String, to copy: String) {
        guard let image = storedImage(key) else { return }
        store(image, forKey: copy)
    }

    func removeCustomIcon(_ key: String) {
        guard Self.isCustom(key) else { return }
        let removed = removeCached(key)
        storeCheck.forget(key)
        if removed {
            revision &+= 1
            NotificationCenter.default.post(name: Self.keysDidChange, object: self,
                                            userInfo: [Self.changedKeysUserInfoKey: Set([key])])
        }
        try? FileManager.default.removeItem(at: AppPaths.favicons.appendingPathComponent(Self.fileName(key)))
    }

    /// `persist` false keeps the icon in memory only (incognito pages). The same pixels again, which Chromium reports on
    /// every load and for each icon candidate, change nothing: no sidebar list rebuilds and no file is written (#1374).
    func store(_ image: NSImage, forKey key: String, persist: Bool = true) {
        store(image, forKeys: [key], persist: persist)
    }

    func store(_ image: NSImage, forKeys keys: [String], persist: Bool = true) {
        guard !keys.isEmpty else { return }
        let custom = keys.allSatisfy(Self.isCustom)
        let scaled = Self.downsampled(image, maxSide: custom ? Self.maxCustomSide : Self.maxStoredSide)
        // Chromium hands the same icon over in more than one bitmap layout (premultiplied alpha first, then unpremultiplied
        // alpha last, by turns on GitHub), so the pixels are compared drawn into one layout, not as encoded.
        let fingerprint = Self.fingerprint(of: scaled)
        var toWrite: [(key: String, file: URL, onlyIfMissing: Bool)] = []
        var changedKeys: Set<String> = []
        for key in keys {
            let change: FaviconStoreCheck.Change
            if let fingerprint {
                change = storeCheck.report(fingerprint, forKey: key, persist: persist)
            } else {
                // Pixels that can't be compared are stored as before, and the key's next icon is too.
                storeCheck.forget(key)
                change = .store
            }
            let file = AppPaths.favicons.appendingPathComponent(Self.fileName(key))
            switch change {
            case .none:
                touch(key)
                // Nothing on screen changes. The file is still written when it isn't there: a write that failed (a full
                // disk) is tried again, where each report used to rewrite it (Greptile on #1375).
                if persist { toWrite.append((key, file, true)) }
            case .writeOnly:
                touch(key)
                if persist { toWrite.append((key, file, false)) }
            case .store:
                dominant[key] = nil
                glyphTone[key] = nil
                cached[key] = scaled
                recordBytes(scaled, forKey: key)
                selectionPalettes[key] = nil
                mainColors[key] = nil
                attemptedDiskLoad.remove(key)
                touch(key)
                changedKeys.insert(key)
                if persist { toWrite.append((key, file, false)) }
            }
        }
        if !changedKeys.isEmpty {
            revision &+= 1
            NotificationCenter.default.post(name: Self.keysDidChange, object: self,
                                            userInfo: [Self.changedKeysUserInfoKey: changedKeys])
        }
        evictIfNeeded()
        guard !toWrite.isEmpty else { return }
        guard let cg = scaled.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            for entry in toWrite { storeCheck.forget(entry.key) }
            return
        }
        Self.persistenceQueue.async {
            let pending = toWrite.filter { !$0.onlyIfMissing || !FileManager.default.fileExists(atPath: $0.file.path) }
            guard !pending.isEmpty, let png = Self.pngData(from: cg) else { return }
            for entry in pending {
                try? png.write(to: entry.file, options: .atomic)
            }
        }
    }

    /// Returns once the icon files asked for so far are written (tests).
    static func waitForWrites() { persistenceQueue.sync {} }

    /// Prunes unreferenced on-disk favicon files older than `maxAge` or beyond `maxUnreferenced` off the main thread.
    /// A picture someone chose for a tab or folder always stays: it can't be fetched again.
    nonisolated static func pruneDisk(keepingKeys: Set<String>, maxUnreferenced: Int = 512,
                          maxAge: TimeInterval = 30 * 24 * 3600, now: Date = Date(),
                          folder: URL = AppPaths.favicons) {
        let keptFiles = Set(keepingKeys.map(Self.fileName))
        let cutoff = now.addingTimeInterval(-maxAge)
        let cap = max(0, maxUnreferenced)
        persistenceQueue.async {
            let fm = FileManager.default
            guard let urls = try? fm.contentsOfDirectory(at: folder,
                                                         includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                                         options: [.skipsHiddenFiles]) else { return }
            var candidates: [(url: URL, modified: Date)] = []
            var pruned = 0
            for url in urls {
                let name = url.lastPathComponent
                guard url.pathExtension.lowercased() == "png", !keptFiles.contains(name), !isCustom(name) else { continue }
                guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                      values.isRegularFile == true else { continue }
                let modified = values.contentModificationDate ?? .distantPast
                if modified < cutoff {
                    if (try? fm.removeItem(at: url)) != nil { pruned += 1 }
                } else {
                    candidates.append((url, modified))
                }
            }
            if candidates.count > cap {
                candidates.sort { $0.modified < $1.modified }
                for entry in candidates.prefix(candidates.count - cap) {
                    if (try? fm.removeItem(at: entry.url)) != nil { pruned += 1 }
                }
            }
            if pruned > 0 { CraLog.note("favicons: pruned \(pruned) stale disk files") }
        }
    }

    /// 64 px covers every unzoomed UI surface at 2x (largest: RiseSiteTile at 28 pt = 56 px).
    nonisolated static let maxStoredSide = 64
    nonisolated static let maxCustomSide = 256

    nonisolated static func estimatedBytes(of image: NSImage) -> Int {
        let reps = image.representations
        if !reps.isEmpty {
            let total = reps.reduce(0) { sum, rep in
                sum + max(0, rep.pixelsWide) * max(0, rep.pixelsHigh) * 4
            }
            if total > 0 { return total }
        }
        let w = max(0, Int(image.size.width.rounded(.up)))
        let h = max(0, Int(image.size.height.rounded(.up)))
        return max(1, w * h * 4)
    }

    nonisolated static func downsampled(_ image: NSImage, maxSide: Int = maxStoredSide) -> NSImage {
        let reps = image.representations
        if reps.contains(where: { $0.pixelsWide > largestSource || $0.pixelsHigh > largestSource }) {
            return image
        }
        let needsShrink: Bool
        if reps.isEmpty {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return image }
            needsShrink = max(cg.width, cg.height) > maxSide
        } else {
            needsShrink = reps.contains { $0.pixelsWide > maxSide || $0.pixelsHigh > maxSide }
        }
        guard needsShrink,
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cg.width > 0, cg.height > 0,
              cg.width <= largestSource, cg.height <= largestSource,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return image }
        let scale = Double(maxSide) / Double(max(cg.width, cg.height))
        let w = max(1, Int((Double(cg.width) * scale).rounded()))
        let h = max(1, Int((Double(cg.height) * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let outCG = ctx.makeImage() else { return image }
        let rep = NSBitmapImageRep(cgImage: outCG)
        rep.size = NSSize(width: w, height: h)
        let out = NSImage(size: rep.size)
        out.addRepresentation(rep)
        return out
    }

    nonisolated static func pngData(from cg: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    nonisolated private static func loadFromDisk(at url: URL, maxSide: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = props[kCGImagePropertyPixelWidth] as? Int,
           let h = props[kCGImagePropertyPixelHeight] as? Int {
            guard w > 0, h > 0, max(w, h) <= largestSource else { return nil }
            let cg: CGImage?
            if max(w, h) > maxSide {
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxSide,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCache: false,
                ]
                cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
            } else {
                cg = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
            }
            guard let cg else { return nil }
            let rep = NSBitmapImageRep(cgImage: cg)
            let img = NSImage(size: rep.size)
            img.addRepresentation(rep)
            return img
        }
        return NSImage(contentsOf: url)
    }

    /// A SHA-256 of every bitmap of the image, smallest first, drawn as 8-bit sRGB with premultiplied alpha last: the same
    /// picture gives the same fingerprint whichever layout it arrived in. Nil when a representation can't be drawn (no
    /// pixel size, as a PDF's, or a side over `largestSource`).
    nonisolated static func fingerprint(of image: NSImage) -> Data? {
        let reps = image.representations.sorted { ($0.pixelsWide, $0.pixelsHigh) < ($1.pixelsWide, $1.pixelsHigh) }
        guard !reps.isEmpty, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var hash = SHA256()
        for rep in reps {
            let width = rep.pixelsWide, height = rep.pixelsHigh
            guard width > 0, height > 0, width <= largestSource, height <= largestSource,
                  let cg = rep.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return nil }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            withUnsafeBytes(of: (Int32(width), Int32(height))) { hash.update(bufferPointer: $0) }
            hash.update(data: bytes)
        }
        return Data(hash.finalize())
    }

    nonisolated static func fileName(_ key: String) -> String {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" ? String($0) : "_" }.joined()
        return safe + ".png"
    }

    /// The most pixels a side of an icon file may claim: a small file can claim 40000 and cost a GB.
    nonisolated static let largestSource = 1024

    /// An icon file's bytes (another browser's store, a site) as a PNG at most `side` px on its long
    /// side. ImageIO shrinks a bitmap without decoding it at full size; AppKit draws an SVG small.
    nonisolated static func png(_ data: Data, side: Int = 64) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return NSImage(data: data).flatMap { png($0, side: CGFloat(side)) }
        }
        // An .ico holds several sizes: the widest one not claiming too many pixels.
        let sizes = (0..<CGImageSourceGetCount(source)).compactMap { i -> (index: Int, width: Int)? in
            guard let p = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any],
                  let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
                  w > 0, h > 0, max(w, h) <= largestSource else { return nil }
            return (i, w)
        }
        guard let pick = sizes.max(by: { $0.width < $1.width }) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, pick.index, options as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: thumb).representation(using: .png, properties: [:])
    }

    /// An image as a PNG at most `side` px on its long side, drawn at that size: for an image made in
    /// code or an SVG, which can declare any size (drawn at it, one ran a 0.1.43 import out of memory).
    nonisolated static func png(_ img: NSImage, side: CGFloat = 64) -> Data? {
        guard img.size.width > 0, img.size.height > 0 else { return nil }
        let scale = min(1, side / max(img.size.width, img.size.height))
        let w = max(1, Int((img.size.width * scale).rounded())), h = max(1, Int((img.size.height * scale).rounded()))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        img.draw(in: NSRect(x: 0, y: 0, width: w, height: h), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
