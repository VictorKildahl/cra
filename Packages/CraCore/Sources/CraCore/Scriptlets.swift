import Foundation

/// Filter lists' scriptlets (#845): small, named page-script functions a list asks for on a site, written
/// `youtube.com##+js(json-prune, playerResponse.adPlacements)` (uBlock Origin), `youtube.com#%#//scriptlet('json-prune',
/// 'playerResponse.adPlacements')` (AdGuard) or `youtube.com#$#json-prune playerResponse.adPlacements` (Adblock Plus).
/// YouTube's in-stream ads and X's and Instagram's promoted posts arrive in the page's own data, so no network or
/// element rule reaches them; these functions take the ads out of that data before the page reads it. Cra runs its
/// own implementation of each name (Resources/blocklist/scriptlets.js); a name it doesn't implement is skipped.
public enum Scriptlets {
    /// Short and other lists' names, to the name scriptlets.js implements.
    public static let aliases: [String: String] = [
        "set": "set-constant", "set-constant.js": "set-constant",
        "aopr": "abort-on-property-read", "aopw": "abort-on-property-write",
        "acs": "abort-current-script", "acis": "abort-current-script", "abort-current-inline-script": "abort-current-script",
        "nostif": "no-setTimeout-if", "setTimeout-defuser": "no-setTimeout-if", "prevent-setTimeout": "no-setTimeout-if",
        "nosiif": "no-setInterval-if", "setInterval-defuser": "no-setInterval-if", "prevent-setInterval": "no-setInterval-if",
        "nano-stb": "adjust-setTimeout", "nano-setTimeout-booster": "adjust-setTimeout",
        "nano-sib": "adjust-setInterval", "nano-setInterval-booster": "adjust-setInterval",
        "aeld": "addEventListener-defuser", "prevent-addEventListener": "addEventListener-defuser",
        "nowoif": "no-window-open-if", "window.open-defuser": "no-window-open-if", "prevent-window-open": "no-window-open-if",
        "ra": "remove-attr", "rc": "remove-class",
        "noeval": "noeval-if", "prevent-eval-if": "noeval-if",
        "prevent-fetch": "no-fetch-if", "prevent-xhr": "no-xhr-if",
        "rpnt": "replace-node-text", "rmnt": "remove-node-text",
        "trusted-rpnt": "trusted-replace-node-text", "trusted-rpfr": "trusted-replace-fetch-response",
        "json-prune-fetch-response.js": "json-prune-fetch-response",
        "override-property-read": "set-constant", "abort-on-property-read.js": "abort-on-property-read",
        "trusted-set": "trusted-set-constant",
    ]

    /// The names scriptlets.js implements. `trusted-` ones run only from lists Cra trusts (`trustedSources`).
    public static let implemented: Set<String> = [
        "set-constant", "trusted-set-constant",
        "abort-on-property-read", "abort-on-property-write", "abort-current-script",
        "json-prune", "json-prune-fetch-response", "json-prune-xhr-response",
        "json-edit", "json-edit-fetch-response", "json-edit-xhr-response",
        "trusted-json-edit", "trusted-json-edit-fetch-response", "trusted-json-edit-xhr-response",
        "edit-inbound-object", "trusted-edit-inbound-object", "edit-outbound-object", "trusted-edit-outbound-object",
        "trusted-replace-fetch-response", "trusted-replace-xhr-response",
        "no-setTimeout-if", "no-setInterval-if", "adjust-setTimeout", "adjust-setInterval",
        "addEventListener-defuser", "no-window-open-if", "noeval-if", "no-fetch-if", "no-xhr-if",
        "remove-attr", "remove-class", "set-attr",
        "replace-node-text", "trusted-replace-node-text", "remove-node-text",
        "trusted-prevent-dom-bypass",
        "set-cookie", "set-local-storage-item", "set-session-storage-item", "nowebrtc", "xml-prune", "hls-skip",
    ]

    /// The arguments a scriptlet can't do without (what to set, prune or look for): a call with fewer does nothing,
    /// so it counts as one Cra can't use. Names not here need none.
    public static let requiredArguments: [String: Int] = [
        "set-constant": 2, "trusted-set-constant": 2, "abort-on-property-read": 1, "abort-on-property-write": 1,
        "abort-current-script": 1, "json-prune": 1, "json-prune-fetch-response": 1, "json-prune-xhr-response": 1,
        "json-edit": 1, "json-edit-fetch-response": 1, "json-edit-xhr-response": 1, "trusted-json-edit": 1,
        "trusted-json-edit-fetch-response": 1, "trusted-json-edit-xhr-response": 1, "edit-inbound-object": 3,
        "trusted-edit-inbound-object": 3, "edit-outbound-object": 2, "trusted-edit-outbound-object": 2,
        "trusted-replace-fetch-response": 1, "trusted-replace-xhr-response": 1, "remove-attr": 1, "remove-class": 1,
        "set-attr": 2, "replace-node-text": 2, "trusted-replace-node-text": 2, "remove-node-text": 2, "set-cookie": 2,
        "set-local-storage-item": 2, "set-session-storage-item": 2, "xml-prune": 1, "hls-skip": 1,
        "trusted-prevent-dom-bypass": 1,
    ]

    /// Lists whose `trusted-` scriptlets run: uBlock Origin's own (as uBlock Origin trusts only its own), and the
    /// user's own filters. A `trusted-` scriptlet rewrites a page's script or data at will, so a list anyone can host
    /// never gets one.
    public static func isTrusted(source address: String) -> Bool {
        if address.isEmpty { return true }  // My filters
        guard let url = URL(string: address), url.scheme == "https", let host = url.host?.lowercased() else { return false }
        if host == "ublockorigin.github.io" { return url.path.hasPrefix("/uAssets/") || url.path.hasPrefix("/uAssetsCDN/") }
        if host == "ublockorigin.pages.dev" { return true }
        if host == "raw.githubusercontent.com" || host == "cdn.jsdelivr.net" {
            return url.path.lowercased().contains("/ublockorigin/uassets")
        }
        return false
    }

    public struct Rule: Equatable, Sendable {
        /// Hosts the rule is for ("" for every site); `example.*` is any top-level domain.
        public var hosts: [String]
        public var excluded: [String]
        /// The name, then its arguments. Empty in an exception that turns every scriptlet off.
        public var call: [String]
        public var exception: Bool
    }

    /// The canonical name for `name` (trimmed, `.js` and list aliases resolved).
    public static func canonical(_ name: String) -> String {
        var n = trimASCIIOrFallback(name)
        if let a = aliases[n] { return a }
        if n.hasSuffix(".js") { n.removeLast(3) }
        return aliases[n] ?? n
    }

    private enum MarkerKind: Int {
        case uboException = 0     // #@#+js(
        case ubo = 1              // ##+js(
        case adguardException = 2 // #@%#//scriptlet(
        case adguard = 3          // #%#//scriptlet(
        case abp = 4              // #$#
    }

    private static let uboExceptionMarker: [UInt8] = Array("#@#+js(".utf8)
    private static let uboMarker: [UInt8] = Array("##+js(".utf8)
    private static let adguardExceptionMarker: [UInt8] = Array("#@%#//scriptlet(".utf8)
    private static let adguardMarker: [UInt8] = Array("#%#//scriptlet(".utf8)

    /// One filter line, nil when it isn't a scriptlet line.
    public static func parse(_ line: String) -> Rule? {
        guard line.utf8.count <= 16384 else { return nil }
        return withUTF8Bytes(line) { bytes in
            guard let found = findMarker(in: bytes) else { return nil }
            switch found.kind {
            case .uboException, .ubo:
                guard bytes.last == UInt8(ascii: ")") else { return nil }
                let call = parseArguments(bytes[found.end..<(bytes.count - 1)])
                return rule(domains: bytes[0..<found.start], call: call, exception: found.kind == .uboException)
            case .adguardException, .adguard:
                guard bytes.last == UInt8(ascii: ")") else { return nil }
                let call = parseArguments(bytes[found.end..<(bytes.count - 1)]).map(unquote)
                return rule(domains: bytes[0..<found.start], call: call, exception: found.kind == .adguardException)
            case .abp:
                let bodyText = String(decoding: bytes[found.end..<bytes.count], as: UTF8.self)
                let body = bodyText.split(separator: ";").first.map(String.init) ?? ""
                let words = body.split(separator: " ").map(String.init).map(unquote)
                guard !words.isEmpty else { return nil }
                return rule(domains: bytes[0..<found.start], call: words, exception: false)
            }
        }
    }

    private static func findMarker(in bytes: UnsafeBufferPointer<UInt8>) -> (kind: MarkerKind, start: Int, end: Int)? {
        let count = bytes.count
        guard count >= 3 else { return nil }
        var bestKind = 5
        var bestStart = 0
        var bestEnd = 0
        var i = 0
        let limit = count - 2
        while i < limit {
            if bytes[i] == UInt8(ascii: "#") {
                let next = bytes[i + 1]
                if next == UInt8(ascii: "@") {
                    if bestKind > 0, matches(uboExceptionMarker, in: bytes, at: i) {
                        return (.uboException, i, i + uboExceptionMarker.count)
                    }
                    if bestKind > 2, matches(adguardExceptionMarker, in: bytes, at: i) {
                        bestKind = 2
                        bestStart = i
                        bestEnd = i + adguardExceptionMarker.count
                    }
                } else if next == UInt8(ascii: "#") {
                    if bestKind > 1, matches(uboMarker, in: bytes, at: i) {
                        bestKind = 1
                        bestStart = i
                        bestEnd = i + uboMarker.count
                    }
                } else if next == UInt8(ascii: "%") {
                    if bestKind > 3, matches(adguardMarker, in: bytes, at: i) {
                        bestKind = 3
                        bestStart = i
                        bestEnd = i + adguardMarker.count
                    }
                } else if next == UInt8(ascii: "$") {
                    if bestKind > 4, bytes[i + 2] == UInt8(ascii: "#") {
                        bestKind = 4
                        bestStart = i
                        bestEnd = i + 3
                    }
                }
            }
            i += 1
        }
        guard let kind = MarkerKind(rawValue: bestKind) else { return nil }
        return (kind, bestStart, bestEnd)
    }

    @inline(__always)
    private static func matches(_ marker: [UInt8], in bytes: UnsafeBufferPointer<UInt8>, at offset: Int) -> Bool {
        let len = marker.count
        guard offset + len <= bytes.count else { return false }
        for j in 2..<len where bytes[offset + j] != marker[j] { return false }
        return true
    }

    @inline(__always)
    static func withUTF8Bytes<R>(_ string: String, _ body: (UnsafeBufferPointer<UInt8>) -> R) -> R {
        if let result = string.utf8.withContiguousStorageIfAvailable(body) {
            return result
        }
        let copy = Array(string.utf8)
        return copy.withUnsafeBufferPointer(body)
    }

    private static func rule(domains: Slice<UnsafeBufferPointer<UInt8>>, call raw: [String], exception: Bool) -> Rule? {
        var call = raw
        if let name = call.first { call[0] = canonical(name) }
        if call == [""] { call = [] }
        guard exception || !call.isEmpty else { return nil }
        if domains.isEmpty {
            // A scriptlet on every site: uBlock Origin allows it, and lists use it sparingly.
            return Rule(hosts: [""], excluded: [], call: call, exception: exception)
        }
        guard let scopes = PageRuleDomains.parseUTF8(domains) else { return nil }
        return Rule(hosts: scopes.only.isEmpty ? [""] : scopes.only, excluded: scopes.unless, call: call, exception: exception)
    }

    /// uBlock Origin's argument list (its ArgListParser): split at commas, `\,` an escaped comma, each trimmed. An
    /// argument in '…', "…" or `…` keeps its commas and loses the quotes, `\'` inside it a quote, but only when the
    /// closing quote ends the argument: `"features":[…` is plain text, quotes and all (#1549).
    public static func arguments(_ inner: String) -> [String] {
        withUTF8Bytes(inner) { bytes in
            parseArguments(bytes[0..<bytes.count])
        }
    }

    private static func parseArguments(_ slice: Slice<UnsafeBufferPointer<UInt8>>) -> [String] {
        for b in slice where b >= 0x80 {
            return argumentsUnicode(String(decoding: slice, as: UTF8.self))
        }
        let base = slice.base
        let startBound = slice.startIndex
        let endBound = slice.endIndex
        var out: [String] = []
        out.reserveCapacity(4)
        var i = startBound
        while true {
            while i < endBound, isASCIIWhitespace(base[i]) { i += 1 }
            if i < endBound,
               base[i] == UInt8(ascii: "'") || base[i] == UInt8(ascii: "\"") || base[i] == UInt8(ascii: "`"),
               let close = unescapedASCII(base[i], in: base, from: i + 1, end: endBound) {
                var after = close + 1
                while after < endBound, isASCIIWhitespace(base[after]) { after += 1 }
                if after == endBound || base[after] == UInt8(ascii: ",") {
                    out.append(unescapingASCII(base[i], in: base, start: i + 1, end: close, trim: false))
                    if after == endBound { return out }
                    i = after + 1
                    continue
                }
            }
            let end = unescapedASCII(UInt8(ascii: ","), in: base, from: i, end: endBound) ?? endBound
            out.append(unescapingASCII(UInt8(ascii: ","), in: base, start: i, end: end, trim: true))
            if end == endBound { return out }
            i = end + 1
        }
    }

    @inline(__always)
    private static func isASCIIWhitespace(_ b: UInt8) -> Bool {
        b == 0x20 || (b >= 0x09 && b <= 0x0D)
    }

    @inline(__always)
    private static func isASCIITrimSpace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09
    }

    private static func trimASCIIOrFallback(_ s: String) -> String {
        guard let first = s.utf8.first, let last = s.utf8.last else { return s }
        if first < 0x80 && last < 0x80 && !isASCIITrimSpace(first) && !isASCIITrimSpace(last) {
            return s
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    private static func unescapedASCII(_ c: UInt8, in s: UnsafeBufferPointer<UInt8>, from start: Int, end: Int) -> Int? {
        var k = start
        while k < end {
            if s[k] == UInt8(ascii: "\\") { k += 2; continue }
            if s[k] == c { return k }
            k += 1
        }
        return nil
    }

    private static func unescapingASCII(_ c: UInt8, in s: UnsafeBufferPointer<UInt8>, start: Int, end: Int, trim: Bool) -> String {
        var hasBackslash = false
        var k = start
        while k < end {
            if s[k] == UInt8(ascii: "\\") { hasBackslash = true; break }
            k += 1
        }
        if !hasBackslash {
            var lo = start
            var hi = end
            if trim {
                while lo < hi, isASCIITrimSpace(s[lo]) { lo += 1 }
                while hi > lo, isASCIITrimSpace(s[hi - 1]) { hi -= 1 }
            }
            return lo == hi ? "" : String(decoding: s[lo..<hi], as: UTF8.self)
        }
        var buf: [UInt8] = []
        buf.reserveCapacity(end - start)
        k = start
        while k < end {
            if s[k] == UInt8(ascii: "\\"), k + 1 < end {
                if s[k + 1] != c { buf.append(UInt8(ascii: "\\")) }
                buf.append(s[k + 1])
                k += 2
                continue
            }
            buf.append(s[k])
            k += 1
        }
        var lo = 0
        var hi = buf.count
        if trim {
            while lo < hi, isASCIITrimSpace(buf[lo]) { lo += 1 }
            while hi > lo, isASCIITrimSpace(buf[hi - 1]) { hi -= 1 }
        }
        return lo == hi ? "" : String(decoding: buf[lo..<hi], as: UTF8.self)
    }

    private static func argumentsUnicode(_ inner: String) -> [String] {
        let s = Array(inner)
        var out: [String] = []
        var i = 0
        while true {
            while i < s.count, s[i].isWhitespace { i += 1 }
            if i < s.count, s[i] == "'" || s[i] == "\"" || s[i] == "`", let close = unescaped(s[i], in: s, from: i + 1) {
                var after = close + 1
                while after < s.count, s[after].isWhitespace { after += 1 }
                if after == s.count || s[after] == "," {
                    out.append(unescaping(s[i], in: s[(i + 1)..<close]))
                    if after == s.count { return out }
                    i = after + 1
                    continue
                }
            }
            let end = unescaped(",", in: s, from: i) ?? s.count
            out.append(unescaping(",", in: s[i..<end]).trimmingCharacters(in: .whitespaces))
            if end == s.count { return out }
            i = end + 1
        }
    }

    /// Where `c` comes next in `s` from `start`, past any after an odd run of backslashes.
    private static func unescaped(_ c: Character, in s: [Character], from start: Int) -> Int? {
        var k = start
        while k < s.count {
            if s[k] == "\\" { k += 2; continue }
            if s[k] == c { return k }
            k += 1
        }
        return nil
    }

    /// `\c` becomes `c`; every other backslash stays for the scriptlet (a regex's `\d`, `\/`).
    private static func unescaping(_ c: Character, in part: ArraySlice<Character>) -> String {
        var out = ""
        var k = part.startIndex
        while k < part.endIndex {
            if part[k] == "\\", k + 1 < part.endIndex {
                if part[k + 1] != c { out.append("\\") }
                out.append(part[k + 1])
                k += 2
                continue
            }
            out.append(part[k])
            k += 1
        }
        return out
    }

    private static func unquote(_ s: String) -> String {
        let t = trimASCIIOrFallback(s)
        if t.utf8.count >= 2 {
            let first = t.utf8.first
            let last = t.utf8.last
            if (first == UInt8(ascii: "'") && last == UInt8(ascii: "'"))
                || (first == UInt8(ascii: "\"") && last == UInt8(ascii: "\"")) {
                return String(t.dropFirst().dropLast())
            }
        }
        return t
    }

    /// Names that rewrite a page's own scripts at will, so run only from a trusted list, as in uBlock Origin.
    public static let needsTrust: Set<String> = ["replace-node-text"]

    /// Whether `call` can run: Cra implements its name, and a `trusted-` one (or one in `needsTrust`) comes from a
    /// trusted list.
    public static func runs(_ call: [String], trusted: Bool) -> Bool {
        guard let name = call.first, implemented.contains(name),
              call.count - 1 >= requiredArguments[name, default: 0],
              !call.dropFirst().prefix(requiredArguments[name, default: 0]).contains(where: \.isEmpty) else { return false }
        return trusted || !(name.hasPrefix("trusted-") || needsTrust.contains(name))
    }
}

/// The hosts before a page rule's marker (scriptlets, procedural hiding): `a.com,~b.a.com,site.*`. An entry Cra
/// can't read (a regular expression, a path) is left out rather than dropping the line, as uBlock Origin does; a
/// line left with no host it can read is dropped (it would otherwise apply everywhere).
public enum PageRuleDomains {
    public static func parse(_ text: String) -> (only: [String], unless: [String])? {
        Scriptlets.withUTF8Bytes(text) { bytes in
            parseUTF8(bytes[0..<bytes.count])
        }
    }

    static func parseUTF8(_ slice: Slice<UnsafeBufferPointer<UInt8>>) -> (only: [String], unless: [String])? {
        for b in slice where b >= 0x80 {
            return parseUnicode(String(decoding: slice, as: UTF8.self))
        }
        let base = slice.base
        let endBound = slice.endIndex
        var only: [String] = []
        var unless: [String] = []
        var unreadable = 0
        var i = slice.startIndex
        while i < endBound {
            while i < endBound, base[i] == UInt8(ascii: ",") { i += 1 }
            if i == endBound { break }
            var segEnd = i
            while segEnd < endBound, base[segEnd] != UInt8(ascii: ",") { segEnd += 1 }
            var lo = i
            var hi = segEnd
            i = segEnd + 1
            while lo < hi, base[lo] == 0x20 || base[lo] == 0x09 { lo += 1 }
            while hi > lo, base[hi - 1] == 0x20 || base[hi - 1] == 0x09 { hi -= 1 }
            let negated = lo < hi && base[lo] == UInt8(ascii: "~")
            if negated { lo += 1 }
            let entity = hi - lo >= 2 && base[hi - 2] == UInt8(ascii: ".") && base[hi - 1] == UInt8(ascii: "*")
            let nameEnd = entity ? hi - 2 : hi
            guard lo < nameEnd, base[lo] != UInt8(ascii: "."), base[nameEnd - 1] != UInt8(ascii: ".") else {
                unreadable += 1
                continue
            }
            var valid = true
            var hasUpper = false
            var prevDot = false
            var k = lo
            while k < nameEnd {
                let b = base[k]
                if b == UInt8(ascii: ".") {
                    if prevDot { valid = false; break }
                    prevDot = true
                } else {
                    prevDot = false
                    if (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "z"))
                        || (b >= UInt8(ascii: "0") && b <= UInt8(ascii: "9"))
                        || b == UInt8(ascii: "-") || b == UInt8(ascii: "_") {
                    } else if b >= UInt8(ascii: "A") && b <= UInt8(ascii: "Z") {
                        hasUpper = true
                    } else {
                        valid = false
                        break
                    }
                }
                k += 1
            }
            guard valid else { unreadable += 1; continue }
            let domain: String
            if !hasUpper {
                domain = String(decoding: base[lo..<hi], as: UTF8.self)
            } else {
                var lowered: [UInt8] = []
                lowered.reserveCapacity(hi - lo)
                for idx in lo..<hi {
                    let b = base[idx]
                    lowered.append((b >= UInt8(ascii: "A") && b <= UInt8(ascii: "Z")) ? b + 32 : b)
                }
                domain = String(decoding: lowered, as: UTF8.self)
            }
            if negated { unless.append(domain) } else { only.append(domain) }
        }
        if only.isEmpty && unreadable > 0 { return nil }
        return (only, unless)
    }

    private static func parseUnicode(_ text: String) -> (only: [String], unless: [String])? {
        var only: [String] = []
        var unless: [String] = []
        var unreadable = 0
        for entry in text.split(separator: ",") {
            var d = entry.trimmingCharacters(in: .whitespaces).lowercased()
            let negated = d.hasPrefix("~")
            if negated { d.removeFirst() }
            let entity = d.hasSuffix(".*")
            let name = entity ? String(d.dropLast(2)) : d
            guard !name.isEmpty, !name.hasPrefix("."), !name.hasSuffix("."), !name.contains(".."),
                  name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." || $0 == "_" }) else { unreadable += 1; continue }
            if negated { unless.append(d) } else { only.append(d) }
        }
        if only.isEmpty && unreadable > 0 { return nil }
        return (only, unless)
    }
}

/// Every scriptlet rule of the lists in use, by host, for the page script (#845).
public struct ScriptletTable: Equatable, Sendable {
    /// Host (or "" for all, `name.*` for any top-level domain) → calls, each [name, args…].
    public private(set) var calls: [String: [[String]]] = [:]
    /// Host → the calls an exception turns off there, as `call.joined("\u{1F}")`; "" turns off every one.
    public private(set) var exceptions: [String: [String]] = [:]
    /// Host → hosts under it the rule leaves out (`~sub.example.com`).
    private var excludedBy: [String: [[String]: [String]]] = [:]
    public private(set) var count = 0

    public init() {}

    /// Adds `lines` of one list; `trusted` lets its `trusted-` scriptlets run.
    public mutating func add(lines: [String], trusted: Bool) {
        var seenCalls: [String: Set<[String]>] = [:]
        var seenExceptions: [String: Set<String>] = [:]
        for line in lines {
            guard let rule = Scriptlets.parse(line) else { continue }
            if rule.exception {
                let key = rule.call.joined(separator: "\u{1F}")
                for host in rule.hosts {
                    if let existing = exceptions[host] {
                        if seenExceptions[host] != nil {
                            guard seenExceptions[host]!.insert(key).inserted else { continue }
                        } else if existing.count >= 8 {
                            var set = Set(existing)
                            let inserted = set.insert(key).inserted
                            seenExceptions[host] = set
                            guard inserted else { continue }
                        } else if existing.contains(key) {
                            continue
                        }
                        exceptions[host]!.append(key)
                    } else {
                        exceptions[host] = [key]
                    }
                }
                continue
            }
            guard Scriptlets.runs(rule.call, trusted: trusted) else { continue }
            var added = false
            for host in rule.hosts {
                if let existing = calls[host] {
                    if seenCalls[host] != nil {
                        guard seenCalls[host]!.insert(rule.call).inserted else { continue }
                    } else if existing.count >= 8 {
                        var set = Set(existing)
                        let inserted = set.insert(rule.call).inserted
                        seenCalls[host] = set
                        guard inserted else { continue }
                    } else if existing.contains(rule.call) {
                        continue
                    }
                    calls[host]!.append(rule.call)
                } else {
                    calls[host] = [rule.call]
                }
                if !rule.excluded.isEmpty { excludedBy[host, default: [:]][rule.call] = rule.excluded }
                added = true
            }
            if added { count += 1 }
        }
    }

    /// Whether a line is one of these rules Cra runs (for the list's counts).
    public static func counts(_ line: String, trusted: Bool) -> Bool {
        guard let rule = Scriptlets.parse(line) else { return false }
        return rule.exception || Scriptlets.runs(rule.call, trusted: trusted)
    }

    /// The keys a page on `host` reads: the host and each parent, each also as `label.*`, and "".
    public static func keys(for host: String) -> [String] {
        var keys: [String] = []
        var labels = host.lowercased().split(separator: ".").map(String.init)
        while !labels.isEmpty {
            keys.append(labels.joined(separator: "."))
            if labels.count >= 2 { keys.append(labels.dropLast().joined(separator: ".") + ".*") }
            labels.removeFirst()
        }
        return keys + [""]
    }

    /// The calls that run on `host` (what scriptlets.js computes from `json`, for tests and counts).
    public func calls(for host: String) -> [[String]] {
        let keys = Self.keys(for: host)
        let scopes = Set(keys)
        var off = Set<String>()
        for key in keys { off.formUnion(exceptions[key] ?? []) }
        if off.contains("") { return [] }
        var out: [[String]] = []
        for key in keys {
            for call in calls[key] ?? [] where !off.contains(call.joined(separator: "\u{1F}")) && !out.contains(call) {
                if let excluded = excludedBy[key]?[call], !scopes.isDisjoint(with: Self.excludedKeys(excluded)) { continue }
                out.append(call)
            }
        }
        return out
    }

    private static func excludedKeys(_ hosts: [String]) -> Set<String> { Set(hosts.map { $0.lowercased() }) }

    /// What the page script reads, "" when no scriptlet runs anywhere. Every frame of every page carries it, and AdGuard
    /// Base alone names thousands of sites, so it isn't one object to parse: each part is a string of lines the
    /// script looks up with `indexOf` for its own host and parses only the calls it runs.
    ///   h: "\n<host>\t<i>,<j>\n…" the calls (by number) for a host;  r: "\n<i>\t<[name, args…] as JSON>\n…";
    ///   x: "\n<host>\t<[exception keys] as JSON>\n…";  e: "\n<host>\t<i>\t<[excluded hosts] as JSON>\n…";
    ///   p: the paused hosts.
    public func json(paused: [String]) -> String {
        guard !calls.isEmpty else { return "" }
        var index: [[String]: Int] = [:]
        var r: [UInt8] = [UInt8(ascii: "\n")]
        var h: [UInt8] = [UInt8(ascii: "\n")]
        var x: [UInt8] = [UInt8(ascii: "\n")]
        var e: [UInt8] = [UInt8(ascii: "\n")]
        h.reserveCapacity(calls.count * 24)
        r.reserveCapacity(count * 48)
        for host in calls.keys.sorted() {
            h.append(contentsOf: host.utf8)
            h.append(UInt8(ascii: "\t"))
            let hostExcluded = excludedBy[host]
            var first = true
            for call in calls[host] ?? [] {
                let i: Int
                if let known = index[call] {
                    i = known
                } else {
                    i = index.count
                    index[call] = i
                    Self.appendDecimal(i, to: &r)
                    r.append(UInt8(ascii: "\t"))
                    Self.appendJSONStringArray(call, to: &r)
                    r.append(UInt8(ascii: "\n"))
                }
                if !first { h.append(UInt8(ascii: ",")) }
                first = false
                Self.appendDecimal(i, to: &h)
                if let excluded = hostExcluded?[call] {
                    e.append(contentsOf: host.utf8)
                    e.append(UInt8(ascii: "\t"))
                    Self.appendDecimal(i, to: &e)
                    e.append(UInt8(ascii: "\t"))
                    Self.appendJSONStringArray(excluded, to: &e)
                    e.append(UInt8(ascii: "\n"))
                }
            }
            h.append(UInt8(ascii: "\n"))
        }
        for host in exceptions.keys.sorted() {
            x.append(contentsOf: host.utf8)
            x.append(UInt8(ascii: "\t"))
            Self.appendJSONStringArray(exceptions[host] ?? [], to: &x)
            x.append(UInt8(ascii: "\n"))
        }
        var out: [UInt8] = []
        out.reserveCapacity(h.count + r.count + x.count + e.count + 128)
        out.append(contentsOf: #"{"e":"#.utf8)
        Self.appendJSONStringBytes(e, to: &out)
        out.append(contentsOf: #","h":"#.utf8)
        Self.appendJSONStringBytes(h, to: &out)
        out.append(contentsOf: #","p":"#.utf8)
        Self.appendJSONStringArray(paused, to: &out)
        out.append(contentsOf: #","r":"#.utf8)
        Self.appendJSONStringBytes(r, to: &out)
        out.append(contentsOf: #","x":"#.utf8)
        Self.appendJSONStringBytes(x, to: &out)
        out.append(UInt8(ascii: "}"))
        return String(decoding: out, as: UTF8.self)
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)

    private static func appendDecimal(_ value: Int, to out: inout [UInt8]) {
        if value < 10 {
            out.append(UInt8(ascii: "0") + UInt8(value))
            return
        }
        var digits: [UInt8] = []
        var n = value
        while n > 0 {
            digits.append(UInt8(ascii: "0") + UInt8(n % 10))
            n /= 10
        }
        for b in digits.reversed() { out.append(b) }
    }

    private static func appendJSONStringArray(_ values: [String], to out: inout [UInt8]) {
        out.append(UInt8(ascii: "["))
        var first = true
        for value in values {
            if !first { out.append(UInt8(ascii: ",")) }
            first = false
            Scriptlets.withUTF8Bytes(value) { bytes in
                appendJSONStringBuffer(bytes, to: &out)
            }
        }
        out.append(UInt8(ascii: "]"))
    }

    private static func appendJSONStringBytes(_ bytes: [UInt8], to out: inout [UInt8]) {
        bytes.withUnsafeBufferPointer { buf in
            appendJSONStringBuffer(buf, to: &out)
        }
    }

    private static func appendJSONStringBuffer(_ bytes: UnsafeBufferPointer<UInt8>, to out: inout [UInt8]) {
        out.append(UInt8(ascii: "\""))
        var runStart = 0
        for i in 0..<bytes.count {
            let b = bytes[i]
            if b >= 0x20 && b != UInt8(ascii: "\"") && b != UInt8(ascii: "\\") && b != UInt8(ascii: "/") {
                continue
            }
            if runStart < i { out.append(contentsOf: bytes[runStart..<i]) }
            out.append(UInt8(ascii: "\\"))
            switch b {
            case UInt8(ascii: "\""): out.append(UInt8(ascii: "\""))
            case UInt8(ascii: "\\"): out.append(UInt8(ascii: "\\"))
            case UInt8(ascii: "/"): out.append(UInt8(ascii: "/"))
            case 0x08: out.append(UInt8(ascii: "b"))
            case 0x0C: out.append(UInt8(ascii: "f"))
            case 0x0A: out.append(UInt8(ascii: "n"))
            case 0x0D: out.append(UInt8(ascii: "r"))
            case 0x09: out.append(UInt8(ascii: "t"))
            default:
                out.append(UInt8(ascii: "u"))
                out.append(UInt8(ascii: "0"))
                out.append(UInt8(ascii: "0"))
                out.append(hexDigits[Int(b >> 4)])
                out.append(hexDigits[Int(b & 0x0F)])
            }
            runStart = i + 1
        }
        if runStart < bytes.count { out.append(contentsOf: bytes[runStart..<bytes.count]) }
        out.append(UInt8(ascii: "\""))
    }

    /// Small JS host check when `tableJSON` targets at most 24 host keys and has no global `""` rule, so
    /// non-matching frames skip running the scriptlets runtime (and JavaScriptCore skips compiling it).
    /// Returns `"false"` for a table with no host lines, and `nil` when no gate applies or `gate` is empty.
    public static func hostGateExpression(for tableJSON: String, gate: String) -> String? {
        let fn = gate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fn.isEmpty,
              let data = tableJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let h = obj["h"] as? String else { return nil }
        var exact: [String] = []
        var wildcard: [String] = []
        for rawLine in h.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tab = rawLine.firstIndex(of: "\t") else { continue }
            let key = String(rawLine[..<tab])
            if key.isEmpty { return nil }
            if key.hasSuffix(".*") {
                wildcard.append(String(key.dropLast(2)))
            } else {
                exact.append(key)
            }
            if exact.count + wildcard.count > 24 { return nil }
        }
        guard !exact.isEmpty || !wildcard.isEmpty else { return "false" }
        guard let exData = try? JSONSerialization.data(withJSONObject: exact),
              let wcData = try? JSONSerialization.data(withJSONObject: wildcard),
              let exJS = String(data: exData, encoding: .utf8),
              let wcJS = String(data: wcData, encoding: .utf8) else { return nil }
        return fn + "(" + exJS + "," + wcJS + ")"
    }

    public var isEmpty: Bool { calls.isEmpty }
}
