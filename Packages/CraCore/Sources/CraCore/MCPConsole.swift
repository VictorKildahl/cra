import Foundation

/// Bounded per-tab console buffer with one-layer object previews, monotonic entry IDs and
/// side-effect-free detail inspection via V8 Inspector's `Runtime.getProperties`.
public struct MCPConsoleLog {
    public static let bufferLimit = 300, listLimit = 100
    public static let listTextByteLimit = 600, detailTextByteLimit = 20_000
    public static let maxStackFrames = 25, liveEntryWindow = 40, liveObjectLimit = 64
    public static let maxExpandDepth = 3, maxExpandCalls = 16, maxExpandPropertiesPerObject = 50, maxExpandBytes = 16_384
    public static let urlByteLimit = 500, functionNameByteLimit = 200
    private static let listPayloadByteLimit = 195_000

    /// RemoteObject subtypes that are leaves or must never be probed with `Runtime.getProperties`.
    private static let leafSubtypes: Set<String> = ["null", "date", "regexp", "node", "proxy", "weakmap", "weakset"]

    public enum DetailLookup {
        case missing(String)
        case found(DetailPlan)
    }

    public struct DetailPlan {
        public let liveObjects: [(argIndex: Int, objectId: String)]
        fileprivate let entry: Entry

        fileprivate init(entry: Entry) {
            self.entry = entry
            self.liveObjects = entry.args.enumerated().compactMap { i, a in a.liveObjectId.map { (i, $0) } }
        }

        /// Creates a bounded BFS expander driven by `Runtime.getProperties` responses.
        public func makeExpander() -> ObjectExpander { ObjectExpander(plan: self) }

        public func buildPayload(expanded: [Int: (value: Any, truncated: Bool)], liveFailed: Bool) -> [String: Any] {
            var out: [String: Any] = ["id": entry.id, "level": entry.level, "text": entry.detailText, "contentTrust": "untrusted"]
            if entry.detailTextTruncated { out["textTruncated"] = true }
            if let url = entry.url { out["url"] = url }
            if let line = entry.line { out["line"] = line }
            if let col = entry.column { out["column"] = col }
            if let src = entry.source { out["source"] = src }
            if !entry.stack.isEmpty {
                out["stack"] = entry.stack.map { f -> [String: Any] in
                    var d: [String: Any] = ["line": f.line, "column": f.column]
                    if let fn = f.function { d["function"] = fn }
                    if let url = f.url { d["url"] = url }
                    if let a = f.asyncDescription { d["asyncDescription"] = a }
                    return d
                }
                if entry.stackTruncated { out["stackTruncated"] = true }
            }
            guard entry.hasStructuredArgs else { return out }

            var args: [Any] = [], truncated = entry.argsStorageTruncated, used = 2, reason: UnavailableReason?, missed = false
            for (i, arg) in entry.args.enumerated() {
                let value: Any
                if let exp = expanded[i] { if exp.truncated { truncated = true }; value = MCPConsoleLog.sanitizeJSON(exp.value) }
                else if arg.isStructured {
                    if arg.isExpandable { missed = true; reason = reason ?? arg.unavailable }
                    value = arg.leafValue ?? arg.preview
                } else { value = arg.primitiveValue }
                let sep = args.isEmpty ? 0 : 1, rem = MCPConsoleLog.maxExpandBytes - used - sep
                guard rem > 0 else { truncated = true; break }
                let bytes = MCPConsoleLog.jsonBytes(value)
                if bytes <= rem { args.append(value); used += sep + bytes; continue }
                truncated = true
                if rem >= 16 || args.isEmpty {
                    let fitted = MCPConsoleLog.fitJSON(value, maxBytes: max(16, rem)), fb = MCPConsoleLog.jsonBytes(fitted)
                    if used + sep + fb <= MCPConsoleLog.maxExpandBytes { args.append(fitted); used += sep + fb }
                }
                break
            }
            out["args"] = args
            if truncated { out["argsTruncated"] = true }
            if missed {
                out["note"] = liveFailed
                    ? "Live object inspection failed because the object or page context is no longer available; showing the recorded preview."
                    : (reason?.note ?? "Live object handle was unavailable; showing the recorded preview.")
            } else if liveFailed {
                out["note"] = "Some nested object properties could not be inspected live; showing recorded previews where unavailable."
            }
            return out
        }
    }

    /// Pure-Swift bounded BFS driver for `Runtime.getProperties`.
    ///
    /// Tracks depth/call/property caps, cycle detection, and every intermediate child `objectId`
    /// seen in responses (never root console handles) so the caller releases them in `defer`.
    public struct ObjectExpander {
        private indirect enum Node {
            case literal(Any), truncated(Any), ref(String, fallback: Any)
            case object([(String, Node)], truncated: Bool)
            case array([Node], truncated: Bool)
            case collection(isMap: Bool, size: Int?, entriesRef: String?, fallback: [(Any?, Any)], fallbackTruncated: Bool, extra: [(String, Node)], truncated: Bool)
        }

        private let plan: DetailPlan, rootIDs: Set<String>
        private var queue: [(id: String, depth: Int, meta: ObjectMeta)] = [], cursor = 0, calls = 0
        private var inFlight: [String: (depth: Int, meta: ObjectMeta)] = [:], enqueued: Set<String> = []
        private var nodes: [String: Node] = [:], seenIntermediate: Set<String> = [], intermediate: [String] = []

        public var intermediateObjectIDs: [String] { intermediate }

        fileprivate init(plan: DetailPlan) {
            self.plan = plan
            self.rootIDs = Set(plan.entry.args.compactMap { $0.isExpandable ? $0.liveObjectId : nil })
            for arg in plan.entry.args where arg.isExpandable {
                if let oid = arg.liveObjectId { enqueue(oid, depth: 0, meta: arg.meta) }
            }
        }

        public mutating func nextObjectID() -> String? {
            guard calls < MCPConsoleLog.maxExpandCalls, cursor < queue.count else { return nil }
            let item = queue[cursor]; cursor += 1; calls += 1
            inFlight[item.id] = (item.depth, item.meta)
            return item.id
        }

        public mutating func recordResponse(for objectId: String, response: [String: Any]) {
            collectIntermediates(from: response)
            guard let item = inFlight.removeValue(forKey: objectId) else { return }
            nodes[objectId] = parseResponse(
                depth: item.depth, meta: item.meta,
                descriptors: response["result"] as? [[String: Any]] ?? [],
                internals: response["internalProperties"] as? [[String: Any]] ?? []
            )
        }

        public mutating func recordFailure(for objectId: String) { inFlight.removeValue(forKey: objectId) }

        public func buildPayload(liveFailed: Bool) -> [String: Any] {
            var expanded: [Int: (value: Any, truncated: Bool)] = [:]
            for (i, arg) in plan.entry.args.enumerated() where arg.isStructured {
                if !arg.isExpandable { if let val = arg.leafValue { expanded[i] = (val, false) } }
                else if let oid = arg.liveObjectId, let node = nodes[oid] {
                    var ancestors: Set<String> = [oid], truncated = false
                    expanded[i] = (assemble(node, ancestors: &ancestors, truncated: &truncated), truncated)
                }
            }
            return plan.buildPayload(expanded: expanded, liveFailed: liveFailed)
        }

        private mutating func enqueue(_ id: String, depth: Int, meta: ObjectMeta) {
            if !id.isEmpty, enqueued.insert(id).inserted { queue.append((id, depth, meta)) }
        }

        private mutating func collectIntermediates(from response: [String: Any]) {
            func track(_ raw: Any?) {
                guard let oid = (raw as? [String: Any])?["objectId"] as? String,
                      !oid.isEmpty, !rootIDs.contains(oid), seenIntermediate.insert(oid).inserted else { return }
                intermediate.append(oid)
            }
            for d in response["result"] as? [[String: Any]] ?? [] { track(d["value"]); track(d["get"]); track(d["set"]); track(d["symbol"]) }
            for p in response["internalProperties"] as? [[String: Any]] ?? [] { track(p["value"]) }
            for p in response["privateProperties"] as? [[String: Any]] ?? [] { track(p["value"]); track(p["get"]); track(p["set"]) }
            track((response["exceptionDetails"] as? [String: Any])?["exception"])
        }

        private mutating func parseResponse(depth: Int, meta: ObjectMeta, descriptors: [[String: Any]], internals: [[String: Any]]) -> Node {
            switch meta.subtype {
            case "map-entries", "set-entries":
                let isMap = meta.subtype == "map-entries"
                let indexed = descriptors.compactMap { d in (d["name"] as? String).flatMap(MCPConsoleLog.canonicalArrayIndex).map { ($0, d) } }.sorted { $0.0 < $1.0 }
                let items: [Node] = indexed.prefix(MCPConsoleLog.maxExpandPropertiesPerObject).compactMap { _, d in
                    guard let r = d["value"] as? [String: Any] else { return nil }
                    let (k, v, previewTrunc) = MCPConsoleLog.previewEntryPair(r["preview"] as? [String: Any], isMap: isMap)
                    let fallback: Any = isMap ? [k ?? "undefined", v] : v
                    if let oid = MCPConsoleLog.nonEmpty(r["objectId"]), depth < MCPConsoleLog.maxExpandDepth {
                        enqueue(oid, depth: depth, meta: ObjectMeta(subtype: isMap ? "map-entry" : "set-entry"))
                        return .ref(oid, fallback: fallback)
                    }
                    return (previewTrunc || MCPConsoleLog.nonEmpty(r["objectId"]) != nil) ? .truncated(fallback) : .literal(fallback)
                }
                return .array(items, truncated: indexed.count > MCPConsoleLog.maxExpandPropertiesPerObject)

            case "map-entry", "set-entry":
                let isMap = meta.subtype == "map-entry"
                var keyNode: Node?, valueNode: Node = .literal("undefined")
                for d in descriptors {
                    if isMap && d["name"] as? String == "key" { keyNode = parseDescriptor(d, childDepth: depth + 1) }
                    else if d["name"] as? String == "value" { valueNode = parseDescriptor(d, childDepth: depth + 1) }
                }
                return isMap ? .array([keyNode ?? .literal("undefined"), valueNode], truncated: false) : valueNode

            case "map", "set":
                let isMap = meta.subtype == "map", ev = internals.first { $0["name"] as? String == "[[Entries]]" }?["value"] as? [String: Any]
                let size = MCPConsoleLog.bracketedCount(ev?["description"] as? String) ?? MCPConsoleLog.bracketedCount(meta.description) ?? (meta.previewEntries.isEmpty ? nil : meta.previewEntries.count)
                let ref = MCPConsoleLog.nonEmpty(ev?["objectId"])
                if let ref { enqueue(ref, depth: depth, meta: ObjectMeta(subtype: isMap ? "map-entries" : "set-entries")) }
                let (extra, trunc) = enumerableProps(descriptors, depth: depth)
                return .collection(isMap: isMap, size: size, entriesRef: ref, fallback: meta.previewEntries, fallbackTruncated: meta.previewEntriesTruncated, extra: extra, truncated: trunc)

            case "array", "typedarray":
                var declared: Int?, byIdx: [Int: [String: Any]] = [:], maxIdx = -1
                for d in descriptors {
                    guard let n = d["name"] as? String, n != "__proto__" else { continue }
                    if n == "length" { declared = MCPConsoleLog.intValue((d["value"] as? [String: Any])?["value"]).map { max(0, $0) }; continue }
                    guard let idx = MCPConsoleLog.canonicalArrayIndex(n) else { continue }
                    if idx > maxIdx { maxIdx = idx }
                    if idx < MCPConsoleLog.maxExpandPropertiesPerObject, byIdx[idx] == nil { byIdx[idx] = d }
                }
                let total = max(declared ?? 0, maxIdx + 1), cap = min(total, MCPConsoleLog.maxExpandPropertiesPerObject)
                return .array((0..<cap).map { byIdx[$0].map { parseDescriptor($0, childDepth: depth + 1) } ?? .literal("[Empty]") }, truncated: total > MCPConsoleLog.maxExpandPropertiesPerObject)

            case "error":
                let byName = Dictionary(descriptors.compactMap { d in (d["name"] as? String).flatMap { $0 == "__proto__" ? nil : ($0, d) } }, uniquingKeysWith: { first, _ in first })
                var props: [(String, Node)] = [], seen: Set<String> = []
                for key in ["name", "message", "stack", "cause"] {
                    if let d = byName[key] {
                        // Reuse recorded stack description when V8 keeps Error.stack as a lazy accessor.
                        let node = (key == "stack" && d["value"] == nil && meta.description?.contains("\n") == true) ? .literal(meta.description!) : parseDescriptor(d, childDepth: depth + 1)
                        props.append((key, node)); seen.insert(key)
                    } else if key == "name", let cls = meta.className { props.append((key, .literal(cls))); seen.insert(key) }
                    else if key == "stack", let desc = meta.description, desc.contains("\n") { props.append((key, .literal(desc))); seen.insert(key) }
                }
                let (extra, trunc) = enumerableProps(descriptors, depth: depth, skipping: seen, limit: MCPConsoleLog.maxExpandPropertiesPerObject - props.count)
                return .object(props + extra, truncated: trunc)

            default:
                let (props, trunc) = enumerableProps(descriptors, depth: depth)
                return .object(props, truncated: trunc)
            }
        }

        private mutating func enumerableProps(_ descriptors: [[String: Any]], depth: Int, skipping: Set<String> = [], limit: Int = MCPConsoleLog.maxExpandPropertiesPerObject) -> ([(String, Node)], Bool) {
            var props: [(String, Node)] = []
            for d in descriptors {
                guard let n = d["name"] as? String, n != "__proto__", !skipping.contains(n), d["symbol"] == nil, MCPConsoleLog.boolValue(d["enumerable"]) != false else { continue }
                if props.count >= max(0, limit) { return (props, true) }
                props.append((n, parseDescriptor(d, childDepth: depth + 1)))
            }
            return (props, false)
        }

        private mutating func parseDescriptor(_ d: [String: Any], childDepth: Int) -> Node {
            let hasGet = (d["get"] as? [String: Any]).map { ($0["type"] as? String) != "undefined" } ?? false
            let hasSet = (d["set"] as? [String: Any]).map { ($0["type"] as? String) != "undefined" } ?? false
            if d["value"] == nil && (hasGet || hasSet) { return .literal(hasGet && hasSet ? "[Getter/Setter]" : hasGet ? "[Getter]" : "[Setter]") }
            guard let r = d["value"] as? [String: Any] else { return .literal("[Unreadable]") }
            if let scalar = MCPConsoleLog.scalarRemote(r) { return .literal(scalar.json) }
            let subtype = r["subtype"] as? String, desc = MCPConsoleLog.nonEmpty(r["description"]), cls = MCPConsoleLog.nonEmpty(r["className"]), preview = r["preview"] as? [String: Any]
            let fallback = preview.map { MCPConsoleLog.formatPreview($0, fallback: desc ?? cls).summary } ?? MCPConsoleLog.objectTag(subtype: subtype, className: cls, description: desc)
            guard let oid = MCPConsoleLog.nonEmpty(r["objectId"]) else { return .literal(fallback) }
            if enqueued.contains(oid) { return .ref(oid, fallback: fallback) }
            if childDepth < MCPConsoleLog.maxExpandDepth {
                let (entries, entriesTrunc) = preview.map(MCPConsoleLog.extractPreviewEntries) ?? ([], false)
                enqueue(oid, depth: childDepth, meta: ObjectMeta(subtype: subtype, className: cls, description: desc, previewEntries: entries, previewEntriesTruncated: entriesTrunc))
                return .ref(oid, fallback: fallback)
            }
            if let preview, MCPConsoleLog.boolValue(preview["overflow"]) != true,
               (preview["properties"] as? [[String: Any]] ?? []).isEmpty, (preview["entries"] as? [[String: Any]] ?? []).isEmpty {
                if subtype == "array" || subtype == "typedarray" { return .literal([Any]()) }
                if subtype == nil { return .literal([String: Any]()) }
            }
            return .truncated(fallback)
        }

        private func assemble(_ node: Node, ancestors: inout Set<String>, truncated: inout Bool) -> Any {
            switch node {
            case .literal(let v): return v
            case .truncated(let v): truncated = true; return v
            case .ref(let oid, let fallback):
                if ancestors.contains(oid) { return "[Circular]" }
                guard let child = nodes[oid] else { truncated = true; return fallback }
                ancestors.insert(oid); defer { ancestors.remove(oid) }
                return assemble(child, ancestors: &ancestors, truncated: &truncated)
            case .object(let props, let t):
                if t { truncated = true }
                return Dictionary(props.map { ($0.0, assemble($0.1, ancestors: &ancestors, truncated: &truncated)) }, uniquingKeysWith: { _, last in last })
            case .array(let items, let t):
                if t { truncated = true }
                return items.map { assemble($0, ancestors: &ancestors, truncated: &truncated) }
            case .collection(let isMap, let size, let ref, let fallback, let fallbackTrunc, let extra, let t):
                if t { truncated = true }
                let list: [Any]
                if let ref, let resolved = nodes[ref] { list = assemble(resolved, ancestors: &ancestors, truncated: &truncated) as? [Any] ?? [] }
                else {
                    if ref != nil || fallbackTrunc { truncated = true }
                    list = fallback.map { isMap ? [$0.0 ?? "undefined", $0.1] : $0.1 }
                }
                let finalSize = size ?? list.count
                if list.count < finalSize { truncated = true }
                var out: [String: Any] = ["$type": isMap ? "Map" : "Set", "size": finalSize, isMap ? "entries" : "values": list]
                for (k, v) in extra where out[k] == nil { out[k] = assemble(v, ancestors: &ancestors, truncated: &truncated) }
                return out
            }
        }
    }

    fileprivate enum UnavailableReason: Equatable {
        case navigated, contextDestroyed, evicted, released
        var note: String {
            switch self {
            case .navigated: return "Page navigated since this message was logged; showing the recorded preview."
            case .contextDestroyed: return "Execution context was destroyed since this message was logged; showing the recorded preview."
            case .evicted: return "Live object reference was evicted to stay within memory limits; showing the recorded preview."
            case .released: return "Live object reference was released; showing the recorded preview."
            }
        }
    }

    fileprivate struct StackFrame { let function: String?, url: String?, line: Int, column: Int, asyncDescription: String? }
    fileprivate struct ObjectMeta { var subtype: String? = nil, className: String? = nil, description: String? = nil, previewEntries: [(Any?, Any)] = [], previewEntriesTruncated = false }
    fileprivate struct ArgRecord {
        var preview: String, primitiveValue: Any
        var isStructured = false, isExpandable = false, hasHiddenDetail = false
        var leafValue: Any? = nil, meta = ObjectMeta(), liveObjectId: String? = nil, unavailable: UnavailableReason? = nil
    }
    fileprivate struct Entry {
        /// When it was logged, which for a message Chromium kept from before capture is earlier than its arrival.
        let at: Date
        let id: Int, level: String, detailText: String, detailTextTruncated: Bool, listText: String, listTextTruncated: Bool
        let url: String?, line: Int?, column: Int?, source: String?, contextID: Int?
        let stack: [StackFrame], stackTruncated: Bool, hasStructuredArgs: Bool, argsStorageTruncated: Bool
        var args: [ArgRecord]
        var hasMore: Bool { listTextTruncated || detailTextTruncated || argsStorageTruncated || stack.count > 1 || args.contains { $0.hasHiddenDetail || $0.liveObjectId != nil } }
    }

    private var entries: [Entry] = [], nextID = 1, dropped = 0
    public init() {}

    public mutating func recordConsoleAPI(_ params: [String: Any], now: Date = Date()) -> [String] {
        var parsedArgs: [ArgRecord] = [], parts: [String] = [], release: [String] = []
        for raw in params["args"] as? [[String: Any]] ?? [] {
            let arg = Self.parseRemoteObject(raw)
            // Release any V8 handle Chromium minted for non-expandable values we do not retain.
            if arg.liveObjectId == nil, let oid = Self.nonEmpty(raw["objectId"]) { release.append(oid) }
            parsedArgs.append(arg); parts.append(arg.preview)
        }
        let (stack, stackTrunc) = Self.parseStackTrace(params["stackTrace"] as? [String: Any])
        return release + appendEntry(at: Self.date(params["timestamp"], now: now), level: params["type"] as? String ?? "log", rawText: parts.joined(separator: " "), url: stack.first?.url, line: stack.first?.line, column: stack.first?.column, source: nil, contextID: Self.intValue(params["executionContextId"]), stack: stack, stackTruncated: stackTrunc, args: parsedArgs)
    }

    public mutating func recordException(_ params: [String: Any], now: Date = Date()) -> [String] {
        guard let details = params["exceptionDetails"] as? [String: Any] else { return [] }
        let (stack, stackTrunc) = Self.parseStackTrace(details["stackTrace"] as? [String: Any])
        var args: [ArgRecord] = [], release: [String] = [], rawText = details["text"] as? String ?? "Uncaught exception"
        if let exception = details["exception"] as? [String: Any] {
            let parsed = Self.parseRemoteObject(exception)
            if parsed.isStructured { args.append(parsed) }
            if !(parsed.isStructured && parsed.liveObjectId != nil), let oid = Self.nonEmpty(exception["objectId"]) { release.append(oid) }
            if exception["subtype"] as? String == "error", let desc = Self.nonEmpty(exception["description"]) { rawText = desc }
            else if !parsed.preview.isEmpty {
                let prefix = Self.nonEmpty(details["text"])
                rawText = prefix.map { parsed.preview.hasPrefix($0) ? parsed.preview : "\($0) \(parsed.preview)" } ?? parsed.preview
            }
        }
        let url = Self.nonEmpty(details["url"]).map { Self.truncateJSONBytes($0, maxBytes: Self.urlByteLimit).text } ?? stack.first?.url
        let line = Self.intValue(details["lineNumber"]).map { max(1, $0 + 1) } ?? stack.first?.line
        let col = Self.intValue(details["columnNumber"]).map { max(1, $0 + 1) } ?? stack.first?.column
        return release + appendEntry(at: Self.date(params["timestamp"], now: now), level: "error", rawText: rawText, url: url, line: line, column: col, source: nil, contextID: Self.intValue(details["executionContextId"]), stack: stack, stackTruncated: stackTrunc, args: args)
    }

    public mutating func recordLogEntry(_ params: [String: Any], now: Date = Date()) -> [String] {
        guard let entry = params["entry"] as? [String: Any] else { return [] }
        let (stack, stackTrunc) = Self.parseStackTrace(entry["stackTrace"] as? [String: Any])
        let url = Self.nonEmpty(entry["url"]).map { Self.truncateJSONBytes($0, maxBytes: Self.urlByteLimit).text } ?? stack.first?.url
        let line = Self.intValue(entry["lineNumber"]).map { max(1, $0 + 1) } ?? stack.first?.line
        return appendEntry(at: Self.date(entry["timestamp"], now: now), level: entry["level"] as? String ?? "info", rawText: entry["text"] as? String ?? "", url: url, line: line, column: stack.first?.column, source: Self.nonEmpty(entry["source"]), contextID: nil, stack: stack, stackTruncated: stackTrunc, args: [])
    }

    public mutating func executionContextDestroyed(_ contextID: Int) { _ = invalidateLive(reason: .contextDestroyed) { $0.contextID == contextID } }

    public mutating func didNavigate() {
        for i in entries.indices {
            for j in entries[i].args.indices where entries[i].args[j].liveObjectId != nil || entries[i].args[j].unavailable == .contextDestroyed {
                // Upgrade contextDestroyed too: Chromium often emits it right before frameNavigated.
                entries[i].args[j].liveObjectId = nil; entries[i].args[j].unavailable = .navigated
            }
        }
    }

    public mutating func clearAll() -> [String] {
        let live = entries.flatMap { $0.args.compactMap(\.liveObjectId) }
        entries.removeAll(); dropped = 0
        return live
    }

    public mutating func releaseAllLiveObjects() -> [String] { invalidateLive(reason: .released) { _ in true } }

    public mutating func list(level: String, clear: Bool, sinceId: Int? = nil, note: String?) -> (payload: [String: Any], releaseObjectIDs: [String]) {
        // Snapshot dropped before clearAll() zeroes it so callers still see how many messages were lost.
        let droppedCount = dropped
        let wanted = Self.levels(level)
        let matching = entries.filter { entry in
            if let sinceId, entry.id <= sinceId { return false }
            return wanted.isEmpty || wanted.contains(entry.level)
        }
        var shown = matching.suffix(Self.listLimit).map(Self.listed)
        func makePayload() -> [String: Any] {
            var p: [String: Any] = ["entries": shown, "count": matching.count, "contentTrust": "untrusted"]
            if matching.count > shown.count { p["truncated"] = "Showing the last \(shown.count)." }
            if droppedCount > 0 { p["dropped"] = droppedCount }
            if let note, !note.isEmpty { p["note"] = note }
            return p
        }
        // Guard against any oversized serialized reply before clearAll() empties the buffer.
        var payload = makePayload()
        while !shown.isEmpty && Self.jsonBytes(payload) > Self.listPayloadByteLimit {
            shown.removeFirst()
            payload = makePayload()
        }
        return (payload, clear ? clearAll() : [])
    }

    /// Empty for every level.
    private static func levels(_ level: String) -> Set<String> {
        level == "error" ? ["error", "assert"] : level == "warning" ? ["error", "assert", "warning"] : []
    }

    private static func listed(_ e: Entry) -> [String: Any] {
        var d: [String: Any] = ["id": e.id, "level": e.level, "text": e.listText]
        if let url = e.url { d["url"] = url }
        if let line = e.line { d["line"] = line }
        if let source = e.source { d["source"] = source }
        if e.hasMore { d["hasMore"] = true }
        return d
    }

    /// The first message of an agent's window that page_wait event=console waits for, as page_console lists it.
    public func first(in window: MCPEventWait.Window, level: String, match: String?) -> (id: Int, entry: [String: Any])? {
        let wanted = Self.levels(level), seen = window.excluded(.console)
        return entries.first {
            $0.at.isAtOrAfter(window.since) && !seen.contains($0.id) && (wanted.isEmpty || wanted.contains($0.level))
                && MCPEventWait.matches($0.detailText, match)
        }.map { ($0.id, Self.listed($0)) }
    }

    public func detailPlan(id: Int) -> DetailLookup {
        if let entry = entries.first(where: { $0.id == id }) { return .found(DetailPlan(entry: entry)) }
        if id >= 1 && id < nextID {
            let state = entries.first.map { "oldest available is \($0.id)" } ?? "the buffer is empty"
            return .missing("Console entry \(id) is no longer in the buffer (\(state)). Call page_console without id to list current entries.")
        }
        let tail = nextID == 1 ? ". No console entries have been recorded yet." : " (latest recorded id is \(nextID - 1)). Call page_console without id to list current entries."
        return .missing("No console entry with id \(id)\(tail)")
    }

    // MARK: - Eviction & lifecycle helpers

    private mutating func invalidateLive(reason: UnavailableReason, matching: (Entry) -> Bool) -> [String] {
        var ids: [String] = []
        for i in entries.indices where matching(entries[i]) {
            for j in entries[i].args.indices {
                if let oid = entries[i].args[j].liveObjectId { ids.append(oid); entries[i].args[j].liveObjectId = nil; entries[i].args[j].unavailable = reason }
            }
        }
        return ids
    }

    /// Bounds stored per-entry argument strings/previews at record time so large logged strings
    /// cannot accumulate unbounded memory in the 300-entry ring buffer. Stops at the first omitted
    /// argument so stored `args` always stays a strict positional prefix `[0..<k]`.
    private static func boundStoredArgs(_ rawArgs: [ArgRecord], release: inout [String]) -> ([ArgRecord], Bool) {
        guard rawArgs.contains(where: \.isStructured) else { return ([], false) }
        var out: [ArgRecord] = [], budget = maxExpandBytes, truncated = false
        let perArgCap = maxExpandBytes / 2
        func clamp(_ s: String, _ limit: Int) -> String {
            let (text, t) = truncateJSONBytes(s, maxBytes: limit)
            if t { truncated = true }
            return text
        }
        for (idx, var arg) in rawArgs.enumerated() {
            if budget <= 0 || out.count >= maxExpandPropertiesPerObject * 2 {
                truncated = true
                release += rawArgs.dropFirst(idx).compactMap(\.liveObjectId)
                break
            }
            let cap = max(64, min(budget, perArgCap))
            arg.preview = clamp(arg.preview, cap)
            if let desc = arg.meta.description { arg.meta.description = clamp(desc, perArgCap) }
            if let s = arg.primitiveValue as? String { arg.primitiveValue = clamp(s, cap) }
            if let leaf = arg.leafValue as? String { arg.leafValue = clamp(leaf, cap) }
            let cost = max(arg.preview.utf8.count, (arg.primitiveValue as? String)?.utf8.count ?? 8)
            budget = max(0, budget - cost)
            out.append(arg)
        }
        return (out, truncated)
    }

    /// DevTools gives milliseconds since 1970; never later than its arrival.
    private static func date(_ timestamp: Any?, now: Date) -> Date {
        guard let ms = (timestamp as? NSNumber)?.doubleValue, ms.isFinite, ms > 0 else { return now }
        return min(now, Date(timeIntervalSince1970: ms / 1000))
    }

    private mutating func appendEntry(
        at: Date, level: String, rawText: String, url: String?, line: Int?, column: Int?, source: String?,
        contextID: Int?, stack: [StackFrame], stackTruncated: Bool, args initialArgs: [ArgRecord]
    ) -> [String] {
        var release: [String] = []
        let hasStructured = initialArgs.contains(where: \.isStructured)
        var (args, argsStorageTrunc) = Self.boundStoredArgs(initialArgs, release: &release)
        var kept = 0
        for j in args.indices where args[j].liveObjectId != nil {
            if kept < Self.liveObjectLimit { kept += 1 } else { release.append(args[j].liveObjectId!); args[j].liveObjectId = nil; args[j].unavailable = .evicted }
        }
        let (detailText, detailTrunc) = Self.truncateJSONBytes(rawText, maxBytes: Self.detailTextByteLimit)
        let (listText, listTrunc) = Self.truncateJSONBytes(detailText, maxBytes: Self.listTextByteLimit)
        entries.append(Entry(at: at, id: nextID, level: level, detailText: detailText, detailTextTruncated: detailTrunc, listText: listText, listTextTruncated: listTrunc, url: url, line: line, column: column, source: source, contextID: contextID, stack: stack, stackTruncated: stackTruncated, hasStructuredArgs: hasStructured, argsStorageTruncated: argsStorageTrunc, args: args))
        nextID += 1
        if entries.count > Self.bufferLimit {
            let overflow = entries.count - Self.bufferLimit
            release += entries.prefix(overflow).flatMap { $0.args.compactMap(\.liveObjectId) }
            entries.removeFirst(overflow); dropped += overflow
        }
        let windowCutoff = max(0, entries.count - Self.liveEntryWindow)
        var liveCount = entries.reduce(0) { $0 + $1.args.count { $0.liveObjectId != nil } }
        for i in entries.indices where i < windowCutoff || liveCount > Self.liveObjectLimit {
            for j in entries[i].args.indices where entries[i].args[j].liveObjectId != nil {
                guard i < windowCutoff || liveCount > Self.liveObjectLimit else { break }
                release.append(entries[i].args[j].liveObjectId!); entries[i].args[j].liveObjectId = nil; entries[i].args[j].unavailable = .evicted
                liveCount -= 1
            }
        }
        return release
    }

    // MARK: - CDP parsing & previews

    /// Returns `(text, json)` for primitives, functions, and non-expandable leaf objects; `nil` for expandable objects.
    fileprivate static func scalarRemote(_ raw: [String: Any]) -> (text: String, json: Any)? {
        let type = raw["type"] as? String ?? "", subtype = raw["subtype"] as? String
        if type == "undefined" { return ("undefined", "undefined") }
        if subtype == "null" || raw["value"] is NSNull { return ("null", NSNull()) }
        if let u = raw["unserializableValue"] as? String { return (u, u) }
        if let v = raw["value"] { return (formatPrimitive(v), sanitizeJSON(v)) }
        if type == "function" { let fn = formatFunction(raw["description"] as? String); return (fn, fn) }
        let desc = nonEmpty(raw["description"])
        if type != "object" { let t = desc ?? type; return (t, t) }
        if let subtype, leafSubtypes.contains(subtype) { let t = formatLeaf(subtype: subtype, description: desc); return (t, t) }
        return nil
    }

    private static func parseRemoteObject(_ raw: [String: Any]) -> ArgRecord {
        let subtype = raw["subtype"] as? String, desc = nonEmpty(raw["description"]), cls = nonEmpty(raw["className"])
        if let scalar = scalarRemote(raw) {
            let structured = raw["type"] as? String == "object" && ["proxy", "node", "weakmap", "weakset"].contains(subtype ?? "")
            return ArgRecord(preview: scalar.text, primitiveValue: scalar.json, isStructured: structured, leafValue: structured ? scalar.text : nil, meta: ObjectMeta(subtype: subtype, className: cls, description: desc))
        }
        let oid = nonEmpty(raw["objectId"]), preview = raw["preview"] as? [String: Any]
        if subtype == "error" {
            let summary = desc ?? cls ?? "Error", structured = oid != nil || !(preview?["properties"] as? [[String: Any]] ?? []).isEmpty
            return ArgRecord(preview: summary, primitiveValue: summary, isStructured: structured, isExpandable: oid != nil, hasHiddenDetail: structured, meta: ObjectMeta(subtype: subtype, className: cls, description: desc), liveObjectId: oid)
        }
        let (summary, hidden) = preview.map { formatPreview($0, fallback: desc ?? cls) } ?? (desc ?? cls ?? "Object", true)
        let (entries, entriesTrunc) = preview.map(extractPreviewEntries) ?? ([], false)
        return ArgRecord(preview: summary, primitiveValue: summary, isStructured: true, isExpandable: true, hasHiddenDetail: hidden, meta: ObjectMeta(subtype: subtype, className: cls, description: desc, previewEntries: entries, previewEntriesTruncated: entriesTrunc), liveObjectId: oid)
    }

    fileprivate static func formatLeaf(subtype: String, description: String?) -> String {
        if subtype == "null" { return "null" }
        if subtype == "node" {
            guard let d = description, !d.isEmpty else { return "[Element]" }
            if let special = ["#document": "[Document]", "#text": "[Text]", "#document-fragment": "[DocumentFragment]"][d] { return special }
            let trimmed = truncateJSONBytes(d, maxBytes: 120).text
            return trimmed.hasPrefix("<") ? trimmed : "<\(trimmed)>"
        }
        return description ?? ["date": "Date", "regexp": "RegExp", "proxy": "[Proxy]", "weakmap": "WeakMap", "weakset": "WeakSet"][subtype] ?? subtype
    }

    fileprivate static func formatFunction(_ description: String?) -> String {
        guard let d = description, let r = d.range(of: #"(?:async\s+)?function\s*\*?\s*([A-Za-z_$][\w$]*)"#, options: .regularExpression),
              let name = d[r].split(whereSeparator: { $0.isWhitespace || $0 == "*" }).last, name != "function" else { return "[Function]" }
        return "[Function: \(truncateJSONBytes(String(name), maxBytes: 80).text)]"
    }

    fileprivate static func objectTag(subtype: String?, className: String?, description: String?) -> String {
        if let d = description, d != "Object" { return "[\(truncateJSONBytes(d, maxBytes: 80).text)]" }
        if let c = className, c != "Object" { return "[\(truncateJSONBytes(c, maxBytes: 80).text)]" }
        return subtype == "array" ? "[Array]" : "[Object]"
    }

    fileprivate static func bracketedCount(_ description: String?) -> Int? {
        guard let d = description, let o = d.lastIndex(of: "("), let c = d.lastIndex(of: ")"), o < c else { return nil }
        return Int(d[d.index(after: o)..<c])
    }

    fileprivate static func canonicalArrayIndex(_ name: String) -> Int? {
        guard let idx = UInt32(name), idx < UInt32.max, String(idx) == name else { return nil }
        return Int(idx)
    }

    fileprivate static func extractPreviewEntries(_ preview: [String: Any]) -> ([(Any?, Any)], Bool) {
        var truncated = boolValue(preview["overflow"]) == true
        func convert(_ p: [String: Any]) -> Any {
            let (val, nested) = previewValue(p["type"] as? String ?? "", p["subtype"] as? String, p["description"] as? String, p)
            if nested || boolValue(p["overflow"]) == true { truncated = true }
            return val
        }
        let list = (preview["entries"] as? [[String: Any]] ?? []).map { item -> (Any?, Any) in
            ((item["key"] as? [String: Any]).map(convert), (item["value"] as? [String: Any]).map(convert) ?? "undefined")
        }
        return (list, truncated)
    }

    fileprivate static func previewEntryPair(_ preview: [String: Any]?, isMap: Bool) -> (Any?, Any, Bool) {
        guard let preview else { return (nil, "undefined", true) }
        var key: Any?, val: Any = "undefined", truncated = boolValue(preview["overflow"]) == true
        for p in preview["properties"] as? [[String: Any]] ?? [] {
            let (parsed, nested) = previewValue(p["type"] as? String ?? "", p["subtype"] as? String, p["value"] as? String, nil)
            if nested { truncated = true }
            if isMap && p["name"] as? String == "key" { key = parsed } else if p["name"] as? String == "value" { val = parsed }
        }
        return (key, val, truncated)
    }

    private static func previewValue(_ type: String, _ subtype: String?, _ text: String?, _ preview: [String: Any]?) -> (Any, Bool) {
        if subtype == "null" { return (NSNull(), false) }
        if type == "undefined" { return ("undefined", false) }
        if type == "accessor" { return ("[Getter]", true) }
        if type == "boolean" { return (text == "true", false) }
        if type == "number", let text, let d = Double(text), d.isFinite {
            if let exact = Int(exactly: d) { return (exact, false) }
            return (d, false)
        }
        if type == "string" { return (text ?? "", false) }
        if type == "object" {
            if let subtype, leafSubtypes.contains(subtype) { return (formatLeaf(subtype: subtype, description: text), false) }
            let rendered = preview.map { formatPreview($0, fallback: text).summary } ?? ((text?.isEmpty == false && text != "Object") ? text! : "{…}")
            return (rendered, true)
        }
        return (text ?? type, false)
    }

    fileprivate static func formatPreview(_ preview: [String: Any], fallback: String?) -> (summary: String, hasHiddenDetail: Bool) {
        let subtype = preview["subtype"] as? String, overflow = boolValue(preview["overflow"]) == true, desc = nonEmpty(preview["description"]) ?? fallback
        let properties = preview["properties"] as? [[String: Any]] ?? [], entries = preview["entries"] as? [[String: Any]] ?? []
        if let subtype, leafSubtypes.contains(subtype) { return (formatLeaf(subtype: subtype, description: desc), false) }
        if subtype == "error" { return (desc ?? "Error", overflow || !properties.isEmpty) }

        var hidden = overflow
        func slot(_ type: String, _ subtype: String?, _ text: String?, _ ov: Bool = false) -> String {
            if ov || type == "accessor" || (type == "object" && !leafSubtypes.contains(subtype ?? "")) { hidden = true }
            if subtype == "null" { return "null" }
            if type == "undefined" { return "undefined" }
            if type == "accessor" { return "[Getter]" }
            if type == "string" { return quote(truncateJSONBytes(text ?? "", maxBytes: 80).text) }
            if type == "function" { return nonEmpty(text) ?? "[Function]" }
            if type == "object" {
                if let subtype, leafSubtypes.contains(subtype) { return formatLeaf(subtype: subtype, description: text) }
                return subtype == "array" ? (text ?? "Array") : ((text?.isEmpty == false && text != "Object") ? text! : "{…}")
            }
            return text ?? type
        }

        if subtype == "map" || subtype == "set" {
            let isMap = subtype == "map"
            var items = entries.map { item -> String in
                let kp = item["key"] as? [String: Any], vp = item["value"] as? [String: Any]
                let vs = slot(vp?["type"] as? String ?? "undefined", vp?["subtype"] as? String, vp?["description"] as? String, boolValue(vp?["overflow"]) == true)
                return isMap ? "\(slot(kp?["type"] as? String ?? "undefined", kp?["subtype"] as? String, kp?["description"] as? String, boolValue(kp?["overflow"]) == true)) => \(vs)" : vs
            }
            if overflow { items.append("…") }
            return ("\(desc ?? "\(isMap ? "Map" : "Set")(\(entries.count))") {\(items.joined(separator: ", "))}", hidden)
        }
        let isArray = subtype == "array" || subtype == "typedarray"
        var items = properties.map { p -> String in
            let v = slot(p["type"] as? String ?? "", p["subtype"] as? String, p["value"] as? String), name = p["name"] as? String ?? ""
            return isArray ? (canonicalArrayIndex(name) == nil ? "\(name): \(v)" : v) : "\(name): \(v)"
        }
        if overflow { items.append("…") }
        let body = isArray ? "[\(items.joined(separator: ", "))]" : "{\(items.joined(separator: ", "))}"
        let prefix = (subtype == "typedarray" || (!isArray && desc != "Object")) ? desc : nil
        return (prefix.map { "\($0) \(body)" } ?? body, hidden)
    }

    private static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\r").replacingOccurrences(of: "\t", with: "\\t") + "\""
    }

    private static func parseStackTrace(_ raw: [String: Any]?) -> ([StackFrame], Bool) {
        guard var cur = raw else { return ([], false) }
        var frames: [StackFrame] = [], pendingAsync: String?, isParent = false, hops = 0
        while hops < 50 {
            hops += 1
            if isParent, let d = nonEmpty(cur["description"]) { pendingAsync = truncateJSONBytes(d, maxBytes: functionNameByteLimit).text }
            for f in cur["callFrames"] as? [[String: Any]] ?? [] {
                if frames.count >= maxStackFrames { return (frames, true) }
                frames.append(StackFrame(
                    function: nonEmpty(f["functionName"]).map { truncateJSONBytes($0, maxBytes: functionNameByteLimit).text },
                    url: nonEmpty(f["url"]).map { truncateJSONBytes($0, maxBytes: urlByteLimit).text },
                    line: max(1, (intValue(f["lineNumber"]) ?? 0) + 1), column: max(1, (intValue(f["columnNumber"]) ?? 0) + 1),
                    asyncDescription: pendingAsync
                ))
                pendingAsync = nil
            }
            guard let parent = cur["parent"] as? [String: Any] else { return (frames, false) }
            cur = parent; isParent = true
        }
        return (frames, cur["parent"] != nil)
    }

    // MARK: - UTF-8 & JSON helpers

    private static func jsonScalarBytes(_ scalar: UnicodeScalar) -> Int {
        switch scalar.value {
        case 0x08, 0x09, 0x0A, 0x0C, 0x0D, 0x22, 0x2F, 0x5C: return 2
        case 0x00..<0x20: return 6
        default: return scalar.utf8.count
        }
    }

    /// Truncates by JSON-encoded UTF-8 byte cost so control-character escaping cannot blow reply limits.
    private static func truncateJSONBytes(_ text: String, maxBytes: Int) -> (text: String, truncated: Bool) {
        var total = 0
        for s in text.unicodeScalars { total += jsonScalarBytes(s) }
        if total <= maxBytes { return (text, false) }
        let budget = max(0, maxBytes - 3)
        var used = 0, scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let step = jsonScalarBytes(scalar)
            if used + step > budget { break }
            scalars.append(scalar); used += step
        }
        return (String(scalars) + (maxBytes >= 3 ? "…" : ""), true)
    }

    private static func formatPrimitive(_ value: Any) -> String {
        if let s = value as? String { return s }
        if value is NSNull { return "null" }
        if let n = value as? NSNumber { return isBool(n) ? (n.boolValue ? "true" : "false") : n.stringValue }
        return "\(value)"
    }

    fileprivate static func nonEmpty(_ raw: Any?) -> String? { (raw as? String).flatMap { $0.isEmpty ? nil : $0 } }
    private static func isBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }
    fileprivate static func boolValue(_ raw: Any?) -> Bool? { (raw as? NSNumber).flatMap { isBool($0) ? $0.boolValue : nil } }
    fileprivate static func intValue(_ raw: Any?) -> Int? {
        guard let n = raw as? NSNumber, !isBool(n) else { return nil }
        return Int(exactly: n.doubleValue)
    }

    fileprivate static func sanitizeJSON(_ value: Any) -> Any {
        if value is NSNull || value is String { return value }
        if let n = value as? NSNumber {
            if isBool(n) { return n }
            if n.doubleValue.isNaN { return "NaN" }
            if n.doubleValue.isInfinite { return n.doubleValue > 0 ? "Infinity" : "-Infinity" }
            return n
        }
        if let a = value as? [Any] { return a.map(sanitizeJSON) }
        if let d = value as? [String: Any] { return d.mapValues(sanitizeJSON) }
        return "\(value)"
    }

    private static func jsonBytes(_ value: Any) -> Int {
        (try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys])).map { max(0, $0.count - 2) } ?? Int.max
    }

    private static func fitJSON(_ value: Any, maxBytes: Int) -> Any {
        if jsonBytes(value) <= maxBytes { return value }
        if let s = value as? String {
            var limit = max(0, maxBytes - 2)
            while limit > 0 {
                let candidate = truncateJSONBytes(s, maxBytes: limit).text, bytes = jsonBytes(candidate)
                if bytes <= maxBytes { return candidate }
                limit = max(0, limit - max(1, bytes - maxBytes))
            }
            return "…"
        }
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for k in dict.keys.sorted() {
                var next = out; next[k] = dict[k]!
                if jsonBytes(next) <= maxBytes { out = next; continue }
                let rem = maxBytes - jsonBytes(out) - jsonBytes(k) - 3
                if out.isEmpty && rem >= 16 { next[k] = fitJSON(dict[k]!, maxBytes: rem); if jsonBytes(next) <= maxBytes { out = next } }
                break
            }
            return out
        }
        if let arr = value as? [Any] {
            var out: [Any] = []
            for item in arr {
                var next = out; next.append(item)
                if jsonBytes(next) <= maxBytes { out = next; continue }
                let rem = maxBytes - jsonBytes(out) - (out.isEmpty ? 0 : 1)
                if out.isEmpty && rem >= 16 { next[next.count - 1] = fitJSON(item, maxBytes: rem); if jsonBytes(next) <= maxBytes { out = next } }
                break
            }
            return out
        }
        return "[Truncated]"
    }
}
