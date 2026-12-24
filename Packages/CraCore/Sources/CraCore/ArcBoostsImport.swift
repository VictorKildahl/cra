import Foundation

/// Arc's Boosts as Cra's (#1858). Arc keeps them in its account's Firestore cache, not beside the sidebar:
/// `~/Library/Application Support/firestore/Arc/bcny-arc-server/main`, one document per Boost in `boosts`. Its
/// StorableBoostsData.json only has ids. Read from the files of an Arc 1.175 with 15 of them, 24 Dec 2026.
public enum ArcBoostsImport {
    /// Every Boost in the cache that changes something, the last edited first. Empty when there is no cache.
    public static func boosts(in cache: URL) -> [Boost] {
        // Firestore's key for a document: "remote_document", then the path's parts.
        let prefix: [UInt8] = [0x85] + Array("remote_document".utf8) + [0, 1, 0xBE] + Array("boosts".utf8) + [0, 1, 0xBE]
        return LevelDBFolder.values(in: cache, prefix: prefix)
            .compactMap { key, value -> (edited: String, boost: Boost)? in
                let id = String(decoding: key.dropFirst(prefix.count).prefix { $0 != 0 }, as: UTF8.self)
                let fields = strings(inDocument: value)
                return boost(id: id, fields: fields).map { (fields["lastModified"] ?? "", $0) }
            }
            // ISO 8601, so the text sorts by date; the id settles a tie.
            .sorted { ($0.edited, $0.boost.id.uuidString) > ($1.edited, $1.boost.id.uuidString) }
            .map(\.boost)
    }

    /// The string fields of a cached document: MaybeDocument.document (2) → Document.fields (2) → key (1), value (2)
    /// → string_value (17). Everything Arc keeps in a Boost that Cra reads is a string.
    static func strings(inDocument bytes: [UInt8]) -> [String: String] {
        var out: [String: String] = [:]
        for (number, document) in messageFields(bytes[...]) where number == 2 {
            for (number, entry) in messageFields(document) where number == 2 {
                let parts = messageFields(entry)
                guard let key = parts.first(where: { $0.number == 1 })?.bytes, let value = parts.first(where: { $0.number == 2 })?.bytes,
                      let string = messageFields(value).first(where: { $0.number == 17 })?.bytes else { continue }
                out[String(decoding: key, as: UTF8.self)] = String(decoding: string, as: UTF8.self)
            }
        }
        return out
    }

    /// A protobuf message's length-delimited fields; the others are stepped over.
    private static func messageFields(_ bytes: ArraySlice<UInt8>) -> [(number: Int, bytes: ArraySlice<UInt8>)] {
        var r = ByteReader(bytes), out: [(number: Int, bytes: ArraySlice<UInt8>)] = []
        while let tag = r.varint() {
            switch tag & 7 {
            case 0: guard r.varint() != nil else { return out }
            case 1: guard r.take(8) != nil else { return out }
            case 2: guard let value = r.sized() else { return out }; out.append((tag >> 3, value))
            case 5: guard r.take(4) != nil else { return out }
            default: return out
            }
        }
        return out
    }

    /// One document as a Boost: its site, name and switch are fields, and `data` is JSON with what it changes. Nil for
    /// one that changes nothing or whose pattern isn't a site.
    static func boost(id: String, fields: [String: String]) -> Boost? {
        guard let id = UUID(uuidString: id), let pattern = fields["hostPattern"], let json = fields["data"],
              let data = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return nil }
        var b = Boost(id: id, host: pattern.hasPrefix("*.") ? String(pattern.dropFirst(2)) : pattern,
                      name: (fields["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        guard SharedBoost.isHost(b.host) else { return nil }
        b.zapped = (data["zaps"] as? [String] ?? []).filter { !$0.isEmpty }
        b.css = text(data["css"])
        b.js = text(data["js"])
        if let family = (data["font"] as? [String: Any])?["family"] as? String, !family.isEmpty {
            b.font = Boost.fonts.firstIndex(of: family)
            // A font of the Mac's that Cra's grid doesn't have, written as the grid's are.
            if b.font == nil, !family.contains(where: { "\"\\{};\n".contains($0) }) {
                b.css = "body, body * { font-family: \"\(family)\", sans-serif !important; }" + (b.css.isEmpty ? "" : "\n" + b.css)
            }
        }
        switch data["textTransform"] as? String {
        case "uppercase": b.textCase = .upper
        case "lowercase": b.textCase = .lower
        case "capitalize": b.textCase = .capitalize
        default: break
        }
        if let percent = number((data["textZoom"] as? [String: Any])?["level"]), (50...300).contains(percent) { b.textScale = percent / 100 }
        if let scheme = data["colorScheme"] as? [String: Any], let wheel = (scheme["colorWheelDriven"] as? [String: Any])?["_0"] as? [String: Any] {
            b.takeColors(of: wheel)
        }
        // After everything that counts as a change, so a switched off Boost isn't taken for an untouched one.
        guard !b.isUntouched else { return nil }
        b.enabled = fields["isActive"] == "true"
        return b
    }

    /// `boosts` with the imported ones added. One already here (imported before) is left as it is, with your edits. A
    /// site has one Boost on (#1857): the one it has in Cra, else the last edited in Arc. One with JavaScript comes
    /// switched off, so an import never runs code on a page until you turn it on.
    public static func adding(_ imported: [Boost], to boosts: [Boost]) -> [Boost] {
        var out = boosts
        for var b in imported where !out.contains(where: { $0.id == b.id }) {
            if b.name.isEmpty { b.name = Boost.newName(forHost: b.host, in: out) }
            if !b.js.isEmpty || out.contains(where: { $0.host == b.host && $0.enabled && !BuiltInBoosts.isBuiltIn($0.id) }) { b.enabled = false }
            out.append(b)
        }
        return out
    }

    private static func text(_ value: Any?) -> String {
        let s = value as? String ?? ""
        return s.allSatisfy(\.isWhitespace) ? "" : s
    }

    fileprivate static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}

private extension Boost {
    /// Arc's colour wheel: the handles as angles in degrees and a distance of 0–1, the sliders as Arc stores them:
    /// Brightness -1…1 with 0 in the middle, Contrast and Original Saturation 0–1. A slider left alone isn't stored.
    mutating func takeColors(of wheel: [String: Any]) {
        func value(_ from: [String: Any]?, _ key: String, _ range: ClosedRange<Double>) -> Double? {
            ArcBoostsImport.number(from?[key]).map { min(range.upperBound, max(range.lowerBound, $0)) }
        }
        func turns(_ key: String) -> Double? {
            value(wheel, key, -3600...3600).map { let t = $0 / 360; return t - t.rounded(.down) }
        }
        hue = turns("primaryHueDegrees") ?? hue
        strength = value(wheel, "primarySaturation", 0...1) ?? strength
        darkHue = turns("secondaryHueOffset") ?? darkHue
        invert = wheel["invertLightness"] as? Bool ?? invert
        let sliders = wheel["advancedSettings"] as? [String: Any]
        if let v = value(sliders, "lightnessShift", -1...1) { brightness = 50 + v * 50 }
        if let v = value(sliders, "preservedLightness", 0...1) { contrast = v * 100 }
        if let v = value(sliders, "preservedSaturation", 0...1) { saturation = v * 100 }
    }
}
