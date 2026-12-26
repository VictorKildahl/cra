import Foundation

/// Bounded per-tab network request buffer with monotonic entry IDs, header/URL/body
/// redaction and opt-in bounded detail/body inspection via CDP.
public struct MCPNetworkLog: Sendable {
    public static let bufferLimit = 1000
    public static let listLimit = 100
    public static let listPayloadByteLimit = 195_000
    public static let detailPayloadByteLimit = 195_000
    public static let requestBodyLimit = 16_384
    public static let responseBodyLimit = 16_384
    public static let totalPostDataCap = 1_048_576
    public static let urlByteLimit = 500
    public static let maxURLFilterBytes = 512
    public static let errorByteLimit = 200
    public static let maxHeadersPerSide = 64
    public static let maxHeaderNameBytes = 128
    public static let maxHeaderValueBytes = 1000
    public static let maxHeadersBytesPerSide = 16_384
    public static let maxBodyFetchContentLength = 1_048_576
    public static let maxStackFrames = 25
    public static let maxTotalBufferSize = 8_388_608
    public static let maxResourceBufferSize = 1_048_576
    public static let maxPostDataSize = 16_384
    public static let captureEnableParams: [String: Int] = [
        "maxTotalBufferSize": maxTotalBufferSize,
        "maxResourceBufferSize": maxResourceBufferSize,
        "maxPostDataSize": maxPostDataSize,
    ]
    public static let captureStartedNote = "Capture started with this call; requests before it aren't in the log. Call again after acting."
    public static let captureNotStartedMessage = "Network capture hasn't started on this tab yet. Call page_network without id first, or pass captureNetwork=true to tab_open or page_navigate."
    public static let webKitCaptureRefusal = "Network capture is not available on sites that open in Safari's engine."

    /// Whether the caller opted into pre-navigation network capture (`captureNetwork: true`).
    public static func captureRequested(_ arguments: [String: Any]) -> Bool {
        boolValue(arguments["captureNetwork"]) == true
    }

    /// Why `tab_open` or `page_navigate` with `captureNetwork=true` must refuse before acting, or nil when it may proceed.
    public static func captureProblem(captureNetwork: Bool, usesWebKit: Bool) -> String? {
        captureNetwork && usesWebKit ? webKitCaptureRefusal : nil
    }

    /// The first `page_network` list call notes that prior requests were missed; pre-armed capture omits it.
    public static func listNote(startedOnThisCall: Bool) -> String? {
        startedOnThisCall ? captureStartedNote : nil
    }

    public enum EntryState: String, Sendable {
        case pending, answered, failed, canceled
    }

    public enum UnavailableReason: Equatable, Sendable {
        case notCapturing, navigated, unavailable
    }

    public enum BodyFetchPlan: Equatable, Sendable {
        case none
        case skip(reason: String, note: String?)
        case inline(String)
        case fetchFromCDP(fallback: String?)
    }

    public struct RedirectHop: Equatable, Sendable {
        public let url: String
        public let toURL: String
        public let method: String
        public let toMethod: String?
        public let status: Int
    }

    public struct StackFrame: Equatable, Sendable {
        public let function: String?
        public let url: String?
        public let line: Int
        public let column: Int
        public let asyncDescription: String?
    }

    public struct Initiator: Equatable, Sendable {
        public let type: String
        public let url: String?
        public let line: Int?
        public let column: Int?
        public let stack: [StackFrame]
        public let stackTruncated: Bool
    }

    public struct Timing: Equatable, Sendable {
        public var ttfbMs: Int?
        public var durationMs: Int?
    }

    public struct Entry: Sendable {
        public let id: Int
        public let requestID: String
        public let loaderID: String?
        public let method: String
        public var currentMethod: String
        public var url: String
        public var urlTruncated: Bool
        public let initialType: String
        public var type: String
        public var statuses: [Int]
        public var redirects: [RedirectHop]
        public var state: EntryState
        public var finished: Bool
        /// When the response was all there or the request failed: from then on page_network can read its body. An event
        /// stream never ends, so for one it is when the response began.
        public var settledAt: Date?
        public var error: String?
        public var errorTruncated: Bool
        public var mimeType: String?
        public var protocolName: String?
        public var fromCache: Bool
        public var fromServiceWorker: Bool
        public var encodedDataLength: Int?
        public var startTimestamp: Double?
        public var responseTimestamp: Double?
        public var endTimestamp: Double?
        public var timing: Timing?
        public let initiator: Initiator?
        public var requestHeaders: [String: String]
        public var requestHeadersTruncated: Bool
        public var responseHeaders: [String: String]
        public var responseHeadersTruncated: Bool
        public var requestContentType: String?
        public var requestContentLength: Int?
        public var responseContentType: String?
        public var responseContentLength: Int?
        public let hasPostDataFlag: Bool
        public var inlinePostData: String?
        public var inlinePostDataIsBinary: Bool
        public var storedPostDataBytes: Int
        public var requestBodyAvailable: Bool
        public var responseBodyAvailable: Bool
        public var unavailableReason: UnavailableReason?

        public var isWrite: Bool {
            !["GET", "HEAD", "OPTIONS"].contains(method.uppercased())
        }

        public var isFailed: Bool {
            switch state {
            case .failed:
                return true
            case .answered:
                guard let finalStatus = statuses.last else { return false }
                return (400...599).contains(finalStatus)
            case .pending, .canceled:
                return false
            }
        }

        public var isNoBodyResponse: Bool {
            type.caseInsensitiveCompare("WebSocket") == .orderedSame
                || currentMethod.uppercased() == "HEAD"
                || statuses.last == 204
                || statuses.last == 304
        }

        public var hasRequestBody: Bool {
            hasPostDataFlag || inlinePostData != nil || inlinePostDataIsBinary
        }

        public var hasResponseBody: Bool {
            !statuses.isEmpty && state != .failed && state != .canceled && !isNoBodyResponse
        }

        public var hasMore: Bool {
            urlTruncated
                || errorTruncated
                || !requestHeaders.isEmpty
                || !responseHeaders.isEmpty
                || !redirects.isEmpty
                || hasRequestBody
                || hasResponseBody
                || initiator != nil
                || mimeType != nil
                || protocolName != nil
                || encodedDataLength != nil
                || timing != nil
                || fromCache
                || fromServiceWorker
        }
    }

    public enum DetailLookup: Sendable {
        case missing(String)
        case found(DetailPlan)
    }

    public struct DetailPlan: Sendable {
        fileprivate let entry: Entry

        fileprivate init(entry: Entry) {
            self.entry = entry
        }

        public var requestID: String { entry.requestID }

        public func requestBodyPlan(allowsScripts: Bool) -> BodyFetchPlan {
            guard entry.hasRequestBody else { return .none }
            if !allowsScripts && (entry.type == "Document" || entry.initialType == "Document") && entry.isWrite {
                return .skip(reason: "form_when_scripts_off", note: nil)
            }
            if entry.inlinePostDataIsBinary {
                return .skip(reason: "binary", note: nil)
            }
            if let ct = entry.requestContentType {
                if ct == "multipart/form-data" {
                    return .skip(reason: "multipart", note: nil)
                }
                if MCPNetworkLog.isXMLMIME(ct) {
                    return .skip(reason: "xml", note: nil)
                }
                if !MCPNetworkLog.isTextMIME(ct) {
                    return .skip(reason: "binary", note: nil)
                }
            }
            if let len = entry.requestContentLength, len > MCPNetworkLog.maxBodyFetchContentLength {
                return .skip(reason: "too_large", note: nil)
            }
            if let inline = entry.inlinePostData {
                let len = entry.requestContentLength ?? 0
                if inline.utf8.count < MCPNetworkLog.requestBodyLimit - 4 && len <= MCPNetworkLog.requestBodyLimit {
                    return .inline(inline)
                }
                if entry.requestBodyAvailable {
                    return .fetchFromCDP(fallback: inline)
                }
                return .inline(inline)
            }
            if entry.requestBodyAvailable {
                return .fetchFromCDP(fallback: nil)
            }
            let note = entry.unavailableReason == .navigated
                ? "Page navigated since this request was recorded; request body is no longer available."
                : "Request body is no longer available in Chromium's buffer."
            return .skip(reason: "unavailable", note: note)
        }

        public func responseBodyPlan() -> BodyFetchPlan {
            if entry.state == .pending {
                return .skip(reason: "in_progress", note: nil)
            }
            if entry.isNoBodyResponse {
                return .skip(reason: "no_body", note: nil)
            }
            guard entry.hasResponseBody else { return .none }
            let mime = entry.responseContentType ?? entry.mimeType
            if mime == "text/event-stream" {
                return .skip(reason: "streaming", note: nil)
            }
            if !entry.finished {
                return .skip(reason: "in_progress", note: nil)
            }
            if mime == "multipart/form-data" {
                return .skip(reason: "multipart", note: nil)
            }
            if MCPNetworkLog.isXMLMIME(mime) {
                return .skip(reason: "xml", note: nil)
            }
            if !MCPNetworkLog.isTextMIME(mime) {
                return .skip(reason: "binary", note: nil)
            }
            if let len = entry.responseContentLength, len > MCPNetworkLog.maxBodyFetchContentLength {
                return .skip(reason: "too_large", note: nil)
            }
            guard entry.responseBodyAvailable else {
                let note = entry.unavailableReason == .navigated
                    ? "Page navigated since this request was recorded; response body is no longer available."
                    : "Response body was recorded without full capture or is no longer available in Chromium's buffer."
                return .skip(reason: "unavailable", note: note)
            }
            return .fetchFromCDP(fallback: nil)
        }

        public func buildPayload(
            allowsScripts: Bool,
            includeBody: Bool,
            fetchedRequestPostData: String? = nil,
            requestBodyFetchFailed: Bool = false,
            fetchedResponseBody: (body: String, base64Encoded: Bool)? = nil,
            responseBodyFetchFailed: Bool = false
        ) -> [String: Any] {
            var out: [String: Any] = [
                "id": entry.id,
                "method": entry.method,
                "url": entry.url,
                "type": entry.type,
                "state": entry.state.rawValue,
                "hasRequestBody": entry.hasRequestBody,
                "hasResponseBody": entry.hasResponseBody,
                "contentTrust": "untrusted",
            ]
            if entry.currentMethod != entry.method {
                out["finalMethod"] = entry.currentMethod
            }
            if !entry.statuses.isEmpty {
                out["status"] = entry.statuses.map(String.init).joined(separator: " → ")
            }
            if !entry.redirects.isEmpty {
                out["redirects"] = entry.redirects.map { hop -> [String: Any] in
                    var d: [String: Any] = [
                        "url": hop.url,
                        "toUrl": hop.toURL,
                        "method": hop.method,
                        "status": hop.status,
                    ]
                    if let toMethod = hop.toMethod { d["finalMethod"] = toMethod }
                    return d
                }
            }
            if let error = entry.error, !error.isEmpty { out["error"] = error }
            if let mimeType = entry.mimeType { out["mimeType"] = mimeType }
            if let protocolName = entry.protocolName { out["protocol"] = protocolName }
            if entry.fromCache { out["fromCache"] = true }
            if entry.fromServiceWorker { out["fromServiceWorker"] = true }
            if let encoded = entry.encodedDataLength { out["encodedDataLength"] = encoded }
            if let timing = entry.timing {
                var t: [String: Any] = [:]
                if let duration = timing.durationMs { t["durationMs"] = duration }
                if let ttfb = timing.ttfbMs { t["ttfbMs"] = ttfb }
                if !t.isEmpty { out["timing"] = t }
            }
            if let initiator = entry.initiator {
                var initDict: [String: Any] = ["type": initiator.type]
                if let url = initiator.url { initDict["url"] = url }
                if let line = initiator.line { initDict["line"] = line }
                if let col = initiator.column { initDict["column"] = col }
                if !initiator.stack.isEmpty {
                    initDict["stack"] = initiator.stack.map { frame -> [String: Any] in
                        var f: [String: Any] = ["line": frame.line, "column": frame.column]
                        if let fn = frame.function { f["function"] = fn }
                        if let url = frame.url { f["url"] = url }
                        if let asyncDesc = frame.asyncDescription { f["asyncDescription"] = asyncDesc }
                        return f
                    }
                    if initiator.stackTruncated { initDict["stackTruncated"] = true }
                }
                out["initiator"] = initDict
            }
            if !entry.requestHeaders.isEmpty {
                out["requestHeaders"] = entry.requestHeaders
                if entry.requestHeadersTruncated { out["requestHeadersTruncated"] = true }
            }
            if !entry.responseHeaders.isEmpty {
                out["responseHeaders"] = entry.responseHeaders
                if entry.responseHeadersTruncated { out["responseHeadersTruncated"] = true }
            }

            if includeBody {
                var notes: [String] = []
                switch requestBodyPlan(allowsScripts: allowsScripts) {
                case .none:
                    break
                case .skip(let reason, let note):
                    out["requestBodySkipped"] = reason
                    if let note { notes.append(note) }
                case .inline(let raw):
                    applyTextBody(raw, mimeType: entry.requestContentType, limit: MCPNetworkLog.requestBodyLimit, bodyKey: "requestBody", truncKey: "requestBodyTruncated", skipKey: "requestBodySkipped", into: &out)
                case .fetchFromCDP(let fallback):
                    if let fetched = fetchedRequestPostData {
                        applyTextBody(fetched, mimeType: entry.requestContentType, limit: MCPNetworkLog.requestBodyLimit, bodyKey: "requestBody", truncKey: "requestBodyTruncated", skipKey: "requestBodySkipped", into: &out)
                    } else if let fallback {
                        applyTextBody(fallback, mimeType: entry.requestContentType, limit: MCPNetworkLog.requestBodyLimit, bodyKey: "requestBody", truncKey: "requestBodyTruncated", skipKey: "requestBodySkipped", into: &out)
                        if requestBodyFetchFailed {
                            notes.append("Full request body was no longer in Chromium's buffer; showing recorded prefix.")
                        }
                    } else {
                        out["requestBodySkipped"] = "unavailable"
                        notes.append(entry.unavailableReason == .navigated
                            ? "Page navigated since this request was recorded; request body is no longer available."
                            : "Request body is no longer available in Chromium's buffer.")
                    }
                }

                switch responseBodyPlan() {
                case .none:
                    break
                case .skip(let reason, let note):
                    out["responseBodySkipped"] = reason
                    if let note { notes.append(note) }
                case .inline(let raw):
                    applyTextBody(raw, mimeType: entry.responseContentType ?? entry.mimeType, limit: MCPNetworkLog.responseBodyLimit, bodyKey: "responseBody", truncKey: "responseBodyTruncated", skipKey: "responseBodySkipped", into: &out)
                case .fetchFromCDP:
                    if let fetched = fetchedResponseBody {
                        if let decoded = MCPNetworkLog.decodeTextBody(fetched.body, base64Encoded: fetched.base64Encoded) {
                            applyTextBody(decoded, mimeType: entry.responseContentType ?? entry.mimeType, limit: MCPNetworkLog.responseBodyLimit, bodyKey: "responseBody", truncKey: "responseBodyTruncated", skipKey: "responseBodySkipped", into: &out)
                        } else {
                            out["responseBodySkipped"] = "binary"
                        }
                    } else {
                        out["responseBodySkipped"] = "unavailable"
                        notes.append(entry.unavailableReason == .navigated
                            ? "Page navigated since this request was recorded; response body is no longer available."
                            : (responseBodyFetchFailed
                                ? "Response body is no longer available in Chromium's buffer."
                                : "Response body could not be read from Chromium's buffer."))
                    }
                }

                if !notes.isEmpty {
                    out["note"] = notes.joined(separator: " ")
                }
            }

            // Enforce final 195,000-byte JSON payload budget: responseBody -> requestBody -> redirects -> headers.
            let trimOrder: [(field: String, truncKey: String)] = [
                ("responseBody", "responseBodyTruncated"),
                ("requestBody", "requestBodyTruncated"),
                ("redirects", "redirectsTruncated"),
                ("responseHeaders", "responseHeadersTruncated"),
                ("requestHeaders", "requestHeadersTruncated"),
            ]
            var trimmedField = false
            for (field, truncKey) in trimOrder {
                if MCPNetworkLog.jsonBytes(out) <= MCPNetworkLog.detailPayloadByteLimit { break }
                if out.removeValue(forKey: field) != nil {
                    out[truncKey] = true
                    trimmedField = true
                }
            }
            if trimmedField {
                let extra = "Some detail fields were omitted to stay within the reply size limit."
                if let existing = out["note"] as? String, !existing.isEmpty {
                    out["note"] = existing + " " + extra
                } else {
                    out["note"] = extra
                }
            }
            return out
        }

        private func applyTextBody(
            _ raw: String,
            mimeType: String?,
            limit: Int,
            bodyKey: String,
            truncKey: String,
            skipKey: String,
            into out: inout [String: Any]
        ) {
            if raw.utf8.contains(0) {
                out[skipKey] = "binary"
                return
            }
            if raw.utf8.count > MCPNetworkLog.maxBodyFetchContentLength {
                out[skipKey] = "too_large"
                return
            }
            let trimmedLower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if MCPNetworkLog.isXMLMIME(mimeType) || trimmedLower.hasPrefix("<?xml") {
                out[skipKey] = "xml"
                return
            }
            let redacted = MCPNetworkLog.redactBody(raw, mimeType: mimeType)
            let (text, truncated) = MCPNetworkLog.truncateJSONBytes(redacted, maxBytes: limit)
            out[bodyKey] = text
            if truncated { out[truncKey] = true }
        }
    }

    public private(set) var isCapturing = false
    private var entries: [Entry] = []
    private var nextID = 1
    private var dropped = 0
    private var requestIDToEntryID: [String: Int] = [:]
    private var totalPostDataBytes = 0

    public init() {}

    public var nextSequence: Int { nextID - 1 }

    /// Marks network capture active when it wasn't already; returns false if already capturing.
    public mutating func beginCapture() -> Bool {
        guard !isCapturing else { return false }
        isCapturing = true
        return true
    }

    /// Reverts `beginCapture()` when `Network.enable` fails before capture starts.
    public mutating func cancelCapture() {
        isCapturing = false
    }

    /// Ends active network capture and marks buffered entries as navigated so stale bodies aren't fetched.
    public mutating func stopCapture() {
        isCapturing = false
        didNavigate()
    }

    public func hasPending(after seq: Int) -> Bool {
        for entry in entries.reversed() {
            if entry.id <= seq { break }
            if entry.state == .pending { return true }
        }
        return false
    }

    public func hasEvents(after seq: Int) -> Bool {
        guard let last = entries.last else { return false }
        return last.id > seq
    }

    public func writes(after seq: Int, limit: Int = 20) -> [[String: Any]] {
        writes(after: seq, limit: limit, includeID: isCapturing)
    }

    public func writes(after seq: Int, limit: Int = 20, includeID: Bool) -> [[String: Any]] {
        var result: [[String: Any]] = []
        for entry in entries where entry.id > seq && entry.isWrite {
            result.append(Self.describeListEntry(entry, includeID: includeID))
            if result.count >= limit { break }
        }
        return result
    }

    public mutating func recordEvent(
        method: String,
        params: [String: Any],
        extraVisibleRequestHeaders: Set<String> = [],
        extraVisibleResponseHeaders: Set<String> = [],
        now: Date = Date()
    ) {
        recordEvent(
            method: method,
            params: params,
            capturing: isCapturing,
            extraVisibleRequestHeaders: extraVisibleRequestHeaders,
            extraVisibleResponseHeaders: extraVisibleResponseHeaders,
            now: now
        )
    }

    public mutating func recordEvent(
        method: String,
        params: [String: Any],
        capturing: Bool,
        extraVisibleRequestHeaders: Set<String> = [],
        extraVisibleResponseHeaders: Set<String> = [],
        now: Date = Date()
    ) {
        guard let requestID = Self.nonEmpty(params["requestId"]) else { return }
        switch method {
        case "Network.requestWillBeSent":
            recordRequestWillBeSent(requestID: requestID, params: params, capturing: capturing, extraVisibleHeaders: extraVisibleRequestHeaders)
        case "Network.requestWillBeSentExtraInfo":
            recordRequestExtraInfo(requestID: requestID, params: params, extraVisibleHeaders: extraVisibleRequestHeaders)
        case "Network.responseReceived":
            recordResponseReceived(requestID: requestID, params: params, extraVisibleHeaders: extraVisibleResponseHeaders, now: now)
        case "Network.responseReceivedExtraInfo":
            recordResponseExtraInfo(requestID: requestID, params: params, extraVisibleHeaders: extraVisibleResponseHeaders)
        case "Network.loadingFinished":
            recordLoadingFinished(requestID: requestID, params: params, now: now)
        case "Network.loadingFailed":
            recordLoadingFailed(requestID: requestID, params: params, now: now)
        default:
            break
        }
    }

    public mutating func didNavigate(currentLoaderID: String? = nil) {
        for i in entries.indices {
            if let currentLoaderID, entries[i].loaderID == currentLoaderID { continue }
            entries[i].requestBodyAvailable = false
            entries[i].responseBodyAvailable = false
            if entries[i].unavailableReason == nil || entries[i].unavailableReason == .unavailable {
                entries[i].unavailableReason = .navigated
            }
        }
    }

    public mutating func clearAll() {
        entries.removeAll()
        requestIDToEntryID.removeAll()
        totalPostDataBytes = 0
        dropped = 0
    }

    public mutating func list(
        writesOnly: Bool,
        failedOnly: Bool = false,
        resourceTypes: [String]? = nil,
        urlFilter: String? = nil,
        clear: Bool,
        note: String?
    ) -> [String: Any] {
        // Snapshot dropped before clearAll() zeroes it so callers still see how many requests were lost.
        let droppedCount = dropped
        let wantedTypes: Set<String>? = resourceTypes.map { list in
            Set(list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        }
        // Match against the stored, redacted entry.url so urlFilter can never probe stripped secrets.
        let needle: String? = urlFilter.flatMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed.lowercased()
        }
        let matching = entries.filter { entry in
            (!writesOnly || entry.isWrite)
                && (!failedOnly || entry.isFailed)
                && (wantedTypes.map { $0.contains(entry.type.lowercased()) } ?? true)
                && (needle.map { entry.url.lowercased().contains($0) } ?? true)
        }
        var shown = matching.suffix(Self.listLimit).map { Self.describeListEntry($0, includeID: true) }

        func makePayload() -> [String: Any] {
            var p: [String: Any] = [
                "requests": shown,
                "count": matching.count,
                "contentTrust": "untrusted",
            ]
            if matching.count > shown.count { p["truncated"] = "Showing the last \(shown.count)." }
            if droppedCount > 0 { p["dropped"] = droppedCount }
            if let note, !note.isEmpty { p["note"] = note }
            return p
        }

        // Enforce 195,000-byte JSON budget before clearAll() empties the buffer.
        var payload = makePayload()
        while !shown.isEmpty && Self.jsonBytes(payload) > Self.listPayloadByteLimit {
            shown.removeFirst()
            payload = makePayload()
        }
        if clear { clearAll() }
        return payload
    }

    /// The response of an agent's window that page_wait event=response waits for, the earliest to arrive, as page_network
    /// lists it. A request that failed counts, one the page cancelled doesn't: a search box cancels the request of
    /// every letter but the last. `match` sees the redacted URL, so it can't probe for a secret in it.
    public func firstResponse(in window: MCPEventWait.Window, match: String?) -> (id: Int, entry: [String: Any])? {
        let seen = window.excluded(.response)
        return entries.compactMap { entry -> (at: Date, entry: Entry)? in
            guard let at = entry.settledAt, at.isAtOrAfter(window.since), entry.state != .canceled, !seen.contains(entry.id),
                  MCPEventWait.matches(entry.url, match) else { return nil }
            return (at, entry)
        }.min { ($0.at, $0.entry.id) < ($1.at, $1.entry.id) }
            .map { ($0.entry.id, Self.describeListEntry($0.entry, includeID: true)) }
    }

    public func detailPlan(id: Int) -> DetailLookup {
        if let idx = index(forEntryID: id) {
            return .found(DetailPlan(entry: entries[idx]))
        }
        if id >= 1 && id < nextID {
            let state = entries.first.map { "oldest available is \($0.id)" } ?? "the buffer is empty"
            return .missing("Network request \(id) is no longer in the buffer (\(state)). Call page_network without id to list current requests.")
        }
        let tail = nextID == 1
            ? ". No network requests have been recorded yet."
            : " (latest recorded id is \(nextID - 1)). Call page_network without id to list current requests."
        return .missing("No network request with id \(id)\(tail)")
    }

    // MARK: - Private ingestion & indexing

    private func index(forEntryID id: Int) -> Int? {
        guard let firstID = entries.first?.id else { return nil }
        let idx = id - firstID
        guard idx >= 0 && idx < entries.count else { return nil }
        return idx
    }

    private func index(forRequestID requestID: String) -> Int? {
        guard let entryID = requestIDToEntryID[requestID] else { return nil }
        return index(forEntryID: entryID)
    }

    private mutating func recordRequestWillBeSent(
        requestID: String,
        params: [String: Any],
        capturing: Bool,
        extraVisibleHeaders: Set<String> = []
    ) {
        guard let request = params["request"] as? [String: Any] else { return }
        let rawURL = request["url"] as? String ?? ""
        let (scrubbedURL, urlTrunc) = Self.truncateJSONBytes(MCPRedaction.url(rawURL), maxBytes: Self.urlByteLimit)
        let reqMethod = (request["method"] as? String ?? "GET").uppercased()
        let resourceType = Self.nonEmpty(params["type"]) ?? "Other"

        if let idx = index(forRequestID: requestID), let redirect = params["redirectResponse"] as? [String: Any] {
            let hopStatus = Self.intValue(redirect["status"]) ?? 0
            if hopStatus > 0 { entries[idx].statuses.append(hopStatus) }
            let fromURL = entries[idx].url
            let fromMethod = entries[idx].currentMethod
            let hop = RedirectHop(
                url: fromURL,
                toURL: scrubbedURL,
                method: fromMethod,
                toMethod: reqMethod != fromMethod ? reqMethod : nil,
                status: hopStatus
            )
            entries[idx].redirects.append(hop)
            entries[idx].url = scrubbedURL
            entries[idx].urlTruncated = entries[idx].urlTruncated || urlTrunc
            entries[idx].currentMethod = reqMethod
            entries[idx].type = resourceType
            return
        }

        let rawReqHeaders = request["headers"] as? [String: Any] ?? [:]
        let (reqHeaders, reqHeadersTrunc) = Self.sanitizeHeaders(rawReqHeaders, extraVisibleNames: extraVisibleHeaders)
        let reqContentType = Self.extractHeaderMIME(rawReqHeaders)
        let reqContentLength = Self.extractContentLength(rawReqHeaders)
        let hasPostFlag = Self.boolValue(request["hasPostData"]) == true
        let extractedPost = Self.extractInlinePostData(from: request)

        var inlinePost: String?
        var inlineBinary = extractedPost.isBinary
        var storedBytes = 0
        if capturing && !inlineBinary, let text = extractedPost.text {
            let bytes = text.utf8.count
            if bytes <= Self.requestBodyLimit && totalPostDataBytes + bytes <= Self.totalPostDataCap {
                inlinePost = text
                storedBytes = bytes
                totalPostDataBytes += bytes
            }
        }
        if inlinePost?.utf8.contains(0) == true {
            if storedBytes > 0 { totalPostDataBytes = max(0, totalPostDataBytes - storedBytes) }
            inlinePost = nil
            storedBytes = 0
            inlineBinary = true
        }

        let entryID = nextID
        nextID += 1
        let entry = Entry(
            id: entryID,
            requestID: requestID,
            loaderID: Self.nonEmpty(params["loaderId"]),
            method: reqMethod,
            currentMethod: reqMethod,
            url: scrubbedURL,
            urlTruncated: urlTrunc,
            initialType: resourceType,
            type: resourceType,
            statuses: [],
            redirects: [],
            state: .pending,
            finished: false,
            error: nil,
            errorTruncated: false,
            mimeType: nil,
            protocolName: nil,
            fromCache: false,
            fromServiceWorker: false,
            encodedDataLength: nil,
            startTimestamp: Self.doubleValue(params["timestamp"]),
            responseTimestamp: nil,
            endTimestamp: nil,
            timing: nil,
            initiator: Self.parseInitiator(params["initiator"] as? [String: Any]),
            requestHeaders: reqHeaders,
            requestHeadersTruncated: reqHeadersTrunc,
            responseHeaders: [:],
            responseHeadersTruncated: false,
            requestContentType: reqContentType,
            requestContentLength: reqContentLength,
            responseContentType: nil,
            responseContentLength: nil,
            hasPostDataFlag: hasPostFlag || inlinePost != nil || inlineBinary,
            inlinePostData: inlinePost,
            inlinePostDataIsBinary: inlineBinary,
            storedPostDataBytes: storedBytes,
            requestBodyAvailable: capturing,
            responseBodyAvailable: capturing,
            unavailableReason: capturing ? nil : .notCapturing
        )
        entries.append(entry)
        requestIDToEntryID[requestID] = entryID

        if entries.count > Self.bufferLimit {
            let overflow = entries.count - Self.bufferLimit
            for evicted in entries.prefix(overflow) {
                totalPostDataBytes = max(0, totalPostDataBytes - evicted.storedPostDataBytes)
                if requestIDToEntryID[evicted.requestID] == evicted.id {
                    requestIDToEntryID.removeValue(forKey: evicted.requestID)
                }
            }
            entries.removeFirst(overflow)
            dropped += overflow
        }
    }

    private mutating func recordRequestExtraInfo(
        requestID: String,
        params: [String: Any],
        extraVisibleHeaders: Set<String>
    ) {
        guard let idx = index(forRequestID: requestID),
              let rawHeaders = params["headers"] as? [String: Any] else { return }
        let filtered = rawHeaders.filter { !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(":") }
        guard !filtered.isEmpty else { return }
        if entries[idx].requestContentType == nil {
            entries[idx].requestContentType = Self.extractHeaderMIME(filtered)
        }
        if entries[idx].requestContentLength == nil {
            entries[idx].requestContentLength = Self.extractContentLength(filtered)
        }
        let (extra, extraTrunc) = Self.sanitizeHeaders(filtered, extraVisibleNames: extraVisibleHeaders)
        var merged = entries[idx].requestHeaders
        var truncated = entries[idx].requestHeadersTruncated || extraTrunc
        for key in extra.keys.sorted() {
            if merged[key] == nil && merged.count >= Self.maxHeadersPerSide {
                truncated = true
                continue
            }
            var candidate = merged
            candidate[key] = extra[key]
            if Self.jsonBytes(candidate) > Self.maxHeadersBytesPerSide {
                truncated = true
                continue
            }
            merged = candidate
        }
        entries[idx].requestHeaders = merged
        entries[idx].requestHeadersTruncated = truncated
    }

    private mutating func recordResponseReceived(
        requestID: String,
        params: [String: Any],
        extraVisibleHeaders: Set<String> = [],
        now: Date
    ) {
        guard let idx = index(forRequestID: requestID),
              let response = params["response"] as? [String: Any] else { return }
        let status = Self.intValue(response["status"]) ?? 0
        entries[idx].statuses.append(status)
        entries[idx].state = .answered
        if let mime = Self.nonEmpty(response["mimeType"]) {
            entries[idx].mimeType = mime
            if mime.lowercased() == "text/event-stream" { entries[idx].settledAt = now }
        }
        if let proto = Self.nonEmpty(response["protocol"]) {
            entries[idx].protocolName = proto
        }
        if Self.boolValue(response["fromDiskCache"]) == true || Self.boolValue(response["fromPrefetchCache"]) == true {
            entries[idx].fromCache = true
        }
        if Self.boolValue(response["fromServiceWorker"]) == true {
            entries[idx].fromServiceWorker = true
        }
        if let encoded = Self.intValue(response["encodedDataLength"]), encoded >= 0 {
            entries[idx].encodedDataLength = encoded
        }
        let rawRespHeaders = response["headers"] as? [String: Any] ?? [:]
        let (respHeaders, respTrunc) = Self.sanitizeHeaders(rawRespHeaders, extraVisibleNames: extraVisibleHeaders)
        entries[idx].responseHeaders = respHeaders
        entries[idx].responseHeadersTruncated = respTrunc
        entries[idx].responseContentType = Self.extractHeaderMIME(rawRespHeaders) ?? entries[idx].mimeType?.lowercased()
        entries[idx].responseContentLength = Self.extractContentLength(rawRespHeaders)

        let respTS = Self.doubleValue(params["timestamp"])
        entries[idx].responseTimestamp = respTS
        var t = entries[idx].timing ?? Timing()
        if let timingDict = response["timing"] as? [String: Any] {
            if let hdrStart = Self.doubleValue(timingDict["receiveHeadersStart"]), hdrStart >= 0 {
                t.ttfbMs = Int(hdrStart.rounded())
            } else if let hdrEnd = Self.doubleValue(timingDict["receiveHeadersEnd"]), hdrEnd >= 0 {
                t.ttfbMs = Int(hdrEnd.rounded())
            }
        }
        if t.ttfbMs == nil, let start = entries[idx].startTimestamp, let respTS, respTS >= start {
            t.ttfbMs = Int(((respTS - start) * 1000).rounded())
        }
        if t.ttfbMs != nil || t.durationMs != nil { entries[idx].timing = t }
    }

    private mutating func recordResponseExtraInfo(
        requestID: String,
        params: [String: Any],
        extraVisibleHeaders: Set<String>
    ) {
        guard let idx = index(forRequestID: requestID),
              let rawHeaders = params["headers"] as? [String: Any] else { return }
        let filtered = rawHeaders.filter { !$0.key.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(":") }
        guard !filtered.isEmpty else { return }
        let (extra, extraTrunc) = Self.sanitizeHeaders(filtered, extraVisibleNames: extraVisibleHeaders)
        var merged = entries[idx].responseHeaders
        var truncated = entries[idx].responseHeadersTruncated || extraTrunc
        for key in extra.keys.sorted() {
            if merged[key] != nil { continue }
            if merged.count >= Self.maxHeadersPerSide {
                truncated = true
                continue
            }
            var candidate = merged
            candidate[key] = extra[key]
            if Self.jsonBytes(candidate) > Self.maxHeadersBytesPerSide {
                truncated = true
                continue
            }
            merged = candidate
        }
        entries[idx].responseHeaders = merged
        entries[idx].responseHeadersTruncated = truncated
    }

    private mutating func recordLoadingFinished(requestID: String, params: [String: Any], now: Date) {
        guard let idx = index(forRequestID: requestID) else { return }
        if entries[idx].settledAt == nil { entries[idx].settledAt = now }
        entries[idx].finished = true
        if entries[idx].state == .pending { entries[idx].state = .answered }
        if let encoded = Self.intValue(params["encodedDataLength"]), encoded >= 0 {
            entries[idx].encodedDataLength = encoded
        }
        if let endTS = Self.doubleValue(params["timestamp"]) {
            entries[idx].endTimestamp = endTS
            if let start = entries[idx].startTimestamp, endTS >= start {
                var t = entries[idx].timing ?? Timing()
                t.durationMs = Int(((endTS - start) * 1000).rounded())
                entries[idx].timing = t
            }
        }
    }

    private mutating func recordLoadingFailed(requestID: String, params: [String: Any], now: Date) {
        guard let idx = index(forRequestID: requestID) else { return }
        if entries[idx].settledAt == nil { entries[idx].settledAt = now }
        entries[idx].finished = true
        entries[idx].state = Self.boolValue(params["canceled"]) == true ? .canceled : .failed
        let rawErr = params["errorText"] as? String ?? ""
        if !rawErr.isEmpty {
            let (errText, errTrunc) = Self.truncateJSONBytes(rawErr, maxBytes: Self.errorByteLimit)
            entries[idx].error = errText
            entries[idx].errorTruncated = errTrunc
        }
        if let endTS = Self.doubleValue(params["timestamp"]) {
            entries[idx].endTimestamp = endTS
            if let start = entries[idx].startTimestamp, endTS >= start {
                var t = entries[idx].timing ?? Timing()
                t.durationMs = Int(((endTS - start) * 1000).rounded())
                entries[idx].timing = t
            }
        }
    }

    private static func describeListEntry(_ entry: Entry, includeID: Bool) -> [String: Any] {
        var out: [String: Any] = [
            "method": entry.method,
            "url": entry.url,
            "type": entry.type,
        ]
        if includeID { out["id"] = entry.id }
        if !entry.statuses.isEmpty {
            out["status"] = entry.statuses.map(String.init).joined(separator: " → ")
        }
        if entry.state != .answered {
            out["state"] = entry.state.rawValue
        }
        if let error = entry.error, !error.isEmpty {
            out["error"] = error
        }
        if includeID && entry.hasMore {
            out["hasMore"] = true
        }
        return out
    }

    // MARK: - Header Allowlist & URL Redaction

    /// Explicit safe HTTP/CORS/caching/content/rate-limit/tracing/htmx headers (lowercased).
    /// Sensitive and non-allowlisted headers preserve their lowercase name with value "…".
    private static let safeHeaders: Set<String> = [
        // Standard request/response HTTP headers
        "accept", "accept-charset", "accept-encoding", "accept-language", "accept-ranges",
        "age", "allow", "alt-svc",
        "cache-control", "clear-site-data", "connection",
        "content-disposition", "content-encoding", "content-language", "content-length",
        "content-location", "content-range", "content-security-policy",
        "content-security-policy-report-only", "content-type",
        "cross-origin-embedder-policy", "cross-origin-opener-policy", "cross-origin-resource-policy",
        "date", "dnt", "etag", "expect", "expires",
        "host", "if-match", "if-modified-since", "if-none-match", "if-range", "if-unmodified-since",
        "keep-alive", "last-modified", "link", "location", "max-forwards", "nel", "origin",
        "permissions-policy", "pragma", "priority", "range", "referer", "referrer-policy",
        "report-to", "retry-after", "save-data",
        "sec-ch-ua", "sec-ch-ua-mobile", "sec-ch-ua-platform",
        "sec-fetch-dest", "sec-fetch-mode", "sec-fetch-site", "sec-fetch-user",
        "sec-gpc", "sec-purpose", "server", "server-timing", "strict-transport-security",
        "te", "timing-allow-origin", "trailer", "transfer-encoding", "upgrade",
        "upgrade-insecure-requests", "user-agent", "vary", "via", "warning",
        "x-content-type-options", "x-dns-prefetch-control", "x-frame-options",
        "x-http-method-override", "x-permitted-cross-domain-policies", "x-powered-by",
        "x-requested-with", "x-xss-protection",
        // CORS
        "access-control-allow-credentials", "access-control-allow-headers",
        "access-control-allow-methods", "access-control-allow-origin",
        "access-control-expose-headers", "access-control-max-age",
        "access-control-request-headers", "access-control-request-method",
        // Rate limiting
        "ratelimit-limit", "ratelimit-remaining", "ratelimit-reset", "ratelimit-policy",
        "x-ratelimit-limit", "x-ratelimit-remaining", "x-ratelimit-reset",
        "x-rate-limit-limit", "x-rate-limit-remaining", "x-rate-limit-reset",
        // Tracing / Correlation
        "traceparent", "tracestate", "baggage", "b3",
        "x-b3-traceid", "x-b3-spanid", "x-b3-sampled",
        "x-request-id", "x-correlation-id", "cf-ray", "x-amz-cf-id",
        "x-amzn-trace-id", "x-cache", "x-served-by", "x-timer",
        // Explicit safe htmx headers (hx-prompt intentionally excluded)
        "hx-boosted", "hx-current-url", "hx-history-restore-request", "hx-request",
        "hx-target", "hx-trigger", "hx-trigger-name",
        "hx-location", "hx-push-url", "hx-redirect", "hx-refresh",
        "hx-replace-url", "hx-reselect", "hx-reswap", "hx-retarget",
        "hx-trigger-after-settle", "hx-trigger-after-swap",
    ]

    private static let urlBearingHeaders: Set<String> = [
        "location", "referer", "content-location", "link",
        "hx-redirect", "hx-location", "hx-push-url", "hx-replace-url", "hx-current-url",
    ]

    public static func sanitizeHeaders(
        _ raw: [String: Any],
        extraVisibleNames: Set<String> = []
    ) -> (headers: [String: String], truncated: Bool) {
        var normalized: [(name: String, value: String)] = []
        normalized.reserveCapacity(raw.count)
        for (rawKey, rawVal) in raw {
            let lower = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !lower.isEmpty else { continue }
            let strVal: String
            if let s = rawVal as? String { strVal = s }
            else if let n = rawVal as? NSNumber { strVal = n.stringValue }
            else { continue }
            normalized.append((lower, strVal))
        }
        // Collapse case-variant duplicates deterministically by sorted lowercase name.
        var byName: [String: String] = [:]
        for item in normalized.sorted(by: { $0.name < $1.name }) {
            if let existing = byName[item.name] {
                byName[item.name] = existing + ", " + item.value
            } else {
                byName[item.name] = item.value
            }
        }
        let sortedKeys = byName.keys.sorted()
        var out: [String: String] = [:]
        var truncated = false
        for rawName in sortedKeys {
            if out.count >= maxHeadersPerSide {
                truncated = true
                break
            }
            let (name, nameTrunc) = truncateJSONBytes(rawName, maxBytes: maxHeaderNameBytes)
            if nameTrunc { truncated = true }
            let rawValue = byName[rawName]!
            let sanitized: String
            let isExplicitlyVisible = extraVisibleNames.contains(rawName) && !BrowserHeaders.alwaysRedactedHeaders.contains(rawName)
            if safeHeaders.contains(rawName) {
                if rawName == "link" {
                    sanitized = redactLinkHeader(rawValue)
                } else if rawName == "hx-location" {
                    sanitized = redactHXLocationHeader(rawValue)
                } else if rawName.hasPrefix("hx-trigger"),
                          rawValue.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
                    sanitized = redactBody(rawValue, mimeType: "application/json")
                } else if urlBearingHeaders.contains(rawName) {
                    sanitized = redactURLHeaderValue(rawValue)
                } else {
                    sanitized = scrubInlineCredentials(redactEmbeddedURLs(rawValue))
                }
            } else if isExplicitlyVisible {
                sanitized = scrubInlineCredentials(redactEmbeddedURLs(rawValue))
            } else {
                sanitized = "…"
            }
            let (boundedValue, valTrunc) = truncateJSONBytes(sanitized, maxBytes: maxHeaderValueBytes)
            if valTrunc { truncated = true }
            var candidate = out
            candidate[name] = boundedValue
            if jsonBytes(candidate) > maxHeadersBytesPerSide {
                truncated = true
                break
            }
            out = candidate
        }
        return (out, truncated)
    }

    public static func redactURLHeaderValue(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return scrubInlineCredentials(MCPRedaction.url(trimmed))
        }
        if trimmed.hasPrefix("//") {
            let scrubbed = MCPRedaction.url("https:" + trimmed)
            if scrubbed.hasPrefix("https:") {
                return scrubInlineCredentials(String(scrubbed.dropFirst("https:".count)))
            }
            return scrubInlineCredentials(scrubbed)
        }
        if trimmed.hasPrefix("/") {
            let dummy = "https://redaction.invalid"
            let scrubbed = MCPRedaction.url(dummy + trimmed)
            if scrubbed.hasPrefix(dummy) {
                let rel = String(scrubbed.dropFirst(dummy.count))
                return scrubInlineCredentials(rel.isEmpty ? "/" : rel)
            }
            return scrubInlineCredentials(scrubbed)
        }
        if trimmed.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) != nil {
            return scrubInlineCredentials(MCPRedaction.url(trimmed))
        }
        let dummy = "https://redaction.invalid/"
        let scrubbed = MCPRedaction.url(dummy + trimmed)
        if scrubbed.hasPrefix(dummy) {
            return scrubInlineCredentials(String(scrubbed.dropFirst(dummy.count)))
        }
        return scrubInlineCredentials(scrubbed)
    }

    public static func redactLinkHeader(_ raw: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "<([^>]*)>") else {
            return scrubInlineCredentials(raw)
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return scrubInlineCredentials(raw) }
        var out = ""
        var cursor = 0
        for m in matches {
            let fullRange = m.range(at: 0)
            let innerRange = m.range(at: 1)
            if fullRange.location > cursor {
                let prefix = ns.substring(with: NSRange(location: cursor, length: fullRange.location - cursor))
                out += scrubInlineCredentials(prefix)
            }
            let inner = ns.substring(with: innerRange)
            out += "<" + redactURLHeaderValue(inner) + ">"
            cursor = fullRange.location + fullRange.length
        }
        if cursor < ns.length {
            out += scrubInlineCredentials(ns.substring(from: cursor))
        }
        return out
    }

    private static func redactHXLocationHeader(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{") {
            if let data = trimmed.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                var updated = obj
                if let path = updated["path"] as? String {
                    updated["path"] = redactURLHeaderValue(path)
                }
                let sanitizedNestedHeaders = (updated.removeValue(forKey: "headers") as? [String: Any]).map { sanitizeHeaders($0).headers }
                var redacted = redactJSONValue(updated) as? [String: Any] ?? [:]
                if let sanitizedNestedHeaders, !sanitizedNestedHeaders.isEmpty {
                    redacted["headers"] = sanitizedNestedHeaders
                }
                if let outData = try? JSONSerialization.data(withJSONObject: redacted, options: [.sortedKeys, .withoutEscapingSlashes]) {
                    return String(decoding: outData, as: UTF8.self)
                }
            }
            return redactBody(trimmed, mimeType: "application/json")
        }
        return redactURLHeaderValue(trimmed)
    }

    // MARK: - Body Eligibility & Unified Credential Redaction

    /// Why `page_network` won't return request and response bodies, or nil when it may. Redaction goes by field name and
    /// can't know every field that holds something private (a card number, a one-time code), so bodies go to an agent
    /// only when the user lets it run JavaScript in pages, which could read them anyway.
    public static func bodyRefusal(allowsScripts: Bool) -> String? {
        allowsScripts ? nil : "Bodies need Settings ▸ AI ▸ Agents ▸ Let agents run JavaScript in pages, since a body can hold what a page's fields do. Without body, id gives headers, redirects and timing."
    }

    public static func isXMLMIME(_ mimeType: String?) -> Bool {
        guard let raw = mimeType?.split(separator: ";").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return false }
        return raw == "application/xml" || raw == "text/xml" || raw == "image/svg+xml" || raw.hasSuffix("+xml")
    }

    public static func isTextMIME(_ mimeType: String?) -> Bool {
        guard let raw = mimeType?.split(separator: ";").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return false }
        if raw == "text/event-stream" || isXMLMIME(raw) { return false }
        if raw.hasPrefix("text/") { return true }
        if raw == "application/json" || raw == "application/ecmascript"
            || raw == "application/x-www-form-urlencoded" || raw == "application/graphql"
            || raw == "application/x-ndjson" {
            return true
        }
        if raw.hasPrefix("application/") {
            if raw.hasSuffix("+json") || raw.hasSuffix("javascript") {
                return true
            }
        }
        return false
    }

    public static func decodeTextBody(_ body: String, base64Encoded: Bool) -> String? {
        if base64Encoded {
            guard let data = Data(base64Encoded: body), !data.contains(0) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        guard !body.utf8.contains(0) else { return nil }
        return body
    }

    private static let singleSecretTokens: Set<String> = [
        "password", "passwd", "pwd", "pw",
        "secret", "secrets",
        "token", "tokens",
        "jwt", "csrf", "xsrf",
        "otp", "totp", "mfa",
        "pin", "cvv", "cvc", "csc", "cvn", "ssn",
        "credential", "credentials",
        "session", "sessionid", "sid",
        "cookie", "cookies",
        "ticket",
        "apikey", "privatekey", "secretkey", "accesskey", "passkey", "passcode",
        "auth", "authorization",
        "bearer", "oauth", "passphrase",
    ]

    private static let securityKeyPrefixes: Set<String> = [
        "api", "secret", "private", "access", "signing", "encrypt", "encryption",
        "master", "client", "consumer", "app", "auth", "hmac", "ssh", "pgp", "aes",
        "shared", "symmetric", "bearer", "oauth", "pass", "session", "token",
        "credential", "verify", "verification", "recovery", "backup", "license", "licence",
    ]

    private static let securityCodePrefixes: Set<String> = [
        "auth", "oauth", "otp", "totp", "mfa", "pin", "pass", "verify", "verification",
        "access", "recovery", "backup", "secret", "security", "reset", "invite",
        "activation", "confirmation", "twofactor", "2fa", "sms",
    ]

    private static let securitySigPrefixes: Set<String> = [
        "hmac", "auth", "oauth", "webhook", "x", "jwt", "jws", "api", "request", "req",
        "rsa", "ecdsa", "ed25519", "sha256", "sha1", "md5", "crypto", "s3", "aws",
        "stripe", "github", "slack", "twilio",
    ]

    public static func splitIdentifierTokens(_ key: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        let scalars = Array(key.unicodeScalars)
        for i in scalars.indices {
            let s = scalars[i]
            let isLetter = CharacterSet.letters.contains(s)
            let isDigit = CharacterSet.decimalDigits.contains(s)
            guard isLetter || isDigit else {
                if !current.isEmpty { tokens.append(current.lowercased()); current = "" }
                continue
            }
            let isUpper = CharacterSet.uppercaseLetters.contains(s)
            if !current.isEmpty, isUpper {
                let prev = scalars[i - 1]
                let prevLowerOrDigit = CharacterSet.lowercaseLetters.contains(prev) || CharacterSet.decimalDigits.contains(prev)
                let nextIsLower = (i + 1 < scalars.count) && CharacterSet.lowercaseLetters.contains(scalars[i + 1])
                let prevUpper = CharacterSet.uppercaseLetters.contains(prev)
                if prevLowerOrDigit || (prevUpper && nextIsLower) {
                    tokens.append(current.lowercased())
                    current = ""
                }
            }
            current.unicodeScalars.append(s)
        }
        if !current.isEmpty { tokens.append(current.lowercased()) }
        return tokens
    }

    public static func isSecretKey(_ key: String) -> Bool {
        let tokens = splitIdentifierTokens(key)
        guard !tokens.isEmpty else { return false }
        if tokens.contains(where: { singleSecretTokens.contains($0) }) { return true }
        if tokens.contains("key"), tokens.contains(where: { securityKeyPrefixes.contains($0) }) { return true }
        if tokens.contains("code"), tokens.contains(where: { securityCodePrefixes.contains($0) }) { return true }
        if tokens.contains(where: { $0 == "sig" || $0 == "signature" }),
           tokens.contains(where: { securitySigPrefixes.contains($0) }) { return true }
        return false
    }

    public static func redactBody(_ text: String, mimeType: String?) -> String {
        guard !text.isEmpty else { return text }
        let mime = mimeType?.split(separator: ";").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        var result: String
        var alreadyProcessedCleanJSON = false
        if mime == "application/x-ndjson" {
            let lines = text.components(separatedBy: "\n")
            result = lines.map { line -> String in
                let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !t.isEmpty else { return line }
                let (redacted, isClean) = redactJSONText(line)
                return isClean ? redacted : scrubInlineCredentials(redactEmbeddedURLs(redacted))
            }.joined(separator: "\n")
            alreadyProcessedCleanJSON = true
        } else if mime == "application/json" || mime.hasSuffix("+json") || mime == "application/graphql"
            || (mime.isEmpty && (trimmed.hasPrefix("{") || trimmed.hasPrefix("["))) {
            (result, alreadyProcessedCleanJSON) = redactJSONText(text)
            if !alreadyProcessedCleanJSON && (mime == "application/graphql" || mime.isEmpty) {
                result = redactKeyValueText(redactEmbeddedURLs(result))
            }
        } else if mime == "application/x-www-form-urlencoded" {
            result = redactFormURLEncoded(text)
        } else if mime == "text/html" || mime == "application/xhtml+xml" || mime == "application/xml" || mime == "text/xml" || mime.hasSuffix("+xml") || mime == "image/svg+xml" || (mime.isEmpty && trimmed.hasPrefix("<")) {
            result = redactHTMLTokens(text)
            result = redactXMLElements(result)
            result = redactJSONRegexFallback(result)
            result = redactEmbeddedURLs(result)
            result = redactKeyValueText(result)
        } else {
            // text/plain, JavaScript, etc.
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
                (result, alreadyProcessedCleanJSON) = redactJSONText(text)
                if !alreadyProcessedCleanJSON {
                    result = redactKeyValueText(redactEmbeddedURLs(result))
                }
            } else {
                var working = redactJSONRegexFallback(text)
                working = redactEmbeddedURLs(working)
                result = redactKeyValueText(working)
            }
        }

        if !alreadyProcessedCleanJSON {
            result = redactEmbeddedURLs(result)
            result = scrubInlineCredentials(result)
        }
        return result
    }

    private static func redactJSONText(_ text: String) -> (String, Bool) {
        if let data = text.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data),
           parsed is [String: Any] || parsed is [Any] {
            let redacted = redactJSONValue(parsed)
            if let encoded = try? JSONSerialization.data(withJSONObject: redacted, options: [.sortedKeys, .withoutEscapingSlashes]) {
                return (String(decoding: encoded, as: UTF8.self), true)
            }
        }
        return (redactJSONRegexFallback(text), false)
    }

    private static func redactJSONValue(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict {
                if isSecretKey(k) {
                    out[k] = "…"
                } else {
                    out[k] = redactJSONValue(v)
                }
            }
            return out
        }
        if let arr = value as? [Any] {
            return arr.map(redactJSONValue)
        }
        if let s = value as? String {
            return scrubInlineCredentials(redactEmbeddedURLs(s))
        }
        return value
    }

    private static let jsonKVRegex = try? NSRegularExpression(
        pattern: #""((?:[^"\\]|\\.)*)"\s*:\s*(true|false|null|-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|"(?:[^"\\]|\\.)*(?:"|$)|[\{\[])"#
    )

    private static func jsonBalancedContainerEnd(in ns: NSString, from openIndex: Int) -> Int {
        var depth = 0
        var inString = false
        var escaped = false
        var i = openIndex
        while i < ns.length {
            let ch = ns.character(at: i)
            if inString {
                if escaped {
                    escaped = false
                } else if ch == 0x5C { // '\'
                    escaped = true
                } else if ch == 0x22 { // '"'
                    inString = false
                }
            } else {
                if ch == 0x22 { // '"'
                    inString = true
                } else if ch == 0x7B || ch == 0x5B { // '{' or '['
                    depth += 1
                } else if ch == 0x7D || ch == 0x5D { // '}' or ']'
                    depth -= 1
                    if depth <= 0 {
                        return i + 1
                    }
                }
            }
            i += 1
        }
        return ns.length
    }

    private static func redactJSONRegexFallback(_ text: String) -> String {
        guard let regex = jsonKVRegex else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var out = ""
        var cursor = 0
        for m in matches {
            let keyRange = m.range(at: 1)
            let valRange = m.range(at: 2)
            if valRange.location < cursor { continue }
            let key = ns.substring(with: keyRange)
            guard isSecretKey(key) else { continue }
            let valStart = valRange.location
            let firstChar = ns.character(at: valStart)
            let valEnd: Int
            if firstChar == 0x7B || firstChar == 0x5B {
                valEnd = jsonBalancedContainerEnd(in: ns, from: valStart)
            } else {
                valEnd = valRange.location + valRange.length
            }
            if valStart > cursor {
                out += ns.substring(with: NSRange(location: cursor, length: valStart - cursor))
            }
            out += "\"…\""
            cursor = valEnd
        }
        if cursor == 0 { return text }
        if cursor < ns.length { out += ns.substring(from: cursor) }
        return out
    }

    private static func redactFormURLEncoded(_ text: String) -> String {
        text.split(separator: "&", omittingEmptySubsequences: false).map { rawPair -> String in
            let pair = String(rawPair)
            guard let eq = pair.firstIndex(of: "=") else { return pair }
            let rawKey = String(pair[..<eq])
            let rawVal = String(pair[pair.index(after: eq)...])
            let decodedKey = rawKey.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? rawKey
            if isSecretKey(decodedKey) {
                return rawKey + "=…"
            }
            let decodedVal = rawVal.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? rawVal
            let scrubbed = scrubInlineCredentials(redactEmbeddedURLs(decodedVal))
            if scrubbed != decodedVal {
                return rawKey + "=" + scrubbed
            }
            return pair
        }.joined(separator: "&")
    }

    private static let htmlMetaRegex = try? NSRegularExpression(pattern: #"<meta\b[^>]*>"#, options: [.caseInsensitive])
    private static let htmlInputRegex = try? NSRegularExpression(pattern: #"<input\b[^>]*>"#, options: [.caseInsensitive])

    private static func redactHTMLTokens(_ text: String) -> String {
        var working = text
        if let metaRegex = htmlMetaRegex {
            working = replaceMatches(in: working, regex: metaRegex) { tag in
                let name = htmlAttribute("name", in: tag) ?? htmlAttribute("property", in: tag)
                guard let name, isSecretKey(name) else { return tag }
                return replaceHTMLAttribute("content", with: "…", in: tag)
            }
        }
        if let inputRegex = htmlInputRegex {
            working = replaceMatches(in: working, regex: inputRegex) { tag in
                let type = htmlAttribute("type", in: tag)?.lowercased()
                let name = htmlAttribute("name", in: tag)
                let id = htmlAttribute("id", in: tag)
                let secret = type == "hidden" || type == "password"
                    || name.map(isSecretKey) == true || id.map(isSecretKey) == true
                guard secret else { return tag }
                return replaceHTMLAttribute("value", with: "…", in: tag)
            }
        }
        return working
    }

    private static let xmlSecretElementRegex = try? NSRegularExpression(
        pattern: #"<([A-Za-z_][A-Za-z0-9_.:-]*)(\s+(?:[^>"']|"[^"]*"|'[^']*')*)?>((?:<!\[CDATA\[[\s\S]*?\]\]>|<!--[\s\S]*?-->|[^<])+)(?:</\1\s*>|$)"#
    )
    private static let xmlSecretWrapperValueRegex = try? NSRegularExpression(
        pattern: #"<([A-Za-z_][A-Za-z0-9_.:-]*)(\s+(?:[^>"']|"[^"]*"|'[^']*')*)?>\s*<(value|val|text|data)(\s[^>]*)?>((?:<!\[CDATA\[[\s\S]*?\]\]>|[^<])+)</\3\s*>\s*</\1\s*>"#,
        options: [.caseInsensitive]
    )
    private static let xmlTagWithAttrsRegex = try? NSRegularExpression(
        pattern: #"<[A-Za-z_][A-Za-z0-9_.:-]*\s+(?:[^>"']|"[^"]*"|'[^']*')+>"#
    )
    private static let xmlQuotedAttrRegex = try? NSRegularExpression(
        pattern: #"(\s)([A-Za-z_][A-Za-z0-9_.:-]*)(\s*=\s*)("([^"]*)"|'([^']*)')"#
    )

    private static func xmlLocalName(_ qualified: String) -> String {
        if let colon = qualified.lastIndex(of: ":") {
            return String(qualified[qualified.index(after: colon)...])
        }
        return qualified
    }

    private static func applyXMLValueRedaction(_ text: String, regex: NSRegularExpression?, tagGroup: Int, valueGroup: Int) -> String {
        guard let regex else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var out = ""
        var cursor = 0
        for m in matches {
            let tagName = ns.substring(with: m.range(at: tagGroup))
            let valRange = m.range(at: valueGroup)
            guard valRange.location >= cursor, isSecretKey(xmlLocalName(tagName)) else { continue }
            let inner = ns.substring(with: valRange).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !inner.isEmpty, inner != "…" else { continue }
            if valRange.location > cursor {
                out += ns.substring(with: NSRange(location: cursor, length: valRange.location - cursor))
            }
            out += "…"
            cursor = valRange.location + valRange.length
        }
        if cursor == 0 { return text }
        if cursor < ns.length { out += ns.substring(from: cursor) }
        return out
    }

    private static func redactXMLElements(_ text: String) -> String {
        var working = applyXMLValueRedaction(text, regex: xmlSecretElementRegex, tagGroup: 1, valueGroup: 3)
        working = applyXMLValueRedaction(working, regex: xmlSecretWrapperValueRegex, tagGroup: 1, valueGroup: 5)
        if let tagRegex = xmlTagWithAttrsRegex, let attrRegex = xmlQuotedAttrRegex {
            working = replaceMatches(in: working, regex: tagRegex) { tag in
                let ns = tag as NSString
                let matches = attrRegex.matches(in: tag, range: NSRange(location: 0, length: ns.length))
                guard !matches.isEmpty else { return tag }
                var out = ""
                var cursor = 0
                for m in matches {
                    let attrName = ns.substring(with: m.range(at: 2))
                    let lower = attrName.lowercased()
                    guard lower != "xmlns", !lower.hasPrefix("xmlns:"),
                          isSecretKey(xmlLocalName(attrName)) else { continue }
                    let valRange = m.range(at: 4)
                    let valStr = ns.substring(with: valRange)
                    let quote = valStr.hasPrefix("'") ? "'" : "\""
                    if valRange.location > cursor {
                        out += ns.substring(with: NSRange(location: cursor, length: valRange.location - cursor))
                    }
                    out += "\(quote)…\(quote)"
                    cursor = valRange.location + valRange.length
                }
                if cursor == 0 { return tag }
                if cursor < ns.length { out += ns.substring(from: cursor) }
                return out
            }
        }
        return working
    }

    private static func htmlAttribute(_ attr: String, in tag: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: attr)
        let pattern = #"(?:^|\s)"# + escaped + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>"']+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = tag as NSString
        guard let m = regex.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return nil }
        for idx in 1...3 {
            let r = m.range(at: idx)
            if r.location != NSNotFound { return ns.substring(with: r) }
        }
        return nil
    }

    private static func replaceHTMLAttribute(_ attr: String, with replacement: String, in tag: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: attr)
        let pattern = #"((?:^|\s)"# + escaped + #"\s*=\s*)(?:"[^"]*"|'[^']*'|[^\s>"']+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return tag }
        let ns = tag as NSString
        guard let m = regex.firstMatch(in: tag, range: NSRange(location: 0, length: ns.length)) else { return tag }
        let prefix = ns.substring(with: m.range(at: 1))
        let full = m.range(at: 0)
        return ns.replacingCharacters(in: full, with: prefix + "\"\(replacement)\"")
    }

    private static let keyValueLineRegex = try? NSRegularExpression(
        pattern: #"(?m)(?:^|(?<=[\s,;&?({\[]))([A-Za-z_][A-Za-z0-9_.\-]{0,63})(\s*[:=]\s*)("[^"]*"|'[^']*'|[^\r\n,;&"']+?(?=\s+[A-Za-z_][A-Za-z0-9_.\-]{0,63}\s*[:=]|[,;&\r\n]|$))"#
    )

    private static func redactKeyValueText(_ text: String) -> String {
        guard let regex = keyValueLineRegex else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var out = ""
        var cursor = 0
        for m in matches {
            let keyRange = m.range(at: 1)
            let sepRange = m.range(at: 2)
            var valRange = m.range(at: 3)
            let key = ns.substring(with: keyRange)
            guard isSecretKey(key) else { continue }
            var val = ns.substring(with: valRange)
            if keyRange.location > 0 {
                let prevChar = ns.substring(with: NSRange(location: keyRange.location - 1, length: 1))
                if (prevChar == "&" || prevChar == "?"),
                   !val.hasPrefix("\""), !val.hasPrefix("'"),
                   let ws = val.rangeOfCharacter(from: .whitespacesAndNewlines) {
                    let prefixLen = (String(val[..<ws.lowerBound]) as NSString).length
                    guard prefixLen > 0 else { continue }
                    valRange = NSRange(location: valRange.location, length: prefixLen)
                    val = ns.substring(with: valRange)
                }
            }
            let quoted = (val.hasPrefix("\"") && val.hasSuffix("\"")) ? "\"…\""
                : (val.hasPrefix("'") && val.hasSuffix("'")) ? "'…'" : "…"
            if valRange.location > cursor {
                out += ns.substring(with: NSRange(location: cursor, length: valRange.location - cursor))
            }
            _ = sepRange
            out += quoted
            cursor = valRange.location + valRange.length
        }
        if cursor == 0 { return text }
        if cursor < ns.length { out += ns.substring(from: cursor) }
        return out
    }

    private static let embeddedURLRegex = try? NSRegularExpression(pattern: #"https?://[^\s"'<>`]+"#)

    public static func redactEmbeddedURLs(_ text: String) -> String {
        guard let regex = embeddedURLRegex else { return text }
        return replaceMatches(in: text, regex: regex) { raw in
            var candidate = raw
            var suffix = ""
            while let last = candidate.last {
                if last == "." || last == "," || last == ";" {
                    suffix.insert(last, at: suffix.startIndex)
                    candidate.removeLast()
                } else if last == ")" && candidate.count(where: { $0 == ")" }) > candidate.count(where: { $0 == "(" }) {
                    suffix.insert(last, at: suffix.startIndex)
                    candidate.removeLast()
                } else {
                    break
                }
            }
            return MCPRedaction.url(candidate) + suffix
        }
    }

    private static let authSchemeRegex = try? NSRegularExpression(
        pattern: #"\b(Bearer|Basic|Digest|OAuth)\s+([A-Za-z0-9\-._~+/=]+)"#,
        options: [.caseInsensitive]
    )
    private static let jwtRegex = try? NSRegularExpression(
        pattern: #"\beyJ[A-Za-z0-9_-]{2,}\.eyJ[A-Za-z0-9_-]{2,}\.[A-Za-z0-9_-]*"#
    )

    public static func scrubInlineCredentials(_ text: String) -> String {
        var working = text
        if let authRegex = authSchemeRegex {
            let ns = working as NSString
            let matches = authRegex.matches(in: working, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                var out = ""
                var cursor = 0
                for m in matches {
                    let schemeRange = m.range(at: 1)
                    let fullRange = m.range(at: 0)
                    if fullRange.location > cursor {
                        out += ns.substring(with: NSRange(location: cursor, length: fullRange.location - cursor))
                    }
                    out += ns.substring(with: schemeRange) + " …"
                    cursor = fullRange.location + fullRange.length
                }
                if cursor < ns.length { out += ns.substring(from: cursor) }
                working = out
            }
        }
        if let jwtRegex {
            working = replaceMatches(in: working, regex: jwtRegex) { _ in "…" }
        }
        return working
    }

    private static func replaceMatches(in text: String, regex: NSRegularExpression, transform: (String) -> String) -> String {
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var out = ""
        var cursor = 0
        for m in matches {
            let range = m.range(at: 0)
            if range.location > cursor {
                out += ns.substring(with: NSRange(location: cursor, length: range.location - cursor))
            }
            out += transform(ns.substring(with: range))
            cursor = range.location + range.length
        }
        if cursor < ns.length { out += ns.substring(from: cursor) }
        return out
    }

    // MARK: - CDP Parsing & JSON Helpers

    private static func extractInlinePostData(from request: [String: Any]) -> (text: String?, isBinary: Bool) {
        if let postData = request["postData"] as? String {
            return postData.utf8.contains(0) ? (nil, true) : (postData, false)
        }
        guard let entries = request["postDataEntries"] as? [[String: Any]], !entries.isEmpty else {
            return (nil, false)
        }
        var combined = Data()
        var exceededLimit = false
        for item in entries {
            guard let b64 = item["bytes"] as? String, let chunk = Data(base64Encoded: b64) else {
                return (nil, false)
            }
            if chunk.contains(0) { return (nil, true) }
            if !exceededLimit {
                if combined.count + chunk.count > requestBodyLimit {
                    exceededLimit = true
                } else {
                    combined.append(chunk)
                }
            }
        }
        if exceededLimit { return (nil, false) }
        guard let text = String(data: combined, encoding: .utf8) else { return (nil, true) }
        return (text, false)
    }

    private static func extractHeaderMIME(_ headers: [String: Any]) -> String? {
        for (k, v) in headers where k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "content-type" {
            guard let s = v as? String else { continue }
            return s.split(separator: ";").first?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        return nil
    }

    private static func extractContentLength(_ headers: [String: Any]) -> Int? {
        for (k, v) in headers where k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "content-length" {
            if let s = v as? String, let n = Int(s.trimmingCharacters(in: .whitespacesAndNewlines)), n >= 0 { return n }
            if let n = intValue(v), n >= 0 { return n }
        }
        return nil
    }

    private static func parseInitiator(_ raw: [String: Any]?) -> Initiator? {
        guard let raw, let type = nonEmpty(raw["type"]) else { return nil }
        let url = nonEmpty(raw["url"]).map { truncateJSONBytes(MCPRedaction.url($0), maxBytes: urlByteLimit).text }
        let line = intValue(raw["lineNumber"]).map { max(1, $0 + 1) }
        let col = intValue(raw["columnNumber"]).map { max(1, $0 + 1) }
        let (stack, stackTrunc) = parseStackTrace(raw["stack"] as? [String: Any])
        return Initiator(type: type, url: url, line: line, column: col, stack: stack, stackTruncated: stackTrunc)
    }

    private static func parseStackTrace(_ raw: [String: Any]?) -> ([StackFrame], Bool) {
        guard var cur = raw else { return ([], false) }
        var frames: [StackFrame] = []
        var pendingAsync: String?
        var isParent = false
        var hops = 0
        while hops < 50 {
            hops += 1
            if isParent, let d = nonEmpty(cur["description"]) {
                pendingAsync = truncateJSONBytes(d, maxBytes: 200).text
            }
            for f in cur["callFrames"] as? [[String: Any]] ?? [] {
                if frames.count >= maxStackFrames { return (frames, true) }
                frames.append(StackFrame(
                    function: nonEmpty(f["functionName"]).map { truncateJSONBytes($0, maxBytes: 200).text },
                    url: nonEmpty(f["url"]).map { truncateJSONBytes(MCPRedaction.url($0), maxBytes: urlByteLimit).text },
                    line: max(1, (intValue(f["lineNumber"]) ?? 0) + 1),
                    column: max(1, (intValue(f["columnNumber"]) ?? 0) + 1),
                    asyncDescription: pendingAsync
                ))
                pendingAsync = nil
            }
            guard let parent = cur["parent"] as? [String: Any] else { return (frames, false) }
            cur = parent
            isParent = true
        }
        return (frames, cur["parent"] != nil)
    }

    private static func jsonScalarBytes(_ scalar: UnicodeScalar) -> Int {
        switch scalar.value {
        case 0x08, 0x09, 0x0A, 0x0C, 0x0D, 0x22, 0x2F, 0x5C: return 2
        case 0x00..<0x20: return 6
        default: return scalar.utf8.count
        }
    }

    public static func truncateJSONBytes(_ text: String, maxBytes: Int) -> (text: String, truncated: Bool) {
        var total = 0
        for s in text.unicodeScalars { total += jsonScalarBytes(s) }
        if total <= maxBytes { return (text, false) }
        let budget = max(0, maxBytes - 3)
        var used = 0
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let step = jsonScalarBytes(scalar)
            if used + step > budget { break }
            scalars.append(scalar)
            used += step
        }
        return (String(scalars) + (maxBytes >= 3 ? "…" : ""), true)
    }

    private static func jsonBytes(_ value: Any) -> Int {
        (try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys])).map { max(0, $0.count - 2) } ?? Int.max
    }

    private static func nonEmpty(_ raw: Any?) -> String? {
        (raw as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func isBool(_ n: NSNumber) -> Bool {
        CFGetTypeID(n) == CFBooleanGetTypeID()
    }

    private static func boolValue(_ raw: Any?) -> Bool? {
        (raw as? NSNumber).flatMap { isBool($0) ? $0.boolValue : nil }
    }

    private static func intValue(_ raw: Any?) -> Int? {
        guard let n = raw as? NSNumber, !isBool(n) else { return nil }
        return Int(exactly: n.doubleValue)
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        guard let n = raw as? NSNumber, !isBool(n), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
}
