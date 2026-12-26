import Foundation
import CoreFoundation

/// Policy governing which MCP tools are callable from inside `browser_repl` and which calls mutate state.
public enum MCPReplPolicy {
    /// Fixed 38-tool allowlist callable from `browser_repl`. Unknown or newly added tools are denied by default.
    public static let allowedTools: Set<String> = [
        // Tabs, Sidebar & Navigation (15)
        "tabs_list", "tabs_search", "tab_open", "tab_show", "tab_close", "tab_move", "tab_update",
        "folder_create", "folder_rename", "folder_delete",
        "page_viewport", "page_navigate", "page_history", "page_wait", "page_dialog",
        // Inspection & Exports (11)
        "page_read", "page_snapshot", "page_screenshot", "page_console", "page_network", "page_styles", "site_notes",
        "page_pdf", "page_download", "download_status", "download_cancel",
        // Input (8)
        "page_click", "page_hover", "page_scroll", "page_type", "page_fill", "page_press", "page_select", "page_drag",
        // Gated (4, still subject to disabledTools / allowsScripts / allowsHistory)
        "page_evaluate", "page_mock", "browser_headers", "history_search",
    ]

    /// Tools explicitly excluded from `browser_repl` (structural conflicts plus local-file upload).
    public static let excludedTools: Set<String> = [
        "browser_repl", "page_batch", "tab_handoff", "page_upload",
    ]

    public static let disabledReason =
        "browser_repl is off. The user can turn on Settings ▸ AI ▸ Agents ▸ Let agents automate multiple browser actions."

    /// Why a subcall from inside `browser_repl` is refused by policy, or nil if allowed.
    public static func problem(subcall tool: String, arguments: [String: Any]) -> String? {
        if tool == "browser_repl" {
            return "browser_repl cannot call itself recursively."
        }
        if tool == "page_batch" {
            return "page_batch is not available inside browser_repl; call individual page tools in JavaScript instead."
        }
        if !allowedTools.contains(tool) {
            return "\(tool) is not available inside browser_repl."
        }
        return nil
    }

    /// Whether executing `tool` with `arguments` may mutate browser, tab, page, or buffer state.
    public static func isMutating(tool: String, arguments: [String: Any]) -> Bool {
        if !MCPProtocol.readTools.contains(tool) {
            return true
        }
        if (tool == "page_network" || tool == "page_console") && isTrueBoolean(arguments["clear"]) {
            return true
        }
        if tool == "page_screenshot" && isTrueBoolean(arguments["saveToFile"]) {
            return true
        }
        return false
    }

    /// Whether `tool` is unconditionally read-only across all argument combinations.
    public static func isAlwaysReadOnly(tool: String) -> Bool {
        MCPProtocol.readTools.contains(tool)
            && tool != "page_screenshot"
            && tool != "page_network"
            && tool != "page_console"
    }

    fileprivate static func isTrueBoolean(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber else { return false }
        return CFGetTypeID(number) == CFBooleanGetTypeID() && number.boolValue
    }
}

/// Hard resource, payload, and concurrency limits for `browser_repl`.
public enum MCPReplLimits {
    public static let maxCodeBytes = 65_536
    public static let maxArgsBytes = 65_536
    public static let maxStateBytes = 262_144
    public static let maxPayloadDepth = 32
    public static let maxIPCFrameDepth = 40

    public static let minTimeoutMs = 1_000
    public static let defaultTimeoutMs = 30_000
    public static let maxTimeoutMs = 120_000
    public static let responseTimeoutHeadroomSeconds: Double = 10

    public static let maxCallsPerRun = 200
    public static let maxConcurrentSubcallsPerRun = 4
    public static let maxConcurrentSleepsPerRun = 8
    public static let maxSleepMs = 30_000

    public static let maxActiveRunsPerOwner = 1
    public static let maxGlobalHelpers = 4
    public static let maxGlobalSubcalls = 16
    public static let maxStateOwners = 32

    public static let maxIPCLineBytes = 1_048_576
    public static let maxOutboundQueueBytes = 2_097_152
    /// Kept free in the queue for the short messages that say a call failed.
    static let queueReserveBytes = 65_536

    /// Whether a call's result fits one line to the helper and the queue in front of it.
    static func carriesCallResult(bytes: Int, queued: Int) -> Bool {
        bytes <= maxIPCLineBytes && queued + bytes <= maxOutboundQueueBytes - queueReserveBytes
    }
    public static let maxCumulativeIPCBytes = 8_388_608
    public static let sampledFootprintThresholdBytes: UInt64 = 128 * 1024 * 1024
    public static let watchdogIntervalMs = 100

    public static let maxLogEntries = 100
    public static let maxLogBytes = 16_384
    public static let maxSafetySummaryBytes = 4_096
    public static let maxOverflowResultBytes = 8_192
    public static let maxContentTextBytes = 200_000

    public static let maxRunImages = 8
    public static let maxRunImageBytes = 4 * 1024 * 1024
    public static let maxDisplayedImages = 4
    public static let maxOmittedImageEntries = 16

    /// Worst-case JSON-RPC request ID: 256 UTF-8 bytes of `\u{0001}` which serialize as 1,536 ASCII bytes (`\u0001`).
    public static let worstCaseRequestIDPlaceholder = String(repeating: "\u{0001}", count: 256)

    public static func clampedTimeoutMs(_ requested: Int?) -> Int {
        min(maxTimeoutMs, max(minTimeoutMs, requested ?? defaultTimeoutMs))
    }

    public static func responseTimeout(arguments: [String: Any]) -> Double {
        let requested: Int?
        if let number = arguments["timeoutMs"] as? NSNumber,
           CFGetTypeID(number) != CFBooleanGetTypeID(),
           number.doubleValue.isFinite {
            let clampedDouble = min(Double(maxTimeoutMs), max(Double(minTimeoutMs), number.doubleValue))
            requested = Int(clampedDouble.rounded(.towardZero))
        } else {
            requested = nil
        }
        return Double(clampedTimeoutMs(requested)) / 1000.0 + responseTimeoutHeadroomSeconds
    }
}

/// Strict plain-JSON depth, byte-cap, and MCP envelope validation for `browser_repl`.
public enum MCPReplJSON {
    private enum ValidationFailure {
        case invalidType
        case depthExceeded
    }

    private static func checkJSON(_ value: Any, depth: Int, maxDepth: Int) -> ValidationFailure? {
        if value is NSNull || value is String {
            return nil
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return nil
            }
            return number.doubleValue.isFinite ? nil : .invalidType
        }
        if let dict = value as? [String: Any] {
            let nextDepth = depth + 1
            if nextDepth > maxDepth { return .depthExceeded }
            for item in dict.values {
                if let failure = checkJSON(item, depth: nextDepth, maxDepth: maxDepth) {
                    return failure
                }
            }
            return nil
        }
        if let array = value as? [Any] {
            let nextDepth = depth + 1
            if nextDepth > maxDepth { return .depthExceeded }
            for item in array {
                if let failure = checkJSON(item, depth: nextDepth, maxDepth: maxDepth) {
                    return failure
                }
            }
            return nil
        }
        return .invalidType
    }

    /// Validates business JSON (`args`, `state`, `value`) against finite plain-JSON rules, depth cap, and UTF-8 byte cap.
    /// Returns a human-readable problem description, or `nil` if valid.
    public static func validateBusinessJSON(
        _ value: Any,
        maxDepth: Int = MCPReplLimits.maxPayloadDepth,
        maxBytes: Int,
        requireObject: Bool = false
    ) -> String? {
        if requireObject && !(value is [String: Any]) {
            return "Value must be a JSON object."
        }
        if let failure = checkJSON(value, depth: 0, maxDepth: maxDepth) {
            switch failure {
            case .invalidType:
                return "Value must be plain JSON without NaN, Infinity, or unsupported types."
            case .depthExceeded:
                return "Value exceeds the maximum JSON nesting depth of \(maxDepth)."
            }
        }
        guard let data = encodeJSON(value) else {
            return "Value could not be encoded as JSON."
        }
        if data.count > maxBytes {
            return "Value exceeds the \(maxBytes)-byte JSON size limit."
        }
        return nil
    }

    /// Validates that an already-parsed IPC frame stays within the outer frame depth limit (default 40) and plain-JSON rules.
    public static func validateIPCFrameDepth(_ value: Any, maxDepth: Int = MCPReplLimits.maxIPCFrameDepth) -> Bool {
        checkJSON(value, depth: 0, maxDepth: maxDepth) == nil
    }

    /// Parses one NDJSON IPC line, checking line size, JSON syntax, top-level object, and frame depth <= `maxDepth`.
    public static func parseIPCFrame(_ line: Data, maxDepth: Int = MCPReplLimits.maxIPCFrameDepth) -> [String: Any]? {
        guard !line.isEmpty, line.count <= MCPReplLimits.maxIPCLineBytes else { return nil }
        guard let parsed = try? JSONSerialization.jsonObject(with: line, options: []),
              let dict = parsed as? [String: Any],
              validateIPCFrameDepth(dict, maxDepth: maxDepth) else {
            return nil
        }
        return dict
    }

    /// Safely encodes validated plain JSON (including scalar fragments) with sorted keys.
    public static func encodeJSON(_ value: Any) -> Data? {
        if value is [String: Any] || value is [Any] {
            guard JSONSerialization.isValidJSONObject(value) else { return nil }
            return try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
        }
        let wrapped: [Any] = [value]
        guard JSONSerialization.isValidJSONObject(wrapped),
              let data = try? JSONSerialization.data(withJSONObject: wrapped, options: [.sortedKeys]),
              data.count >= 2 else {
            return nil
        }
        return data.subdata(in: 1..<(data.count - 1))
    }

    /// Checks that an MCP tool `result` fits both the 200,000-byte content text limit and the 1 MiB JSON-RPC envelope
    /// limit under the worst-case 256-byte `\u{0001}` request ID.
    public static func fitsEnvelopeLimits(result: [String: Any]) -> Bool {
        guard checkJSON(result, depth: 0, maxDepth: MCPReplLimits.maxIPCFrameDepth) == nil else {
            return false
        }
        if let content = result["content"] as? [[String: Any]] {
            var totalTextBytes = 0
            for item in content {
                if item["type"] as? String == "text", let text = item["text"] as? String {
                    let bytes = text.utf8.count
                    if bytes > MCPReplLimits.maxContentTextBytes {
                        return false
                    }
                    totalTextBytes += bytes
                    if totalTextBytes > MCPReplLimits.maxContentTextBytes {
                        return false
                    }
                }
            }
        }
        let envelope = MCPProtocol.result(id: MCPReplLimits.worstCaseRequestIDPlaceholder, value: result)
        guard JSONSerialization.isValidJSONObject(envelope),
              let encoded = try? JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys]) else {
            return false
        }
        return encoded.count <= MCPProtocol.messageLimit
    }
}

/// Concurrency admission control for `browser_repl` helpers and subcalls.
/// A helper slot is released ONLY once BOTH the child process is reaped AND all its in-flight subcalls have finished.
public struct MCPReplAdmission: Sendable {
    public private(set) var activeByOwner: [UUID: UUID] = [:]
    public private(set) var activeHelpers: Set<UUID> = []
    public private(set) var inFlightSubcallsByRun: [UUID: Int] = [:]
    private var reapedHelpers: Set<UUID> = []
    private var pendingOwnerReleases: [UUID: UUID] = [:]

    public init() {}

    public var totalInFlightSubcalls: Int {
        inFlightSubcallsByRun.values.reduce(0, +)
    }

    public func activeInvocation(for owner: UUID) -> UUID? {
        activeByOwner[owner]
    }

    public func isHelperReaped(_ invocationID: UUID) -> Bool {
        !activeHelpers.contains(invocationID) || reapedHelpers.contains(invocationID)
    }

    public func isDrained(invocationID: UUID) -> Bool {
        !activeHelpers.contains(invocationID) && (inFlightSubcallsByRun[invocationID] ?? 0) == 0
    }

    public mutating func admitRun(invocationID: UUID, owner: UUID) -> String? {
        if activeByOwner[owner] != nil {
            return "Another browser_repl run is already active in this session. Wait for it to finish before starting another."
        }
        if activeHelpers.count >= MCPReplLimits.maxGlobalHelpers {
            return "Cra already has \(MCPReplLimits.maxGlobalHelpers) browser_repl runs active. Wait for one to finish and try again."
        }
        activeByOwner[owner] = invocationID
        activeHelpers.insert(invocationID)
        return nil
    }

    public mutating func admitSubcall(invocationID: UUID) -> String? {
        guard activeHelpers.contains(invocationID), !reapedHelpers.contains(invocationID) else {
            return "This browser_repl run is no longer active."
        }
        if (inFlightSubcallsByRun[invocationID] ?? 0) >= MCPReplLimits.maxConcurrentSubcallsPerRun {
            return "browser_repl allows at most \(MCPReplLimits.maxConcurrentSubcallsPerRun) concurrent tool calls per run."
        }
        if totalInFlightSubcalls >= MCPReplLimits.maxGlobalSubcalls {
            return "Cra already has \(MCPReplLimits.maxGlobalSubcalls) concurrent browser_repl tool calls running. Retry shortly."
        }
        inFlightSubcallsByRun[invocationID, default: 0] += 1
        return nil
    }

    public mutating func finishSubcall(invocationID: UUID) {
        if let count = inFlightSubcallsByRun[invocationID] {
            if count <= 1 {
                inFlightSubcallsByRun.removeValue(forKey: invocationID)
            } else {
                inFlightSubcallsByRun[invocationID] = count - 1
            }
        }
        if (inFlightSubcallsByRun[invocationID] ?? 0) == 0,
           let owner = pendingOwnerReleases.removeValue(forKey: invocationID),
           activeByOwner[owner] == invocationID {
            activeByOwner.removeValue(forKey: owner)
        }
        reclaimIfDrained(invocationID)
    }

    public mutating func markHelperReaped(invocationID: UUID) {
        guard activeHelpers.contains(invocationID) else { return }
        reapedHelpers.insert(invocationID)
        reclaimIfDrained(invocationID)
    }

    public mutating func releaseOwnerLock(invocationID: UUID, owner: UUID) {
        guard activeByOwner[owner] == invocationID else { return }
        if (inFlightSubcallsByRun[invocationID] ?? 0) == 0 {
            activeByOwner.removeValue(forKey: owner)
            pendingOwnerReleases.removeValue(forKey: invocationID)
        } else {
            pendingOwnerReleases[invocationID] = owner
        }
    }

    private mutating func reclaimIfDrained(_ invocationID: UUID) {
        guard reapedHelpers.contains(invocationID),
              (inFlightSubcallsByRun[invocationID] ?? 0) == 0 else {
            return
        }
        activeHelpers.remove(invocationID)
        reapedHelpers.remove(invocationID)
    }
}

/// In-memory per-owner JSON state store for `browser_repl` with two-level epoch fencing and a 32-owner cap.
public struct MCPReplStateStore: Sendable {
    public private(set) var permissionEpoch: UInt64 = 0
    private var ownerEpochs: [UUID: UInt64] = [:]
    private var states: [UUID: Data] = [:]
    private var reservedOwners: Set<UUID> = []

    public init() {}

    public var liveOwnerCount: Int { states.count }
    public var reservedOwnerCount: Int { reservedOwners.count }
    public var trackedOwnerEpochCount: Int { ownerEpochs.count }

    public func epoch(for owner: UUID) -> (permission: UInt64, owner: UInt64) {
        (permissionEpoch, ownerEpochs[owner] ?? 0)
    }

    private func occupiedSlotCount() -> Int {
        var count = states.count
        for owner in reservedOwners where states[owner] == nil {
            count += 1
        }
        return count
    }

    public func canReserveStateSlot(for owner: UUID) -> Bool {
        states[owner] != nil || reservedOwners.contains(owner) || occupiedSlotCount() < MCPReplLimits.maxStateOwners
    }

    @discardableResult
    public mutating func reserveSlot(for owner: UUID) -> Bool {
        if states[owner] != nil || reservedOwners.contains(owner) {
            reservedOwners.insert(owner)
            return true
        }
        guard occupiedSlotCount() < MCPReplLimits.maxStateOwners else {
            return false
        }
        reservedOwners.insert(owner)
        return true
    }

    public mutating func releaseReservation(for owner: UUID) {
        reservedOwners.remove(owner)
    }

    public func stateData(for owner: UUID) -> Data? {
        states[owner]
    }

    public func stateObject(for owner: UUID) -> [String: Any] {
        guard let data = states[owner],
              let object = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            return [:]
        }
        return object
    }

    @discardableResult
    public mutating func reset(owner: UUID) -> (permission: UInt64, owner: UInt64) {
        states.removeValue(forKey: owner)
        let next = (ownerEpochs[owner] ?? 0) &+ 1
        ownerEpochs[owner] = next
        return (permissionEpoch, next)
    }

    @discardableResult
    public mutating func commit(
        owner: UUID,
        stateData: Data,
        expectedPermissionEpoch: UInt64,
        expectedOwnerEpoch: UInt64
    ) -> Bool {
        guard permissionEpoch == expectedPermissionEpoch,
              (ownerEpochs[owner] ?? 0) == expectedOwnerEpoch,
              stateData.count <= MCPReplLimits.maxStateBytes,
              canReserveStateSlot(for: owner),
              let parsed = try? JSONSerialization.jsonObject(with: stateData, options: []),
              MCPReplJSON.validateBusinessJSON(
                parsed,
                maxDepth: MCPReplLimits.maxPayloadDepth,
                maxBytes: MCPReplLimits.maxStateBytes,
                requireObject: true
              ) == nil else {
            return false
        }
        // An empty state is no state: it keeps no slot from the sessions that do keep something.
        states[owner] = (parsed as? [String: Any])?.isEmpty == true ? nil : stateData
        reservedOwners.remove(owner)
        return true
    }

    public mutating func clearOwner(_ owner: UUID) {
        states.removeValue(forKey: owner)
        reservedOwners.remove(owner)
        ownerEpochs.removeValue(forKey: owner)
    }

    public mutating func revokeAll() {
        permissionEpoch &+= 1
        states.removeAll()
        reservedOwners.removeAll()
        ownerEpochs.removeAll()
    }
}

/// One inline image captured during a single `browser_repl` run and held outside JS/IPC until returned.
public struct MCPReplImageEntry: Equatable, Sendable {
    public let id: String
    public let mimeType: String
    public let data: String

    public var base64Bytes: Int { data.utf8.count }

    public init(id: String, mimeType: String, data: String) {
        self.id = id
        self.mimeType = mimeType
        self.data = data
    }

    public func contentBlock() -> [String: Any] {
        ["type": "image", "mimeType": mimeType, "data": data]
    }

    public func handleDictionary() -> [String: Any] {
        ["imageId": id, "mimeType": mimeType, "base64Bytes": base64Bytes]
    }
}

public enum MCPReplImageStoreError: Error, Equatable, Sendable {
    case invalidImage
    case countLimitExceeded(max: Int)
    case byteLimitExceeded(maxBytes: Int)

    public var code: String {
        switch self {
        case .invalidImage:
            return "invalid_image"
        case .countLimitExceeded, .byteLimitExceeded:
            return "image_limit_exceeded"
        }
    }

    public var message: String {
        switch self {
        case .invalidImage:
            return "Screenshot returned an invalid or empty image payload."
        case .countLimitExceeded(let max):
            return "browser_repl can store at most \(max) inline screenshots per run. Use saveToFile: true for additional captures."
        case .byteLimitExceeded(let maxBytes):
            return "browser_repl exceeded the \(maxBytes)-byte inline screenshot budget for this run. Use saveToFile: true for additional captures."
        }
    }
}

public enum MCPReplOmittedImageReason: String, Equatable, Sendable {
    case unknownHandle = "unknown_handle"
    case limitExceeded = "limit_exceeded"
    case envelopeLimit = "envelope_limit"
}

public struct MCPReplOmittedImage: Equatable, Sendable {
    public let imageId: String
    public let reason: MCPReplOmittedImageReason
    public let message: String

    public init(imageId: String, reason: MCPReplOmittedImageReason, message: String) {
        self.imageId = imageId
        self.reason = reason
        self.message = message
    }

    public func toDictionary() -> [String: Any] {
        ["imageId": imageId, "reason": reason.rawValue, "message": message]
    }
}

public struct MCPReplReturnedImages: Equatable, Sendable {
    public let validEntries: [MCPReplImageEntry]
    public let unknownHandleIDs: [String]

    public init(validEntries: [MCPReplImageEntry] = [], unknownHandleIDs: [String] = []) {
        self.validEntries = validEntries
        self.unknownHandleIDs = unknownHandleIDs
    }
}

public enum MCPReplSubcallOutcome: @unchecked Sendable {
    case success(result: Any)
    case failure(code: String, message: String, setting: String?, result: Any?)
}

/// Run-scoped store holding inline screenshot payloads so raw base64 never crosses REPL IPC or persists in state.
public struct MCPReplImageStore: Sendable {
    private let runToken: String
    private var nextID: Int = 1
    private var entriesByID: [String: MCPReplImageEntry] = [:]
    public private(set) var totalBase64Bytes: Int = 0

    public init(runToken: String? = nil) {
        if let runToken, !runToken.isEmpty {
            self.runToken = runToken
        } else {
            // A per-run token ensures stale handles kept in persistent state never collide with fresh captures.
            self.runToken = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        }
    }

    public var count: Int { entriesByID.count }
    public var isEmpty: Bool { entriesByID.isEmpty }

    public mutating func store(mimeType: String, data: String) -> Result<MCPReplImageEntry, MCPReplImageStoreError> {
        switch storeAll([(mimeType: mimeType, data: data)]) {
        case .success(let entries):
            return .success(entries[0])
        case .failure(let error):
            return .failure(error)
        }
    }

    public mutating func storeAll(_ rawImages: [(mimeType: String, data: String)]) -> Result<[MCPReplImageEntry], MCPReplImageStoreError> {
        guard !rawImages.isEmpty else { return .success([]) }

        var normalized: [(mimeType: String, data: String, bytes: Int)] = []
        normalized.reserveCapacity(rawImages.count)
        for image in rawImages {
            let mime = image.mimeType.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isValidImage(mimeType: mime, data: image.data) else {
                return .failure(.invalidImage)
            }
            normalized.append((mimeType: mime, data: image.data, bytes: image.data.utf8.count))
        }

        if entriesByID.count + normalized.count > MCPReplLimits.maxRunImages {
            return .failure(.countLimitExceeded(max: MCPReplLimits.maxRunImages))
        }

        var batchBytes = 0
        for image in normalized {
            if image.bytes > MCPReplLimits.maxRunImageBytes - totalBase64Bytes - batchBytes {
                return .failure(.byteLimitExceeded(maxBytes: MCPReplLimits.maxRunImageBytes))
            }
            batchBytes += image.bytes
        }

        var created: [MCPReplImageEntry] = []
        created.reserveCapacity(normalized.count)
        for image in normalized {
            let id = "img_\(runToken)_\(nextID)"
            nextID += 1
            let entry = MCPReplImageEntry(id: id, mimeType: image.mimeType, data: image.data)
            entriesByID[id] = entry
            totalBase64Bytes += entry.base64Bytes
            created.append(entry)
        }
        return .success(created)
    }

    public func entry(for id: String) -> MCPReplImageEntry? {
        entriesByID[id]
    }

    public mutating func clear() {
        entriesByID.removeAll(keepingCapacity: false)
        totalBase64Bytes = 0
    }

    /// Walks a script's return value in deterministic order (array index, sorted dictionary keys) to collect image handles.
    public func extractReturnedHandles(from value: Any?) -> MCPReplReturnedImages {
        guard let value else { return MCPReplReturnedImages() }
        var validEntries: [MCPReplImageEntry] = []
        var unknownHandleIDs: [String] = []
        var seenValidIDs: Set<String> = []
        var seenUnknownIDs: Set<String> = []

        func visit(_ current: Any) {
            if let array = current as? [Any] {
                for item in array {
                    visit(item)
                }
                return
            }
            if let dict = current as? [String: Any] {
                if let id = dict["imageId"] as? String, !id.isEmpty {
                    if let entry = entriesByID[id] {
                        if seenValidIDs.insert(id).inserted {
                            validEntries.append(entry)
                        }
                    } else if Self.looksLikeScreenshotHandle(dict, imageId: id) {
                        if seenUnknownIDs.insert(id).inserted {
                            unknownHandleIDs.append(id)
                        }
                    }
                }
                for key in dict.keys.sorted() {
                    if key == "imageId", dict[key] is String { continue }
                    if let child = dict[key] {
                        visit(child)
                    }
                }
            }
        }

        visit(value)
        return MCPReplReturnedImages(validEntries: validEntries, unknownHandleIDs: unknownHandleIDs)
    }

    /// Converts an MCP subcall result into a lightweight REPL payload, storing inline images in `imageStore` and returning handles.
    public static func subcallOutcome(
        from mcpResult: [String: Any],
        imageStore: inout MCPReplImageStore
    ) -> MCPReplSubcallOutcome {
        let content = mcpResult["content"] as? [[String: Any]] ?? []
        let structured = mcpResult["structuredContent"] as? [String: Any]
        let isError = mcpResult["isError"] as? Bool == true

        var texts: [String] = []
        var rawImages: [(mimeType: String, data: String)] = []
        for item in content {
            switch item["type"] as? String {
            case "text":
                if let text = item["text"] as? String { texts.append(text) }
            case "image":
                rawImages.append((
                    mimeType: item["mimeType"] as? String ?? "",
                    data: item["data"] as? String ?? ""
                ))
            default:
                break
            }
        }

        if isError {
            let errObj = structured?["error"] as? [String: Any]
            let code = errObj?["code"] as? String ?? "failed"
            let setting = errObj?["setting"] as? String
            let message = texts.first ?? "Tool call failed."
            return .failure(code: code, message: message, setting: setting, result: structured)
        }

        if rawImages.isEmpty {
            guard !texts.isEmpty else { return .success(result: NSNull()) }
            if texts.count == 1 {
                if let parsed = try? JSONSerialization.jsonObject(with: Data(texts[0].utf8), options: [.fragmentsAllowed]) {
                    return .success(result: parsed)
                }
                return .success(result: texts[0])
            }
            if let parsed = try? JSONSerialization.jsonObject(with: Data(texts[0].utf8), options: []) as? [String: Any] {
                var merged = parsed
                merged["notices"] = Array(texts.dropFirst())
                return .success(result: merged)
            }
            return .success(result: ["text": texts.joined(separator: "\n"), "parts": texts])
        }

        let entries: [MCPReplImageEntry]
        switch imageStore.storeAll(rawImages) {
        case .success(let stored):
            entries = stored
        case .failure(let error):
            return .failure(code: error.code, message: error.message, setting: nil, result: nil)
        }

        var payload: [String: Any] = [:]
        if let firstText = texts.first,
           let parsed = try? JSONSerialization.jsonObject(with: Data(firstText.utf8), options: []) as? [String: Any] {
            payload = parsed
            if texts.count > 1 {
                payload["notices"] = Array(texts.dropFirst())
            }
        } else if !texts.isEmpty {
            payload["text"] = texts.joined(separator: "\n")
        }

        if entries.count == 1 {
            for (key, value) in entries[0].handleDictionary() {
                payload[key] = value
            }
        } else {
            payload["images"] = entries.map { $0.handleDictionary() }
        }
        return .success(result: payload)
    }

    private static func isValidImage(mimeType: String, data: String) -> Bool {
        guard mimeType.lowercased().hasPrefix("image/"),
              mimeType.count > 6,
              !mimeType.unicodeScalars.contains(where: \.properties.isWhitespace) else {
            return false
        }
        return data.unicodeScalars.contains { !$0.properties.isWhitespace }
    }

    private static func looksLikeScreenshotHandle(_ dict: [String: Any], imageId: String) -> Bool {
        if imageId.hasPrefix("img_") {
            return true
        }
        if let mimeType = dict["mimeType"] as? String, mimeType.hasPrefix("image/") {
            return true
        }
        if let number = dict["base64Bytes"] as? NSNumber,
           CFGetTypeID(number) != CFBooleanGetTypeID() {
            let value = number.doubleValue
            if value.isFinite && value.rounded(.towardZero) == value {
                return true
            }
        }
        return dict.count == 1
    }
}

public enum MCPReplSideEffects: String, Equatable, Sendable {
    case none
    case dispatched
    case unknown
}

public struct MCPReplUnknownOutcome: Equatable, Sendable {
    public let tool: String
    public let reason: String

    public init(tool: String, reason: String) {
        self.tool = tool
        self.reason = reason
    }
}

public struct MCPReplBlocker: Equatable, Sendable {
    public let tool: String
    public let kind: String

    public init(tool: String, kind: String) {
        self.tool = tool
        self.kind = kind
    }
}

/// Allowlist-validated identity of a `cra.<tool>` subcall rejection that terminated a `browser_repl` run.
public struct MCPReplSubcallError: Equatable, Sendable {
    public let tool: String
    public let code: MCPError.Code

    public init?(tool: String, code: MCPError.Code) {
        guard MCPReplPolicy.allowedTools.contains(tool) else { return nil }
        self.tool = tool
        self.code = code
    }

    public init?(tool: String, code: String) {
        guard let parsedCode = MCPError.Code(rawValue: code) else { return nil }
        self.init(tool: tool, code: parsedCode)
    }

    /// Decodes a `runtime_error:<tool>:<mcpCode>` wire token back into the normalized
    /// `replError.code` (`"runtime_error"`) plus the allowlist-validated `MCPReplSubcallError`.
    public static func decode(from rawErrorCode: String) -> (replErrorCode: String, subcall: MCPReplSubcallError?) {
        let parts = rawErrorCode.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0] == "runtime_error",
              let subcall = MCPReplSubcallError(tool: String(parts[1]), code: String(parts[2])) else {
            return (rawErrorCode, nil)
        }
        return ("runtime_error", subcall)
    }
}

/// Bounded (<= 4 KiB UTF-8) safety summary emitted with every `browser_repl` result, error, or overflow fallback.
public struct MCPReplSafetySummary: Equatable, Sendable {
    public let calls: Int
    public let browserCalls: Int
    public let completedCalls: Int
    public let failedCalls: Int
    public let mutatingCallsCompleted: Int
    public let sideEffects: MCPReplSideEffects
    public let inFlightTools: [String]
    public let unknownOutcomes: [MCPReplUnknownOutcome]
    public let unknownOutcomesTotal: Int
    public let blockers: [MCPReplBlocker]
    public let blockersTotal: Int
    public let headerWarnings: [String]
    public let headerWarningsTotal: Int
    public let headerOverridesAborted: Bool
    public let unclosedTabs: [String]
    public let unclosedTabsTotal: Int
    public let closedTabs: [String]
    public let closedTabsTotal: Int

    public init(
        calls: Int,
        browserCalls: Int,
        completedCalls: Int,
        failedCalls: Int,
        mutatingCallsCompleted: Int,
        sideEffects: MCPReplSideEffects,
        inFlightTools: [String],
        unknownOutcomes: [MCPReplUnknownOutcome],
        unknownOutcomesTotal: Int,
        blockers: [MCPReplBlocker],
        blockersTotal: Int,
        headerWarnings: [String],
        headerWarningsTotal: Int,
        headerOverridesAborted: Bool,
        unclosedTabs: [String] = [],
        unclosedTabsTotal: Int = 0,
        closedTabs: [String] = [],
        closedTabsTotal: Int = 0
    ) {
        self.calls = calls
        self.browserCalls = browserCalls
        self.completedCalls = completedCalls
        self.failedCalls = failedCalls
        self.mutatingCallsCompleted = mutatingCallsCompleted
        self.sideEffects = sideEffects
        self.inFlightTools = inFlightTools
        self.unknownOutcomes = unknownOutcomes
        self.unknownOutcomesTotal = unknownOutcomesTotal
        self.blockers = blockers
        self.blockersTotal = blockersTotal
        self.headerWarnings = headerWarnings
        self.headerWarningsTotal = headerWarningsTotal
        self.headerOverridesAborted = headerOverridesAborted
        self.unclosedTabs = unclosedTabs
        self.unclosedTabsTotal = unclosedTabsTotal
        self.closedTabs = closedTabs
        self.closedTabsTotal = closedTabsTotal
    }

    public var hasSafetyIssues: Bool {
        unknownOutcomesTotal > 0 || blockersTotal > 0
            || headerWarningsTotal > 0 || headerOverridesAborted
    }

    /// Serializes to a JSON dictionary guaranteed to be <= `MCPReplLimits.maxSafetySummaryBytes` (4,096 UTF-8 bytes).
    public func payload() -> [String: Any] {
        var warnings = headerWarnings
        var unknowns = unknownOutcomes
        var activeBlockers = blockers
        var inFlight = inFlightTools
        var remainingUnclosed = unclosedTabs
        var remainingClosed = closedTabs

        func build() -> [String: Any] {
            var dict: [String: Any] = [
                "calls": calls,
                "browserCalls": browserCalls,
                "completedCalls": completedCalls,
                "failedCalls": failedCalls,
                "mutatingCallsCompleted": mutatingCallsCompleted,
                "sideEffects": sideEffects.rawValue,
                "inFlightTools": inFlight,
                "unknownOutcomes": unknowns.map { ["tool": $0.tool, "reason": $0.reason] },
                "unknownOutcomesTotal": unknownOutcomesTotal,
                "unknownOutcomesTruncated": unknownOutcomesTotal > unknowns.count,
                "blockers": activeBlockers.map { ["tool": $0.tool, "kind": $0.kind] },
                "blockersTotal": blockersTotal,
                "blockersTruncated": blockersTotal > activeBlockers.count,
                "headerWarnings": warnings,
                "headerWarningsTotal": headerWarningsTotal,
                "headerWarningsTruncated": headerWarningsTotal > warnings.count,
                "headerOverridesAborted": headerOverridesAborted,
            ]
            if unclosedTabsTotal > 0 {
                dict["unclosedTabs"] = remainingUnclosed
                dict["unclosedTabsTotal"] = unclosedTabsTotal
                dict["unclosedTabsTruncated"] = unclosedTabsTotal > remainingUnclosed.count
            }
            if closedTabsTotal > 0 {
                dict["closedTabs"] = remainingClosed
                dict["closedTabsTotal"] = closedTabsTotal
                dict["closedTabsTruncated"] = closedTabsTotal > remainingClosed.count
            }
            return dict
        }

        var result = build()
        func byteSize(_ dict: [String: Any]) -> Int {
            (try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]))?.count ?? Int.max
        }
        while byteSize(result) > MCPReplLimits.maxSafetySummaryBytes {
            if !remainingClosed.isEmpty {
                remainingClosed.removeLast()
            } else if !warnings.isEmpty {
                warnings.removeLast()
            } else if !unknowns.isEmpty {
                unknowns.removeLast()
            } else if !activeBlockers.isEmpty {
                activeBlockers.removeLast()
            } else if !remainingUnclosed.isEmpty {
                remainingUnclosed.removeLast()
            } else if !inFlight.isEmpty {
                inFlight.removeLast()
            } else {
                break
            }
            result = build()
        }
        return result
    }

    /// Concise plain-text notice of tabs opened during this run that remain open, attached on failure or overflow.
    public func plainTextUnclosedTabsNotice() -> String? {
        guard unclosedTabsTotal > 0 else { return nil }
        let shown = Array(unclosedTabs.prefix(4))
        let extra = unclosedTabsTotal - shown.count
        let detail: String
        if shown.isEmpty {
            detail = "\(unclosedTabsTotal) tab(s)"
        } else if extra > 0 {
            detail = "\(shown.joined(separator: ", ")) (+\(extra) more)"
        } else {
            detail = shown.joined(separator: ", ")
        }
        let heading = unclosedTabsTotal == 1 ? "Unclosed tab opened by this run" : "Unclosed tabs opened by this run"
        return MCPReplLedger.truncateUTF8("\(heading): \(detail).", maxBytes: 512)
    }

    /// Concise plain-text safety notice for `MCPProtocol.attachingNotice`, or `nil` when no safety issues occurred.
    public func plainTextNotice() -> String? {
        guard hasSafetyIssues else { return nil }
        var parts: [String] = []
        if headerOverridesAborted {
            parts.append("browser_headers overrides were aborted by the user")
        }
        if unknownOutcomesTotal > 0 {
            let names = unknownOutcomes.prefix(4).map { "\($0.tool)(\($0.reason))" }.joined(separator: ", ")
            parts.append("\(unknownOutcomesTotal) call(s) had unknown outcome\(names.isEmpty ? "" : " [\(names)]")")
        }
        if blockersTotal > 0 {
            let names = blockers.prefix(4).map { "\($0.tool):\($0.kind)" }.joined(separator: ", ")
            parts.append("\(blockersTotal) blocker(s) encountered\(names.isEmpty ? "" : " [\(names)]")")
        }
        if headerWarningsTotal > 0 {
            let first = headerWarnings.first.map { MCPReplLedger.truncateUTF8($0, maxBytes: 180) } ?? ""
            if headerWarningsTotal == 1 && !first.isEmpty {
                parts.append("header warning: \(first)")
            } else {
                parts.append("\(headerWarningsTotal) header warning(s)\(first.isEmpty ? "" : " (first: \(first))")")
            }
        }
        let joined = "Safety notice (sideEffects=\(sideEffects.rawValue)): " + parts.joined(separator: "; ") + "."
        return MCPReplLedger.truncateUTF8(joined, maxBytes: 1_024)
    }
}

/// Append-only per-invocation ledger recording calls, side effects, blockers, and header notices.
public struct MCPReplLedger: Sendable {
    private struct ActiveCall: Sendable {
        let id: Int
        let tool: String
        let mutating: Bool
    }

    public static let maxInFlightTools = 8
    public static let maxUnknownOutcomes = 8
    public static let maxBlockers = 8
    public static let maxHeaderWarnings = 4
    public static let maxHeaderWarningLength = 240
    public static let maxNotices = 16
    public static let maxReportedTabs = 8

    public private(set) var calls: Int = 0
    public private(set) var browserCalls: Int = 0
    public private(set) var completedCalls: Int = 0
    public private(set) var failedCalls: Int = 0
    public private(set) var mutatingCallsCompleted: Int = 0
    public private(set) var mutatingCallsDispatched: Int = 0

    private var activeCalls: [ActiveCall] = []
    private var openedTabIDs: [String] = []
    private var closedTabIDs: [String] = []
    private var closedTabSet: Set<String> = []
    public private(set) var unknownOutcomes: [MCPReplUnknownOutcome] = []
    public private(set) var unknownOutcomesTotal: Int = 0
    public private(set) var blockers: [MCPReplBlocker] = []
    public private(set) var blockersTotal: Int = 0
    public private(set) var headerWarnings: [String] = []
    public private(set) var headerWarningsTotal: Int = 0
    public private(set) var headerOverridesAborted: Bool = false
    public private(set) var notices: [String] = []

    public init() {}

    public var inFlightTools: [String] {
        Array(activeCalls.prefix(Self.maxInFlightTools).map(\.tool))
    }

    public var sideEffects: MCPReplSideEffects {
        if unknownOutcomesTotal > 0 || activeCalls.contains(where: \.mutating) {
            return .unknown
        }
        if mutatingCallsDispatched > 0 {
            return .dispatched
        }
        return .none
    }

    public mutating func recordSleep() {
        calls += 1
    }

    public mutating func recordCallStart(id: Int, tool: String, arguments: [String: Any]) {
        calls += 1
        browserCalls += 1
        let mutating = MCPReplPolicy.isMutating(tool: tool, arguments: arguments)
        if mutating {
            mutatingCallsDispatched += 1
        }
        activeCalls.append(ActiveCall(id: id, tool: Self.sanitizeToken(tool, maxBytes: 64), mutating: mutating))
    }

    public mutating func recordCallFinish(id: Int, succeeded: Bool) {
        guard let index = activeCalls.firstIndex(where: { $0.id == id }) else { return }
        let call = activeCalls.remove(at: index)
        if succeeded {
            completedCalls += 1
            if call.mutating {
                mutatingCallsCompleted += 1
            }
        } else {
            failedCalls += 1
        }
    }

    public mutating func recordCallUnknown(id: Int, reason: String) {
        if let index = activeCalls.firstIndex(where: { $0.id == id }) {
            let call = activeCalls.remove(at: index)
            recordUnknownOutcome(tool: call.tool, reason: reason)
        }
    }

    /// What a call's answer says about it. One that fails because the run ended (`runIsAlive` false) stays in flight, and
    /// `markInFlightUnknown` counts it as unknown: it may have reached the page before it gave up.
    public mutating func recordCallResult(id: Int, tool: String, arguments: [String: Any], result: [String: Any], runIsAlive: Bool) {
        guard result["isError"] as? Bool == true else {
            recordCallFinish(id: id, succeeded: true)
            if tool == "tab_open", let openedID = Self.extractOpenedTabID(from: result) {
                recordTabOpened(openedID)
            } else if tool == "tab_close", let closedID = arguments["tabId"] as? String {
                recordTabClosed(closedID)
            }
            return
        }
        let structured = result["structuredContent"] as? [String: Any]
        let input = (structured?["input"] as? [String: Any])?["status"] as? String
        let code = (structured?["error"] as? [String: Any])?["code"] as? String
        if input == "unknown" {
            recordCallUnknown(id: id, reason: "input_unknown")
        } else if code == "timed_out" && MCPReplPolicy.isMutating(tool: tool, arguments: arguments) {
            recordCallUnknown(id: id, reason: "timed_out")
        } else if runIsAlive || input != nil {
            recordCallFinish(id: id, succeeded: false)
        }
    }

    public mutating func markInFlightUnknown(reason: String) {
        guard !activeCalls.isEmpty else { return }
        let normalizedReason = MCPReplSubcallError.decode(from: reason).replErrorCode
        let remaining = activeCalls
        activeCalls.removeAll()
        for call in remaining {
            recordUnknownOutcome(tool: call.tool, reason: normalizedReason)
        }
    }

    public mutating func recordUnknownOutcome(tool: String, reason: String) {
        unknownOutcomesTotal += 1
        if unknownOutcomes.count < Self.maxUnknownOutcomes {
            unknownOutcomes.append(MCPReplUnknownOutcome(
                tool: Self.sanitizeToken(tool, maxBytes: 64),
                reason: Self.sanitizeToken(reason, maxBytes: 64)
            ))
        }
    }

    public mutating func recordBlocker(tool: String, kind: String) {
        blockersTotal += 1
        if blockers.count < Self.maxBlockers {
            blockers.append(MCPReplBlocker(
                tool: Self.sanitizeToken(tool, maxBytes: 64),
                kind: Self.sanitizeToken(kind, maxBytes: 64)
            ))
        }
    }

    public mutating func recordHeaderWarning(_ warning: String) {
        let trimmed = warning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let bounded = Self.truncateCharsAndUTF8(trimmed, maxChars: Self.maxHeaderWarningLength, maxBytes: Self.maxHeaderWarningLength)
        headerWarningsTotal += 1
        if headerWarnings.count < Self.maxHeaderWarnings {
            headerWarnings.append(bounded)
        }
    }

    public mutating func markHeaderOverridesAborted() {
        headerOverridesAborted = true
    }

    public mutating func recordTabOpened(_ rawID: String) {
        guard let id = UUID(uuidString: rawID)?.uuidString else { return }
        if !openedTabIDs.contains(id) {
            openedTabIDs.append(id)
        }
    }

    public mutating func recordTabClosed(_ rawID: String) {
        guard let id = UUID(uuidString: rawID)?.uuidString else { return }
        if closedTabSet.insert(id).inserted {
            closedTabIDs.append(id)
        }
    }

    private static func extractOpenedTabID(from result: [String: Any]) -> String? {
        guard let content = result["content"] as? [[String: Any]] else { return nil }
        for block in content {
            guard block["type"] as? String == "text",
                  let text = block["text"] as? String,
                  let obj = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
                  let rawID = obj["tabId"] as? String,
                  let uuid = UUID(uuidString: rawID) else { continue }
            return uuid.uuidString
        }
        return nil
    }

    public mutating func recordNotice(_ notice: String) {
        let trimmed = notice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let bounded = Self.truncateUTF8(trimmed, maxBytes: 512)
        if !notices.contains(bounded), notices.count < Self.maxNotices {
            notices.append(bounded)
        }
    }

    public func safetySummary(isTabOpen: ((String) -> Bool)? = nil) -> MCPReplSafetySummary {
        let liveUnclosed = openedTabIDs.filter { id in
            guard !closedTabSet.contains(id) else { return false }
            return isTabOpen?(id) ?? true
        }
        return MCPReplSafetySummary(
            calls: calls,
            browserCalls: browserCalls,
            completedCalls: completedCalls,
            failedCalls: failedCalls,
            mutatingCallsCompleted: mutatingCallsCompleted,
            sideEffects: sideEffects,
            inFlightTools: inFlightTools,
            unknownOutcomes: unknownOutcomes,
            unknownOutcomesTotal: unknownOutcomesTotal,
            blockers: blockers,
            blockersTotal: blockersTotal,
            headerWarnings: headerWarnings,
            headerWarningsTotal: headerWarningsTotal,
            headerOverridesAborted: headerOverridesAborted,
            unclosedTabs: Array(liveUnclosed.prefix(Self.maxReportedTabs)),
            unclosedTabsTotal: liveUnclosed.count,
            closedTabs: Array(closedTabIDs.prefix(Self.maxReportedTabs)),
            closedTabsTotal: closedTabIDs.count
        )
    }

    public func safetySummaryPayload(isTabOpen: ((String) -> Bool)? = nil) -> [String: Any] {
        safetySummary(isTabOpen: isTabOpen).payload()
    }

    public func plainTextSafetyNotice() -> String? {
        safetySummary().plainTextNotice()
    }

    /// Builds an `isError: true` overflow fallback result strictly <= 8 KiB while preserving the safety summary.
    public static func buildOverflowResult(
        summary: MCPReplSafetySummary,
        notices: [String] = [],
        message: String = "browser_repl output exceeded the MCP response size limit. Return a smaller summary from JavaScript.",
        breakdown: MCPReplOverflowBreakdown? = nil
    ) -> [String: Any] {
        let summaryDict = summary.payload()
        var resultNotices = notices.map { truncateUTF8($0, maxBytes: 300) }
        if let safetyNotice = summary.plainTextNotice(), !resultNotices.contains(safetyNotice) {
            resultNotices.append(safetyNotice)
        }
        let unclosedNotice = summary.plainTextUnclosedTabsNotice()
        if let unclosedNotice, !resultNotices.contains(unclosedNotice) {
            resultNotices.append(unclosedNotice)
        }
        let primaryText: String
        if let breakdown {
            let fullDetail = breakdown.plainTextSummary(maxBytes: 380)
            if message.isEmpty {
                primaryText = truncateUTF8(fullDetail, maxBytes: 512)
            } else if message.utf8.count + fullDetail.utf8.count + 3 <= 512 {
                primaryText = "\(message) (\(fullDetail))"
            } else {
                let compactDetail = breakdown.plainTextSummary(maxBytes: 280)
                let messageBudget = max(0, 512 - compactDetail.utf8.count - 3)
                let shortMessage = truncateUTF8(message, maxBytes: messageBudget)
                primaryText = truncateUTF8("\(shortMessage) (\(compactDetail))", maxBytes: 512)
            }
        } else {
            primaryText = truncateUTF8(message, maxBytes: 512)
        }

        func assemble(_ includedNotices: [String], includeBreakdown: Bool, maxTopKeys: Int) -> [String: Any] {
            var content: [[String: Any]] = [["type": "text", "text": primaryText]]
            if let safetyNotice = summary.plainTextNotice() {
                content.append(["type": "text", "text": safetyNotice])
            }
            if let unclosedNotice {
                content.append(["type": "text", "text": unclosedNotice])
            }
            var structured: [String: Any] = [
                "contentTrust": "untrusted",
                "error": MCPError.payload(code: .failed),
                "overflow": true,
                "repl": summaryDict,
            ]
            if includeBreakdown, let breakdown {
                structured["breakdown"] = breakdown.payload(maxTopKeys: maxTopKeys)
            }
            if !includedNotices.isEmpty {
                structured["notices"] = includedNotices
            }
            return [
                "content": content,
                "isError": true,
                "structuredContent": structured,
            ]
        }

        var includeBreakdown = breakdown != nil
        var maxTopKeys = breakdown?.topValueKeys.count ?? 0
        var candidate = assemble(resultNotices, includeBreakdown: includeBreakdown, maxTopKeys: maxTopKeys)
        while !fitsOverflowLimit(candidate) {
            if !resultNotices.isEmpty {
                resultNotices.removeLast()
            } else if maxTopKeys > 0 {
                maxTopKeys -= 1
            } else if includeBreakdown {
                includeBreakdown = false
            } else {
                break
            }
            candidate = assemble(resultNotices, includeBreakdown: includeBreakdown, maxTopKeys: maxTopKeys)
        }
        if !fitsOverflowLimit(candidate) {
            candidate = [
                "content": [["type": "text", "text": primaryText]],
                "isError": true,
                "structuredContent": [
                    "contentTrust": "untrusted",
                    "error": MCPError.payload(code: .failed),
                    "overflow": true,
                    "repl": summaryDict,
                ],
            ]
        }
        return candidate
    }

    public static func attachReplNotices(
        summary: MCPReplSafetySummary,
        ledgerNotices: [String],
        includeUnclosedTabsNotice: Bool = false,
        to baseResult: [String: Any]
    ) -> [String: Any] {
        var result = baseResult
        var attached: Set<String> = []
        if let safetyNotice = summary.plainTextNotice(), attached.insert(safetyNotice).inserted {
            result = MCPProtocol.attachingNotice(safetyNotice, to: result)
        }
        if includeUnclosedTabsNotice,
           let unclosedNotice = summary.plainTextUnclosedTabsNotice(),
           attached.insert(unclosedNotice).inserted {
            result = MCPProtocol.attachingNotice(unclosedNotice, to: result)
        }
        for notice in ledgerNotices where attached.insert(notice).inserted {
            result = MCPProtocol.attachingNotice(notice, to: result)
        }
        return result
    }

    /// Assembles a successful `browser_repl` MCP result, attaching returned image handles that fit within envelope limits.
    public static func buildSuccessResult(
        hasValue: Bool,
        value: Any?,
        logs: [[String: Any]],
        logsTruncated: Bool,
        summary: MCPReplSafetySummary,
        ledgerNotices: [String],
        imageStore: MCPReplImageStore = MCPReplImageStore()
    ) -> (result: [String: Any], overflowed: Bool) {
        let summaryPayload = summary.payload()
        let returned = hasValue ? imageStore.extractReturnedHandles(from: value) : MCPReplReturnedImages()
        let candidates = Array(returned.validEntries.prefix(MCPReplLimits.maxDisplayedImages))
        let overLimit = Array(returned.validEntries.dropFirst(MCPReplLimits.maxDisplayedImages))

        var omitted: [MCPReplOmittedImage] = []
        for id in returned.unknownHandleIDs {
            omitted.append(MCPReplOmittedImage(
                imageId: id,
                reason: .unknownHandle,
                message: "Omitted \(id): screenshot handle is not from this browser_repl run (handles expire when a run finishes and cannot be reused from state or fabricated)."
            ))
        }
        for entry in overLimit {
            omitted.append(MCPReplOmittedImage(
                imageId: entry.id,
                reason: .limitExceeded,
                message: "Omitted \(entry.id): at most \(MCPReplLimits.maxDisplayedImages) images can be returned per browser_repl run."
            ))
        }

        func assemble(included: [MCPReplImageEntry], omitted: [MCPReplOmittedImage], countOnly: Bool = false) -> [String: Any]? {
            var body: [String: Any] = [
                "ok": true,
                "contentTrust": "untrusted",
                "summary": summaryPayload,
            ]
            if hasValue {
                body["value"] = value ?? NSNull()
            }
            if !logs.isEmpty {
                body["logs"] = logs
            }
            if logsTruncated {
                body["logsTruncated"] = true
            }
            if countOnly {
                body["omittedImagesTotal"] = omitted.count
            } else if !omitted.isEmpty {
                let capped = Array(omitted.prefix(MCPReplLimits.maxOmittedImageEntries))
                body["omittedImages"] = capped.map { $0.toDictionary() }
                if omitted.count > capped.count {
                    body["omittedImagesTotal"] = omitted.count
                }
            }

            guard JSONSerialization.isValidJSONObject(body),
                  let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]) else {
                return nil
            }
            let text = String(decoding: data, as: UTF8.self)
            guard text.utf8.count <= MCPReplLimits.maxContentTextBytes else {
                return nil
            }

            var content: [[String: Any]] = [["type": "text", "text": text]]
            for entry in included {
                content.append(entry.contentBlock())
            }
            var result: [String: Any] = [
                "content": content,
                "isError": false,
                "structuredContent": [
                    "contentTrust": "untrusted",
                    "repl": summaryPayload,
                ],
            ]
            // Attach notices after image blocks so trailing text notices stay at the tail for `cra --json`.
            result = attachReplNotices(summary: summary, ledgerNotices: ledgerNotices, to: result)
            guard MCPReplJSON.fitsEnvelopeLimits(result: result) else {
                return nil
            }
            return result
        }

        guard let baseResult = assemble(included: [], omitted: []) else {
            let breakdown = MCPReplOverflowBreakdown.measure(hasValue: hasValue, value: value, logs: logs)
            return (buildOverflowResult(summary: summary, notices: ledgerNotices, breakdown: breakdown), true)
        }
        if candidates.isEmpty && omitted.isEmpty {
            return (baseResult, false)
        }

        var included: [MCPReplImageEntry] = []
        var lastGoodResult: [String: Any]?
        var omittedCountAtLastGood = -1
        for candidate in candidates {
            if let assembled = assemble(included: included + [candidate], omitted: omitted) {
                included.append(candidate)
                lastGoodResult = assembled
                omittedCountAtLastGood = omitted.count
            } else {
                omitted.append(MCPReplOmittedImage(
                    imageId: candidate.id,
                    reason: .envelopeLimit,
                    message: "Omitted \(candidate.id): adding this image would exceed the 1 MiB MCP response limit. Use saveToFile: true or return fewer images."
                ))
            }
        }

        // Re-verify after all omission entries are added; dropping the last image restores envelope headroom if needed.
        var finalResult: [String: Any]? = (omitted.count == omittedCountAtLastGood)
            ? lastGoodResult
            : assemble(included: included, omitted: omitted)
        while finalResult == nil && !included.isEmpty {
            let dropped = included.removeLast()
            omitted.append(MCPReplOmittedImage(
                imageId: dropped.id,
                reason: .envelopeLimit,
                message: "Omitted \(dropped.id): adding this image would exceed the 1 MiB MCP response limit. Use saveToFile: true or return fewer images."
            ))
            finalResult = assemble(included: included, omitted: omitted)
        }

        // The answer fits without its images, so notes about them never replace it: only their number, or nothing.
        return (finalResult ?? assemble(included: [], omitted: omitted, countOnly: true) ?? baseResult, false)
    }

    /// Assembles a failed `browser_repl` MCP result with `structuredContent.repl`, falling back to a bounded overflow result if oversized.
    public static func buildFailureResult(
        mcpCode: MCPError.Code,
        replErrorCode: String,
        message: String,
        logs: [[String: Any]],
        logsTruncated: Bool,
        summary: MCPReplSafetySummary,
        ledgerNotices: [String]
    ) -> [String: Any] {
        let summaryPayload = summary.payload()
        let displayMessage: String
        if let trailingLogs = formatTrailingFailureLogs(logs, maxBytes: 2_048) {
            displayMessage = message + "\n\nLogs before failure:\n" + trailingLogs
        } else {
            displayMessage = message
        }
        let decoded = MCPReplSubcallError.decode(from: replErrorCode)
        var result = MCPError.content(displayMessage, code: mcpCode)
        var structured = (result["structuredContent"] as? [String: Any]) ?? [:]
        structured["contentTrust"] = "untrusted"
        structured["repl"] = summaryPayload
        var replError: [String: Any] = ["code": decoded.replErrorCode, "message": message]
        if let subcall = decoded.subcall {
            replError["subcall"] = ["tool": subcall.tool, "code": subcall.code.rawValue]
        }
        structured["replError"] = replError
        if !logs.isEmpty {
            structured["logs"] = logs
        }
        if logsTruncated {
            structured["logsTruncated"] = true
        }
        result["structuredContent"] = structured

        result = attachReplNotices(summary: summary, ledgerNotices: ledgerNotices, includeUnclosedTabsNotice: true, to: result)
        guard MCPReplJSON.fitsEnvelopeLimits(result: result) else {
            let breakdown = MCPReplOverflowBreakdown.measure(hasValue: false, value: nil, logs: logs)
            return buildOverflowResult(summary: summary, notices: ledgerNotices, message: message, breakdown: breakdown)
        }
        return result
    }

    private static func formatTrailingFailureLogs(_ logs: [[String: Any]], maxBytes: Int) -> String? {
        guard !logs.isEmpty, maxBytes > 0 else { return nil }
        var kept: [String] = []
        var used = 0
        var omittedEarlier = false
        for entry in logs.reversed() {
            let level = entry["level"] as? String ?? "log"
            let text = entry["text"] as? String ?? ""
            let formatted = "[\(level)] \(text)"
            let lineCost = formatted.utf8.count + (kept.isEmpty ? 0 : 1)
            if used + lineCost > maxBytes {
                if kept.isEmpty {
                    kept.append(truncateUTF8(formatted, maxBytes: maxBytes))
                }
                omittedEarlier = true
                break
            }
            kept.append(formatted)
            used += lineCost
        }
        guard !kept.isEmpty else { return nil }
        let body = kept.reversed().joined(separator: "\n")
        return omittedEarlier ? "…(earlier logs omitted)\n" + body : body
    }

    private static func fitsOverflowLimit(_ result: [String: Any]) -> Bool {
        guard JSONSerialization.isValidJSONObject(result),
              let data = try? JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]) else {
            return false
        }
        return data.count <= MCPReplLimits.maxOverflowResultBytes && MCPReplJSON.fitsEnvelopeLimits(result: result)
    }

    fileprivate static func sanitizeToken(_ text: String, maxBytes: Int) -> String {
        let filtered = text.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F
        }
        return truncateUTF8(String(String.UnicodeScalarView(filtered)), maxBytes: maxBytes)
    }

    /// Strips controls, line and paragraph separators, and every invisible format scalar (bidi, zero-width, tags)
    /// before UTF-8 truncation.
    fileprivate static func sanitizeOverflowKey(_ text: String, maxBytes: Int) -> String {
        let filtered = text.unicodeScalars.filter { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: false
            default: true
            }
        }
        return truncateUTF8(String(String.UnicodeScalarView(filtered)), maxBytes: maxBytes)
    }

    fileprivate static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
        guard maxBytes > 0 else { return "" }
        if text.utf8.count <= maxBytes { return text }
        var result = ""
        var used = 0
        let suffix = "…"
        let suffixBytes = suffix.utf8.count
        let budget = max(0, maxBytes - suffixBytes)
        for char in text {
            let size = String(char).utf8.count
            if used + size > budget { break }
            result.append(char)
            used += size
        }
        return result + suffix
    }

    fileprivate static func truncateCharsAndUTF8(_ text: String, maxChars: Int, maxBytes: Int) -> String {
        let charBounded: String
        if text.count > maxChars {
            charBounded = String(text.prefix(max(0, maxChars - 1))) + "…"
        } else {
            charBounded = text
        }
        return truncateUTF8(charBounded, maxBytes: maxBytes)
    }
}

/// Sanitized, key-only byte size entry for a top-level dictionary key in an overflowed `browser_repl` result.
public struct MCPReplOverflowKeySize: Equatable, Sendable {
    public let key: String
    public let bytes: Int

    public init(key: String, bytes: Int) {
        self.key = key
        self.bytes = bytes
    }

    public func toDictionary() -> [String: Any] {
        ["key": key, "bytes": bytes]
    }
}

/// Key-only byte breakdown emitted when a `browser_repl` result overflows MCP payload limits.
/// Contains only integer byte counts and sanitized, truncated top-level dictionary keys — never untrusted values.
public struct MCPReplOverflowBreakdown: Equatable, Sendable {
    public static let maxTopValueKeys = 5
    public static let maxKeyBytes = 48
    /// Each key is encoded on its own, on the main actor: past this many, only the totals are measured.
    public static let maxRankedKeys = 2_000

    public let valueBytes: Int
    public let logsBytes: Int
    public let topValueKeys: [MCPReplOverflowKeySize]

    public init(valueBytes: Int, logsBytes: Int, topValueKeys: [MCPReplOverflowKeySize] = []) {
        self.valueBytes = max(0, valueBytes)
        self.logsBytes = max(0, logsBytes)
        self.topValueKeys = Array(topValueKeys.prefix(Self.maxTopValueKeys)).map { entry in
            MCPReplOverflowKeySize(
                key: MCPReplLedger.sanitizeOverflowKey(entry.key, maxBytes: Self.maxKeyBytes),
                bytes: max(0, entry.bytes)
            )
        }
    }

    public func payload(maxTopKeys: Int = Self.maxTopValueKeys) -> [String: Any] {
        var dict: [String: Any] = [
            "valueBytes": valueBytes,
            "logsBytes": logsBytes,
        ]
        let kept = Array(topValueKeys.prefix(max(0, maxTopKeys)))
        if !kept.isEmpty {
            dict["topValueKeys"] = kept.map { $0.toDictionary() }
        }
        return dict
    }

    public func plainTextSummary(maxBytes: Int = 380) -> String {
        let base = "value \(valueBytes) B, logs \(logsBytes) B"
        guard !topValueKeys.isEmpty else {
            return MCPReplLedger.truncateUTF8(base, maxBytes: maxBytes)
        }
        let prefix = "\(base); top keys: "
        var used = prefix.utf8.count
        var entries: [String] = []
        for item in topValueKeys {
            let formatted = "\"\(item.key)\" \(item.bytes) B"
            let cost = formatted.utf8.count + (entries.isEmpty ? 0 : 2)
            if used + cost > maxBytes {
                break
            }
            entries.append(formatted)
            used += cost
        }
        guard !entries.isEmpty else {
            return MCPReplLedger.truncateUTF8(base, maxBytes: maxBytes)
        }
        return MCPReplLedger.truncateUTF8(prefix + entries.joined(separator: ", "), maxBytes: maxBytes)
    }

    public static func measure(
        hasValue: Bool,
        value: Any?,
        logs: [[String: Any]]
    ) -> MCPReplOverflowBreakdown {
        let valueBytes = hasValue ? (safeJSONByteSize(value ?? NSNull()) ?? 0) : 0
        let logsBytes = logs.isEmpty ? 0 : (safeJSONByteSize(logs) ?? 0)
        var ranked: [(rawKey: String, bytes: Int)] = []
        if hasValue, let dict = value as? [String: Any], dict.count <= maxRankedKeys {
            ranked.reserveCapacity(dict.count)
            for (rawKey, entryValue) in dict {
                guard let encoded = safeJSONByteSize([rawKey: entryValue]) else { continue }
                ranked.append((rawKey: rawKey, bytes: max(0, encoded - 2)))
            }
            ranked.sort { lhs, rhs in
                if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
                return lhs.rawKey < rhs.rawKey
            }
        }
        let topKeys = ranked.prefix(maxTopValueKeys).map { entry in
            MCPReplOverflowKeySize(
                key: MCPReplLedger.sanitizeOverflowKey(entry.rawKey, maxBytes: maxKeyBytes),
                bytes: entry.bytes
            )
        }
        return MCPReplOverflowBreakdown(valueBytes: valueBytes, logsBytes: logsBytes, topValueKeys: topKeys)
    }

    /// Validates plain finite JSON iteratively before calling `JSONSerialization` to avoid Obj-C exceptions on `NaN`/`Infinity`/`Date`.
    private static func isSafePlainJSON(_ root: Any, maxDepth: Int = 256) -> Bool {
        var stack: [(value: Any, depth: Int)] = [(root, 0)]
        while let current = stack.popLast() {
            let value = current.value
            if value is NSNull || value is String {
                continue
            }
            if let number = value as? NSNumber {
                if CFGetTypeID(number) == CFBooleanGetTypeID() {
                    continue
                }
                if !number.doubleValue.isFinite {
                    return false
                }
                continue
            }
            if let dict = value as? [String: Any] {
                let nextDepth = current.depth + 1
                if nextDepth > maxDepth { return false }
                for item in dict.values {
                    stack.append((item, nextDepth))
                }
                continue
            }
            if let array = value as? [Any] {
                let nextDepth = current.depth + 1
                if nextDepth > maxDepth { return false }
                for item in array {
                    stack.append((item, nextDepth))
                }
                continue
            }
            return false
        }
        return true
    }

    private static func safeJSONByteSize(_ value: Any) -> Int? {
        guard isSafePlainJSON(value) else { return nil }
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        if value is [String: Any] || value is [Any] {
            guard JSONSerialization.isValidJSONObject(value),
                  let data = try? JSONSerialization.data(withJSONObject: value, options: options) else {
                return nil
            }
            return data.count
        }
        let wrapped: [Any] = [value]
        guard JSONSerialization.isValidJSONObject(wrapped),
              let data = try? JSONSerialization.data(withJSONObject: wrapped, options: options),
              data.count >= 2 else {
            return nil
        }
        return data.count - 2
    }
}

/// Projects only allowed and enabled tools from `MCPProtocol.tools` for `cra.help()` and REPL tool bindings.
public enum MCPReplToolCatalog {
    public static func enabledTools(disabledTools: Set<String>) -> [[String: Any]] {
        MCPProtocol.tools.filter { tool in
            guard let name = tool["name"] as? String else { return false }
            return MCPReplPolicy.allowedTools.contains(name) && !disabledTools.contains(name)
        }
    }

    public static func enabledToolNames(disabledTools: Set<String>) -> [String] {
        enabledTools(disabledTools: disabledTools).compactMap { $0["name"] as? String }
    }

    /// Tool metadata exposed to JavaScript via `cra.help()` (compact summary) and `cra.help(toolName)` (includes full `inputSchema`).
    public static func helpCatalog(disabledTools: Set<String>) -> [[String: Any]] {
        enabledTools(disabledTools: disabledTools).compactMap { tool -> [String: Any]? in
            guard let name = tool["name"] as? String else { return nil }
            let description = tool["description"] as? String ?? ""
            let schema = tool["inputSchema"] as? [String: Any] ?? [:]
            let required = schema["required"] as? [String] ?? []
            let properties = schema["properties"] as? [String: [String: Any]] ?? [:]
            var params: [String: String] = [:]
            for (key, prop) in properties {
                params[key] = prop["type"] as? String ?? "any"
            }
            return [
                "name": name,
                "description": description,
                "required": required,
                "parameters": params,
                "inputSchema": schema,
                "readOnly": MCPReplPolicy.isAlwaysReadOnly(tool: name),
            ]
        }
    }
}
