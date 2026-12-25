import Foundation
import JavaScriptCore
import Darwin

// Runs either:
// 1. Zero-arg mode (Live Folder plugins): unchanged single-request synchronous host.
// 2. `--worker --ppid <pid>` mode: persistent sandboxed Quick Action host with a fresh JSContext per request.
// 3. `--mcp-repl --ppid <pid>` mode: isolated async JavaScriptCore sandbox for `browser_repl`.

/// <sandbox.h>, which Swift doesn't import. Chromium's helpers use the same call.
@_silgen_name("sandbox_init")
private func sandbox_init(_ profile: UnsafePointer<CChar>, _ flags: UInt64,
                          _ errorbuf: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> Int32

// MARK: - Zero-arg Live Folder Plugin Host (unchanged)


private func send(_ value: [String: Any]) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    try FileHandle.standardOutput.write(contentsOf: data + Data([10]))
}

/// JavaScriptCore loads ICU's data and its regular expression engine on first use: use them once
/// while files can still be read, then deny access to new OS resources before reading plugin code.
private func enterSandbox(_ context: JSContext) throws {
    context.evaluateScript(#"""
        /\p{L}+/u.test("é"); "Ä".normalize("NFD").toLowerCase(); "a".localeCompare("b");
        Date.parse("2026-11-06T12:00:00.123+0300"); new Date(0).toISOString(); JSON.stringify({a: [1]});
        encodeURIComponent("é ?"); parseInt("ff", 16); String.fromCodePoint(0x1F600);
        """#)
    var error: UnsafeMutablePointer<CChar>?
    // macOS kills processes built with SDK 27 or newer that enter a built-in named profile.
    guard sandbox_init("(version 1)(deny default)", 0, &error) == 0 else {
        let message = error.map { String(cString: $0) } ?? "unknown"
        throw NSError(domain: "CraPluginHost", code: 5, userInfo: [NSLocalizedDescriptionKey: "Sandbox failed: \(message)"])
    }
}

private func executePluginRequest(_ line: String, sendFetch: @escaping (String) -> String) -> Bool {
    var localErrorState: [String: String] = [:]
    do {
        guard let data = line.data(using: .utf8),
              let request = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let script = request["script"] as? String,
              let method = request["method"] as? String else {
            throw NSError(domain: "CraPluginHost", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid plugin invocation"])
        }
        guard let context = JSContext() else {
            throw NSError(domain: "CraPluginHost", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid plugin invocation"])
        }
        var exception: String?
        context.exceptionHandler = { _, value in
            exception = value?.toString() ?? "JavaScript exception"
            localErrorState = value?.forProperty("state")?.toDictionary() as? [String: String] ?? [:]
        }
        let fetch: @convention(block) (String) -> String = { sendFetch($0) }
        context.setObject(fetch, forKeyedSubscript: "__sessionFetch" as NSString)
        context.evaluateScript("""
            const cra = Object.freeze({session: Object.freeze({fetch(url, options = {}) {
                const response = JSON.parse(__sessionFetch(JSON.stringify({url, ...options})));
                if (response.error) throw new Error(response.error);
                return response;
            }})});
            const plugin = (function () {
            \(script)
            })();
            """)
        if let exception { throw NSError(domain: "CraPluginHost", code: 2, userInfo: [NSLocalizedDescriptionKey: exception]) }
        context.setObject(method, forKeyedSubscript: "__method" as NSString)
        context.setObject(request["input"] ?? [:], forKeyedSubscript: "__input" as NSString)
        let result = context.evaluateScript("""
            (() => {
                if (!Object.prototype.hasOwnProperty.call(plugin, __method) || typeof plugin[__method] !== 'function')
                    throw new Error('Unknown plugin method');
                const result = plugin[__method](__input);
                if (result && typeof result.then === 'function') throw new Error('Plugin methods must return synchronously');
                const json = JSON.stringify(result);
                if (json === undefined) throw new Error('Plugin returned no result');
                return json;
            })()
            """)
        if let exception { throw NSError(domain: "CraPluginHost", code: 3, userInfo: [NSLocalizedDescriptionKey: exception]) }
        guard let json = result?.toString() else {
            throw NSError(domain: "CraPluginHost", code: 4, userInfo: [NSLocalizedDescriptionKey: "Plugin returned no result"])
        }
        try send(["type": "result", "json": json])
        return true
    } catch {
        try? send(["type": "error", "message": error.localizedDescription, "state": localErrorState])
        return false
    }
}

private func runSessionFetch(_ request: String) -> String {
    do {
        try send(["type": "fetch", "request": request])
        guard let response = readLine() else { return "{\"error\":\"Session transport closed\"}" }
        return response
    } catch {
        return "{\"error\":\"Session transport failed\"}"
    }
}

private func runLiveFolderPlugin() -> Never {
    do {
        guard let context = JSContext() else {
            throw NSError(domain: "CraPluginHost", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid plugin invocation"])
        }
        try enterSandbox(context)
        guard let line = readLine() else {
            throw NSError(domain: "CraPluginHost", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid plugin invocation"])
        }
        let outcome = executePluginRequest(line, sendFetch: runSessionFetch)
        exit(outcome ? 0 : 1)
    } catch {
        try? send(["type": "error", "message": error.localizedDescription, "state": [:]])
        exit(1)
    }
}

private func runPluginWorker() -> Never {
    // Expect exact arguments: [exe, "--worker", "--ppid", "<pid>"]
    guard CommandLine.arguments.count == 4,
          CommandLine.arguments[1] == "--worker",
          CommandLine.arguments[2] == "--ppid",
          let expectedPPID = pid_t(CommandLine.arguments[3]) else {
        Darwin._exit(1)
    }

    installParentDeathWatchdog(expectedPPID: expectedPPID)
    _ = Darwin.fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)

    do {
        guard let warmup = JSContext() else {
            throw NSError(domain: "CraPluginHost", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid plugin invocation"])
        }
        try enterSandbox(warmup)
    } catch {
        try? send(["type": "error", "message": error.localizedDescription, "state": [:]])
        exit(1)
    }

    while let line = readLine() {
        autoreleasepool {
            _ = executePluginRequest(line) { _ in
                #"{"error":"Quick Actions cannot fetch"}"#
            }
        }
    }
    exit(0)
}

// MARK: - MCP REPL Helper Mode (`--mcp-repl --ppid <pid>`)

private func parentWatchdogEntry(_ arg: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer? {
    let kq = Int32(Int(bitPattern: arg) - 1)
    var event = Darwin.kevent()
    while true {
        let rc = kevent(kq, nil, 0, &event, 1, nil)
        if rc < 0 && errno == EINTR { continue }
        Darwin._exit(1)
    }
}

private func installParentDeathWatchdog(expectedPPID: pid_t) {
    guard expectedPPID > 1, Darwin.getppid() == expectedPPID else {
        Darwin._exit(1)
    }
    let kq = Darwin.kqueue()
    guard kq >= 0 else {
        Darwin._exit(1)
    }
    _ = Darwin.fcntl(kq, F_SETFD, FD_CLOEXEC)

    var change = Darwin.kevent(
        ident: UInt(expectedPPID),
        filter: Int16(EVFILT_PROC),
        flags: UInt16(EV_ADD | EV_ENABLE | EV_ONESHOT),
        fflags: UInt32(NOTE_EXIT),
        data: 0,
        udata: nil
    )
    var zeroTimeout = timespec(tv_sec: 0, tv_nsec: 0)
    guard kevent(kq, &change, 1, nil, 0, &zeroTimeout) >= 0 else {
        Darwin._exit(1)
    }
    // Re-check getppid() after registering EVFILT_PROC to close the spawn/exit race.
    guard Darwin.getppid() == expectedPPID else {
        Darwin._exit(1)
    }

    var attr = pthread_attr_t()
    guard pthread_attr_init(&attr) == 0 else { Darwin._exit(1) }
    _ = pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED)
    var thread: pthread_t?
    guard let arg = UnsafeMutableRawPointer(bitPattern: Int(kq) + 1) else {
        _ = pthread_attr_destroy(&attr)
        Darwin._exit(1)
    }
    let rc = pthread_create(&thread, &attr, parentWatchdogEntry, arg)
    _ = pthread_attr_destroy(&attr)
    guard rc == 0 else {
        Darwin._exit(1)
    }
}

private func enterReplSandbox(_ context: JSContext) {
    context.evaluateScript(#"""
        /\p{L}+/u.test("é");
        "Ä".normalize("NFD").toLowerCase();
        "a".localeCompare("b");
        Date.parse("2026-11-06T12:00:00.123+0300");
        new Date(0).toISOString();
        JSON.stringify({a: [1]});
        JSON.parse('{"a":[1]}');
        encodeURIComponent("é ?");
        parseInt("ff", 16);
        String.fromCodePoint(0x1F600);
        Promise.resolve(1).then(function(x) { return x + 1; });
        new Error("warmup").stack;
        """#)
    var error: UnsafeMutablePointer<CChar>?
    guard sandbox_init("(version 1)(deny default)", 0, &error) == 0 else {
        Darwin._exit(1)
    }
}

private final class ReplPipeIO {
    static let maxLineBytes = 1_048_576
    static let maxCumulativeBytes = 8_388_608
    static let maxOutboundQueueBytes = 2_097_152

    private var readBuffer = Data()
    private var cumulativeReadBytes = 0
    private var incomingLines: [Data] = []
    private(set) var stdinEOF = false
    private var writeQueue: [Data] = []
    private var writeOffset = 0
    private var queuedWriteBytes = 0
    private(set) var stdoutBroken = false
    private(set) var readLimitError: String?

    func configureNonBlocking() {
        for fd in [STDIN_FILENO, STDOUT_FILENO] {
            let flags = Darwin.fcntl(fd, F_GETFL, 0)
            guard flags != -1, Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK) != -1 else {
                Darwin._exit(1)
            }
        }
        _ = Darwin.fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
    }

    var hasPendingWrites: Bool { !writeQueue.isEmpty }

    func popLine() -> Data? {
        guard !incomingLines.isEmpty else { return nil }
        return incomingLines.removeFirst()
    }

    @discardableResult
    func enqueueJSON(_ object: [String: Any]) -> Bool {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return false
        }
        return enqueueRawFrame(data + Data([0x0A]))
    }

    @discardableResult
    func enqueueRawFrame(_ frame: Data) -> Bool {
        guard !stdoutBroken else { return false }
        guard frame.count <= Self.maxLineBytes else { return false }
        guard queuedWriteBytes + frame.count <= Self.maxOutboundQueueBytes else { return false }
        writeQueue.append(frame)
        queuedWriteBytes += frame.count
        flushAvailableWrites()
        return !stdoutBroken
    }

    func flushAvailableWrites() {
        while !writeQueue.isEmpty && !stdoutBroken {
            let chunk = writeQueue[0]
            let remaining = chunk.count - writeOffset
            if remaining <= 0 {
                writeQueue.removeFirst()
                writeOffset = 0
                continue
            }
            let written: Int = chunk.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return 0 }
                return Darwin.write(STDOUT_FILENO, base.advanced(by: writeOffset), remaining)
            }
            if written > 0 {
                writeOffset += written
                queuedWriteBytes -= written
                if writeOffset >= chunk.count {
                    writeQueue.removeFirst()
                    writeOffset = 0
                }
            } else if written < 0 {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK { return }
                stdoutBroken = true
                writeQueue.removeAll()
                writeOffset = 0
                queuedWriteBytes = 0
                return
            } else {
                return
            }
        }
    }

    /// Single-threaded non-blocking `poll(2)` step over STDIN (POLLIN) and STDOUT (POLLOUT when writeQueue non-empty).
    func pollStep(readStdin: Bool) -> Bool {
        flushAvailableWrites()
        if stdoutBroken { return false }

        var fds: [pollfd] = []
        let watchIn = readStdin && !stdinEOF
        let watchOut = !writeQueue.isEmpty
        if watchIn {
            fds.append(pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0))
        }
        if watchOut {
            fds.append(pollfd(fd: STDOUT_FILENO, events: Int16(POLLOUT), revents: 0))
        }
        guard !fds.isEmpty else { return true }

        while true {
            let rc = Darwin.poll(&fds, nfds_t(fds.count), -1)
            if rc < 0 {
                if errno == EINTR { continue }
                return false
            }
            break
        }

        for pfd in fds {
            if pfd.fd == STDOUT_FILENO {
                if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 {
                    stdoutBroken = true
                    return false
                }
                if (pfd.revents & Int16(POLLOUT)) != 0 {
                    flushAvailableWrites()
                }
            } else if pfd.fd == STDIN_FILENO {
                if (pfd.revents & Int16(POLLNVAL)) != 0 {
                    stdinEOF = true
                } else if (pfd.revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 {
                    if !drainAvailableReads() {
                        return false
                    }
                }
            }
        }
        return !stdoutBroken
    }

    private func drainAvailableReads() -> Bool {
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = Darwin.read(STDIN_FILENO, &chunk, chunk.count)
            if count > 0 {
                if cumulativeReadBytes + count > Self.maxCumulativeBytes {
                    readLimitError = "browser_repl exceeded the \(Self.maxCumulativeBytes / (1024 * 1024)) MiB cumulative IPC receive limit."
                    return false
                }
                cumulativeReadBytes += count
                var start = 0
                for idx in 0..<count {
                    if chunk[idx] == 0x0A {
                        let len = idx - start
                        if readBuffer.count + len > Self.maxLineBytes {
                            readLimitError = "browser_repl received an IPC line exceeding the \(Self.maxLineBytes / (1024 * 1024)) MiB limit."
                            return false
                        }
                        if len > 0 {
                            readBuffer.append(contentsOf: chunk[start..<idx])
                        }
                        incomingLines.append(readBuffer)
                        readBuffer.removeAll(keepingCapacity: true)
                        start = idx + 1
                    }
                }
                let tail = count - start
                if tail > 0 {
                    if readBuffer.count + tail > Self.maxLineBytes {
                        readLimitError = "browser_repl received an IPC line exceeding the \(Self.maxLineBytes / (1024 * 1024)) MiB limit."
                        return false
                    }
                    readBuffer.append(contentsOf: chunk[start..<count])
                }
            } else if count == 0 {
                if !readBuffer.isEmpty {
                    incomingLines.append(readBuffer)
                    readBuffer.removeAll(keepingCapacity: false)
                }
                stdinEOF = true
                return true
            } else {
                let err = errno
                if err == EINTR { continue }
                if err == EAGAIN || err == EWOULDBLOCK { return true }
                stdinEOF = true
                return false
            }
        }
    }

    func flushAllAndExit(_ code: Int32) -> Never {
        while !writeQueue.isEmpty && !stdoutBroken {
            if !pollStep(readStdin: false) { break }
        }
        exit(code)
    }
}

private func replCheckDepth(_ value: Any, depth: Int, maxDepth: Int) -> Bool {
    if value is NSNull || value is String { return true }
    if let num = value as? NSNumber {
        if CFGetTypeID(num) == CFBooleanGetTypeID() { return true }
        return num.doubleValue.isFinite
    }
    if let dict = value as? [String: Any] {
        let next = depth + 1
        if next > maxDepth { return false }
        for item in dict.values {
            if !replCheckDepth(item, depth: next, maxDepth: maxDepth) { return false }
        }
        return true
    }
    if let array = value as? [Any] {
        let next = depth + 1
        if next > maxDepth { return false }
        for item in array {
            if !replCheckDepth(item, depth: next, maxDepth: maxDepth) { return false }
        }
        return true
    }
    return false
}

private let replBootstrapSource = #"""
(function () {
    "use strict";

    // Capture all built-ins and pre-bind prototype methods BEFORE any user code runs.
    const _uncurry = Function.prototype.bind.bind(Function.prototype.call);
    const _freeze = Object.freeze;
    const _create = Object.create;
    const _getPrototypeOf = Object.getPrototypeOf;
    const _getOwnPropertyDescriptor = Object.getOwnPropertyDescriptor;
    const _defineProperty = Object.defineProperty;
    const _objectProto = Object.prototype;
    const _arrayProto = Array.prototype;
    const _hasOwn = _uncurry(Object.prototype.hasOwnProperty);
    const _ownKeys = Reflect.ownKeys;
    const _isArray = Array.isArray;
    const _jsonStringify = JSON.stringify;
    const _jsonParse = JSON.parse;
    const _Promise = Promise;
    const _promiseResolve = Promise.resolve.bind(Promise);
    const _promiseReject = Promise.reject.bind(Promise);
    const _promiseThen = _uncurry(Promise.prototype.then);
    const _Error = Error;
    const _TypeError = TypeError;
    const _isFinite = Number.isFinite;
    const _isNaN = Number.isNaN;
    const _ObjectIs = Object.is;
    const _Map = Map;
    const _mapGet = _uncurry(Map.prototype.get);
    const _mapSet = _uncurry(Map.prototype.set);
    const _mapDelete = _uncurry(Map.prototype.delete);
    const _Set = Set;
    const _setHas = _uncurry(Set.prototype.has);
    const _setAdd = _uncurry(Set.prototype.add);
    const _setDelete = _uncurry(Set.prototype.delete);
    const _WeakMap = WeakMap;
    const _weakMapGet = _uncurry(WeakMap.prototype.get);
    const _weakMapSet = _uncurry(WeakMap.prototype.set);
    const _subcallErrors = new _WeakMap();
    const _String = String;
    const _MathRound = Math.round;
    const _AsyncFunction = _getPrototypeOf(async function () {}).constructor;
    const _strTrim = _uncurry(String.prototype.trim);
    const _strSlice = _uncurry(String.prototype.slice);
    const _strSplit = _uncurry(String.prototype.split);
    const _strMatch = _uncurry(String.prototype.match);
    const _userWrapperHeader = "\"use strict\";\nconst { cra, args, state, console } = __cra_env;\n";
    let _userLineOffset = 4;
    try {
        new _AsyncFunction("__cra_env", _userWrapperHeader + "const = ;");
    } catch (probeErr) {
        if (probeErr && typeof probeErr.line === "number" && probeErr.line >= 1) {
            _userLineOffset = probeErr.line - 1;
        }
    }
    const _pageGlobals = new _Set([
        "document", "window", "location", "localStorage", "sessionStorage",
        "navigator", "innerWidth", "innerHeight", "scrollX", "scrollY", "getComputedStyle"
    ]);
    const _sandboxGlobals = new _Set([
        "fetch", "require", "process", "fs", "Buffer",
        "XMLHttpRequest", "WebSocket", "setTimeout", "setInterval"
    ]);
    let _userCodeLines = [];

    // Capture native bridge blocks into private closure and remove them from globalThis.
    const _sendCall = globalThis.__replSendCall;
    const _sendSleep = globalThis.__replSendSleep;
    const _logNative = globalThis.__replLog;
    const _emitTerminal = globalThis.__replEmitTerminal;

    delete globalThis.__replSendCall;
    delete globalThis.__replSendSleep;
    delete globalThis.__replLog;
    delete globalThis.__replEmitTerminal;
    delete globalThis.WebAssembly;

    function deepFreeze(value, seen) {
        if (value === null || typeof value !== "object") return value;
        if (_setHas(seen, value)) return value;
        _setAdd(seen, value);
        const keys = _ownKeys(value);
        for (let i = 0; i < keys.length; i += 1) {
            const desc = _getOwnPropertyDescriptor(value, keys[i]);
            if (desc && "value" in desc) {
                deepFreeze(desc.value, seen);
            }
        }
        return _freeze(value);
    }

    // Strict plain-JSON validator + serializer immune to Object.prototype.toJSON tampering.
    function serializePlainJSON(value, depth, maxDepth, ancestors, label) {
        if (value === null) return "null";
        const kind = typeof value;
        if (kind === "boolean") return value ? "true" : "false";
        if (kind === "string") return _jsonStringify(value);
        if (kind === "number") {
            if (!_isFinite(value) || _isNaN(value)) {
                throw new _TypeError(label + " must not contain NaN or Infinity.");
            }
            return _ObjectIs(value, -0) ? "0" : _String(value);
        }
        if (kind === "bigint") {
            throw new _TypeError(label + " must not contain BigInt values.");
        }
        if (kind === "function") {
            throw new _TypeError(label + " must not contain functions.");
        }
        if (kind === "symbol") {
            throw new _TypeError(label + " must not contain Symbols.");
        }
        if (kind === "undefined") {
            throw new _TypeError(label + " must not contain undefined values.");
        }

        if (_setHas(ancestors, value)) {
            throw new _TypeError(label + " must not contain cyclic references.");
        }
        const nextDepth = depth + 1;
        if (nextDepth > maxDepth) {
            throw new _TypeError(label + " exceeds maximum JSON nesting depth of " + _String(maxDepth) + ".");
        }
        _setAdd(ancestors, value);
        try {
            if (_isArray(value)) {
                if (_getPrototypeOf(value) !== _arrayProto) {
                    throw new _TypeError(label + " must contain only plain Arrays.");
                }
                let out = "[";
                for (let i = 0; i < value.length; i += 1) {
                    if (i > 0) out += ",";
                    const desc = _getOwnPropertyDescriptor(value, _String(i));
                    if (!desc) {
                        throw new _TypeError(label + " must not contain sparse array holes.");
                    }
                    if (desc.get || desc.set) {
                        throw new _TypeError(label + " must not contain getter/setter properties.");
                    }
                    out += serializePlainJSON(desc.value, nextDepth, maxDepth, ancestors, label);
                }
                return out + "]";
            }

            const proto = _getPrototypeOf(value);
            if (proto !== _objectProto && proto !== null) {
                throw new _TypeError(label + " must contain only plain JSON objects (not Map, Set, Date, or class instances).");
            }
            const keys = _ownKeys(value);
            let out = "{";
            let first = true;
            for (let i = 0; i < keys.length; i += 1) {
                const k = keys[i];
                if (typeof k !== "string") {
                    throw new _TypeError(label + " must not contain Symbol keys.");
                }
                const desc = _getOwnPropertyDescriptor(value, k);
                if (!desc) continue;
                if (desc.get || desc.set) {
                    throw new _TypeError(label + " must not contain getter/setter properties.");
                }
                if (!desc.enumerable) continue;
                if (!first) out += ",";
                first = false;
                out += _jsonStringify(k) + ":" + serializePlainJSON(desc.value, nextDepth, maxDepth, ancestors, label);
            }
            return out + "}";
        } finally {
            _setDelete(ancestors, value);
        }
    }

    function formatConsoleArg(arg) {
        if (arg === null) return "null";
        if (arg === undefined) return "undefined";
        const kind = typeof arg;
        if (kind === "string") return arg;
        if (kind === "number" || kind === "boolean" || kind === "symbol") return _String(arg);
        if (kind === "bigint") return _String(arg) + "n";
        if (kind === "function") return "[Function]";
        try {
            const s = _jsonStringify(arg);
            return typeof s === "string" ? s : _String(arg);
        } catch (_) {
            return "[Object]";
        }
    }

    let nextRequestID = 1;
    let pendingCalls = 0;
    let pendingSleeps = 0;
    let settled = false;
    let settledRejected = false;
    let settledValue = undefined;
    let settledError = null;
    let finished = false;
    let stateRef = null;
    let maxPayloadDepth = 32;
    let maxSleepMs = 30000;
    let maxConcurrentSleeps = 8;

    const pendingCallMap = new _Map();
    const pendingSleepMap = new _Map();

    function setOwnDataProperty(obj, key, value) {
        const desc = _create(null);
        desc.value = value;
        desc.writable = true;
        desc.enumerable = true;
        desc.configurable = true;
        _defineProperty(obj, key, desc);
    }

    function recordSubcallError(errObj, tool, code) {
        if (errObj === null || (typeof errObj !== "object" && typeof errObj !== "function")) {
            return;
        }
        if (_weakMapGet(_subcallErrors, errObj)) {
            return;
        }
        const meta = _create(null);
        meta.tool = tool;
        meta.code = code;
        _weakMapSet(_subcallErrors, errObj, _freeze(meta));
    }

    function extractSubcallError(err) {
        if (err === null || (typeof err !== "object" && typeof err !== "function")) {
            return undefined;
        }
        return _weakMapGet(_subcallErrors, err);
    }

    function finishWithError(code, message, subcall) {
        if (finished) return;
        finished = true;
        const msg = typeof message === "string" ? message : "browser_repl script failed.";
        let payload = "{\"kind\":\"error\",\"code\":" + _jsonStringify(code) + ",\"message\":" + _jsonStringify(msg);
        if (subcall && typeof subcall.tool === "string" && typeof subcall.code === "string") {
            payload += ",\"tool\":" + _jsonStringify(subcall.tool) + ",\"subcallCode\":" + _jsonStringify(subcall.code);
        }
        payload += "}";
        _emitTerminal(payload);
    }

    function dispatchToolCall(tool, argumentsObj, rawMode) {
        function failLocal(errObj) {
            if (rawMode) {
                return _promiseResolve({
                    ok: false,
                    error: { code: "invalid_argument", message: extractErrorMessage(errObj) },
                });
            }
            if (typeof tool === "string" && tool.length > 0 &&
                errObj !== null && (typeof errObj === "object" || typeof errObj === "function") &&
                !_weakMapGet(_subcallErrors, errObj)) {
                try {
                    setOwnDataProperty(errObj, "tool", tool);
                    setOwnDataProperty(errObj, "code", "invalid_argument");
                } catch (_) {
                    // Frozen or hostile error objects still keep their identity record.
                }
                recordSubcallError(errObj, tool, "invalid_argument");
            }
            return _promiseReject(errObj);
        }
        if (typeof tool !== "string" || tool.length === 0) {
            return failLocal(new _TypeError("Tool name must be a non-empty string."));
        }
        const argVal = argumentsObj === undefined ? _create(null) : argumentsObj;
        if (argVal === null || typeof argVal !== "object" || _isArray(argVal)) {
            return failLocal(new _TypeError("Tool arguments must be a plain JSON object."));
        }
        let argsJson;
        try {
            argsJson = serializePlainJSON(argVal, 0, maxPayloadDepth, new _Set(), "arguments");
        } catch (err) {
            return failLocal(err);
        }

        const id = nextRequestID;
        nextRequestID += 1;
        pendingCalls += 1;
        return new _Promise(function (resolve, reject) {
            _mapSet(pendingCallMap, id, {
                resolve: resolve,
                reject: reject,
                raw: rawMode,
                tool: tool,
            });
            const sent = _sendCall(id, tool, argsJson);
            if (!sent) {
                _mapDelete(pendingCallMap, id);
                pendingCalls -= 1;
                const msg = "Failed to send " + tool + " over REPL IPC (frame or queue size limit exceeded).";
                if (rawMode) {
                    resolve({ ok: false, error: { code: "ipc_error", message: msg } });
                } else {
                    const err = new _Error(msg);
                    setOwnDataProperty(err, "code", "ipc_error");
                    setOwnDataProperty(err, "tool", tool);
                    recordSubcallError(err, tool, "ipc_error");
                    reject(err);
                }
            }
        });
    }

    function dispatchSleep(ms) {
        if (typeof ms !== "number" || !_isFinite(ms) || ms < 0 || ms > maxSleepMs) {
            return _promiseReject(new _TypeError("cra.sleep(ms) must be a finite number between 0 and " + _String(maxSleepMs) + "."));
        }
        if (pendingSleeps >= maxConcurrentSleeps) {
            return _promiseReject(new _Error("browser_repl allows at most " + _String(maxConcurrentSleeps) + " concurrent cra.sleep() calls."));
        }
        const id = nextRequestID;
        nextRequestID += 1;
        pendingSleeps += 1;
        return new _Promise(function (resolve, reject) {
            _mapSet(pendingSleepMap, id, { resolve: resolve, reject: reject });
            const sent = _sendSleep(id, _MathRound(ms));
            if (!sent) {
                _mapDelete(pendingSleepMap, id);
                pendingSleeps -= 1;
                const err = new _Error("Failed to send cra.sleep over REPL IPC (outbound queue limit exceeded).");
                err.code = "ipc_error";
                reject(err);
            }
        });
    }

    function extractErrorMessage(err) {
        if (err === null || err === undefined) return "Script rejected with " + _String(err);
        if (typeof err === "string") return err;
        try {
            if (typeof err === "object") {
                const msg = err.message;
                const name = err.name;
                if (typeof msg === "string" && msg.length > 0) {
                    return (typeof name === "string" && name.length > 0 && name !== "Error")
                        ? name + ": " + msg
                        : msg;
                }
            }
            return _String(err);
        } catch (_) {
            return "JavaScript error";
        }
    }

    function formatScriptError(err) {
        let base = extractErrorMessage(err);
        const subcall = extractSubcallError(err);
        if (subcall) {
            return "cra." + subcall.tool + " failed (" + subcall.code + "): " + base;
        }
        try {
            if (err && typeof err === "object") {
                if (typeof err.line === "number" && _isFinite(err.line)) {
                    const uLine = err.line - _userLineOffset;
                    if (uLine >= 1 && uLine <= _userCodeLines.length) {
                        const col = (typeof err.column === "number" && _isFinite(err.column) && err.column >= 1)
                            ? ", col " + _String(err.column)
                            : "";
                        let snippet = _strTrim(_userCodeLines[uLine - 1] || "");
                        if (snippet.length > 160) snippet = _strSlice(snippet, 0, 159) + "…";
                        base += " (line " + _String(uLine) + col + (snippet ? ": " + snippet : "") + ")";
                    }
                }
                const rawMsg = typeof err.message === "string" ? err.message : base;
                const refMatch = _strMatch(rawMsg, /Can't find variable:\s*([A-Za-z_$][\w$]*)/)
                    || _strMatch(rawMsg, /\b([A-Za-z_$][\w$]*)\s+is not defined\b/);
                if (refMatch && refMatch[1]) {
                    const sym = refMatch[1];
                    if (_setHas(_pageGlobals, sym)) {
                        base += " Hint: '" + sym + "' belongs to the page DOM; use await cra.page_evaluate({ tabId, expression: \"...\" }) instead.";
                    } else if (_setHas(_sandboxGlobals, sym)) {
                        base += " Hint: '" + sym + "' is unavailable in the sandboxed browser_repl runtime; use cra.<tool>() or await cra.sleep(ms) instead.";
                    }
                }
            }
        } catch (_) {
            // Keep base message if error object getters misbehave.
        }
        return base;
    }

    return _freeze({
        start: function (code, argsJson, stateJson, toolsJson, limitsJson) {
            const limits = _jsonParse(limitsJson);
            maxPayloadDepth = limits.maxPayloadDepth || 32;
            maxSleepMs = limits.maxSleepMs || 30000;
            maxConcurrentSleeps = limits.maxConcurrentSleeps || 8;

            const args = deepFreeze(_jsonParse(argsJson), new _Set());
            const state = _jsonParse(stateJson);
            stateRef = state;
            const toolsCatalog = _jsonParse(toolsJson);

            const consoleObj = _freeze({
                log: function () {
                    let text = "";
                    for (let i = 0; i < arguments.length; i += 1) {
                        if (i > 0) text += " ";
                        text += formatConsoleArg(arguments[i]);
                    }
                    _logNative("log", text);
                },
                warn: function () {
                    let text = "";
                    for (let i = 0; i < arguments.length; i += 1) {
                        if (i > 0) text += " ";
                        text += formatConsoleArg(arguments[i]);
                    }
                    _logNative("warn", text);
                },
                error: function () {
                    let text = "";
                    for (let i = 0; i < arguments.length; i += 1) {
                        if (i > 0) text += " ";
                        text += formatConsoleArg(arguments[i]);
                    }
                    _logNative("error", text);
                },
            });
            globalThis.console = consoleObj;

            const craObj = {};
            for (let i = 0; i < toolsCatalog.length; i += 1) {
                const toolName = toolsCatalog[i].name;
                if (typeof toolName === "string" && toolName.length > 0) {
                    craObj[toolName] = function (argumentsObj) {
                        return dispatchToolCall(toolName, argumentsObj, false);
                    };
                }
            }

            craObj.callRaw = function (toolName, argumentsObj) {
                return dispatchToolCall(toolName, argumentsObj, true);
            };

            craObj.sleep = function (ms) {
                return dispatchSleep(ms);
            };

            craObj.help = function (toolName) {
                const fresh = _jsonParse(toolsJson);
                if (toolName === undefined) {
                    const summary = [];
                    for (let i = 0; i < fresh.length; i += 1) {
                        const entry = fresh[i];
                        summary.push({
                            name: entry.name,
                            description: entry.description,
                            required: entry.required,
                            parameters: entry.parameters,
                            readOnly: entry.readOnly,
                        });
                    }
                    return summary;
                }
                if (typeof toolName !== "string") return null;
                for (let i = 0; i < fresh.length; i += 1) {
                    if (fresh[i].name === toolName) return fresh[i];
                }
                return null;
            };

            const frozenCra = _freeze(craObj);

            _userCodeLines = _strSplit(_String(code), /\r?\n/);

            let userFn;
            try {
                userFn = new _AsyncFunction("__cra_env", _userWrapperHeader + code);
            } catch (err) {
                finishWithError("syntax_error", formatScriptError(err));
                return;
            }

            let runPromise;
            try {
                runPromise = userFn({ cra: frozenCra, args: args, state: state, console: consoleObj });
            } catch (err) {
                finishWithError("runtime_error", formatScriptError(err), extractSubcallError(err));
                return;
            }

            _promiseThen(
                runPromise,
                function (val) {
                    settled = true;
                    settledRejected = false;
                    settledValue = val;
                },
                function (err) {
                    settled = true;
                    settledRejected = true;
                    settledError = err;
                }
            );
        },

        resolveCall: function (id, responseJson) {
            const entry = _mapGet(pendingCallMap, id);
            if (!entry) return;
            _mapDelete(pendingCallMap, id);
            pendingCalls -= 1;

            const resp = _jsonParse(responseJson);
            if (entry.raw) {
                if (resp.ok) {
                    entry.resolve({ ok: true, result: resp.result });
                } else {
                    const shape = { ok: false, error: resp.error || { code: "failed", message: "Tool call failed." } };
                    if (_hasOwn(resp, "result")) shape.result = resp.result;
                    entry.resolve(shape);
                }
                return;
            }

            if (resp.ok) {
                entry.resolve(resp.result);
            } else {
                const errObj = (_hasOwn(resp, "error") && resp.error && typeof resp.error === "object") ? resp.error : null;
                const errMsg = (errObj && _hasOwn(errObj, "message") && typeof errObj.message === "string")
                    ? errObj.message
                    : (entry.tool + " failed.");
                const errCode = (errObj && _hasOwn(errObj, "code") && typeof errObj.code === "string" && errObj.code.length > 0)
                    ? errObj.code
                    : "failed";
                const error = new _Error(errMsg);
                setOwnDataProperty(error, "code", errCode);
                setOwnDataProperty(error, "tool", entry.tool);
                if (errObj && _hasOwn(errObj, "setting") && typeof errObj.setting === "string") setOwnDataProperty(error, "setting", errObj.setting);
                if (_hasOwn(resp, "result")) setOwnDataProperty(error, "result", resp.result);
                recordSubcallError(error, entry.tool, errCode);
                entry.reject(error);
            }
        },

        resolveSleep: function (id, responseJson) {
            const entry = _mapGet(pendingSleepMap, id);
            if (!entry) return;
            _mapDelete(pendingSleepMap, id);
            pendingSleeps -= 1;

            const resp = _jsonParse(responseJson);
            if (resp.ok) {
                entry.resolve(undefined);
            } else {
                const errObj = resp.error || {};
                const error = new _Error(typeof errObj.message === "string" ? errObj.message : "cra.sleep failed.");
                error.code = typeof errObj.code === "string" ? errObj.code : "failed";
                entry.reject(error);
            }
        },

        checkState: function () {
            if (finished) return;
            if (settled) {
                if (settledRejected) {
                    finishWithError("runtime_error", formatScriptError(settledError), extractSubcallError(settledError));
                    return;
                }
                if (pendingCalls > 0 || pendingSleeps > 0) {
                    const count = pendingCalls + pendingSleeps;
                    finishWithError(
                        "unawaited_calls",
                        "Script resolved with " + _String(count) + " unawaited cra.* or cra.sleep() call(s) still pending. Await all calls before returning."
                    );
                    return;
                }

                let stateJsonStr;
                try {
                    if (stateRef === null || typeof stateRef !== "object" || _isArray(stateRef)) {
                        throw new _TypeError("state must remain a plain JSON object.");
                    }
                    stateJsonStr = serializePlainJSON(stateRef, 0, maxPayloadDepth, new _Set(), "state");
                } catch (err) {
                    finishWithError("invalid_state", extractErrorMessage(err));
                    return;
                }

                let hasValue = settledValue !== undefined;
                let valueJsonStr = "null";
                if (hasValue) {
                    try {
                        valueJsonStr = serializePlainJSON(settledValue, 0, maxPayloadDepth, new _Set(), "return value");
                    } catch (err) {
                        finishWithError("invalid_result", extractErrorMessage(err));
                        return;
                    }
                }

                finished = true;
                _emitTerminal(
                    "{\"kind\":\"result\",\"hasValue\":" + (hasValue ? "true" : "false") +
                    ",\"valueJson\":" + _jsonStringify(valueJsonStr) +
                    ",\"stateJson\":" + _jsonStringify(stateJsonStr) + "}"
                );
                return;
            }

            if (pendingCalls === 0 && pendingSleeps === 0) {
                finishWithError(
                    "unsettled_promise",
                    "Script returned an unsettled Promise with no pending cra.* or cra.sleep() calls."
                );
            }
        },
    });
})();
"""#

private func runMCPRepl() -> Never {
    // Expect exact arguments: [exe, "--mcp-repl", "--ppid", "<pid>"]
    guard CommandLine.arguments.count == 4,
          CommandLine.arguments[1] == "--mcp-repl",
          CommandLine.arguments[2] == "--ppid",
          let expectedPPID = pid_t(CommandLine.arguments[3]) else {
        Darwin._exit(1)
    }

    installParentDeathWatchdog(expectedPPID: expectedPPID)

    guard let context = JSContext() else {
        Darwin._exit(1)
    }
    enterReplSandbox(context)

    let io = ReplPipeIO()
    io.configureNonBlocking()

    // Wait for the initial "start" NDJSON line.
    var startLine: Data? = nil
    while startLine == nil {
        if let line = io.popLine() {
            startLine = line
            break
        }
        if io.stdinEOF || !io.pollStep(readStdin: true) {
            Darwin._exit(1)
        }
    }
    guard let rawStart = startLine,
          let startObj = (try? JSONSerialization.jsonObject(with: rawStart, options: [])) as? [String: Any],
          startObj["type"] as? String == "start",
          replCheckDepth(startObj, depth: 0, maxDepth: 40),
          let code = startObj["code"] as? String,
          let argsObj = startObj["args"] as? [String: Any],
          let stateObj = startObj["state"] as? [String: Any] else {
        _ = io.enqueueJSON(["type": "error", "code": "protocol_error", "message": "Invalid start payload."])
        io.flushAllAndExit(0)
    }

    let toolsObj = startObj["tools"] as? [[String: Any]] ?? []
    let allowedToolNames: Set<String> = Set(
        toolsObj.compactMap { entry -> String? in
            guard let name = entry["name"] as? String, !name.isEmpty, !name.contains(":") else { return nil }
            return name
        }
    )
    let fixedTerminalCodes: Set<String> = [
        "syntax_error", "runtime_error", "unawaited_calls",
        "invalid_state", "invalid_result", "unsettled_promise", "protocol_error",
    ]
    let mcpErrorCodes: Set<String> = [
        "tool_disabled", "authorization", "tab_unavailable", "tab_busy",
        "page_unavailable", "reference_unavailable", "input_failed",
        "invalid_argument", "timed_out", "failed",
    ]
    let maxLogEntries = (startObj["maxLogEntries"] as? NSNumber)?.intValue ?? 100
    let maxLogBytes = (startObj["maxLogBytes"] as? NSNumber)?.intValue ?? 16_384
    let maxStateBytes = (startObj["maxStateBytes"] as? NSNumber)?.intValue ?? 262_144
    let maxPayloadDepth = (startObj["maxPayloadDepth"] as? NSNumber)?.intValue ?? 32
    let maxSleepMs = (startObj["maxSleepMs"] as? NSNumber)?.intValue ?? 30_000
    let maxConcurrentSleeps = (startObj["maxConcurrentSleeps"] as? NSNumber)?.intValue ?? 8

    guard let argsData = try? JSONSerialization.data(withJSONObject: argsObj, options: [.sortedKeys]),
          let stateData = try? JSONSerialization.data(withJSONObject: stateObj, options: [.sortedKeys]),
          let toolsData = try? JSONSerialization.data(withJSONObject: toolsObj, options: [.sortedKeys]),
          let limitsData = try? JSONSerialization.data(withJSONObject: [
              "maxPayloadDepth": maxPayloadDepth,
              "maxSleepMs": maxSleepMs,
              "maxConcurrentSleeps": maxConcurrentSleeps,
          ], options: [.sortedKeys]),
          let argsJson = String(data: argsData, encoding: .utf8),
          let stateJson = String(data: stateData, encoding: .utf8),
          let toolsJson = String(data: toolsData, encoding: .utf8),
          let limitsJson = String(data: limitsData, encoding: .utf8) else {
        _ = io.enqueueJSON(["type": "error", "code": "protocol_error", "message": "Failed to encode start JSON."])
        io.flushAllAndExit(0)
    }

    var logs: [[String: Any]] = []
    var logBytes = 0
    var logsTruncated = false
    var terminalEmitted = false
    var uncaughtException: String?

    func emitError(code: String, message: String) {
        guard !terminalEmitted else { return }
        terminalEmitted = true
        let ok = io.enqueueJSON([
            "type": "error",
            "code": code,
            "message": message,
            "logs": logs,
            "logsTruncated": logsTruncated,
        ])
        if !ok {
            var truncated = ""
            var usedBytes = 0
            for ch in message {
                let sz = String(ch).utf8.count
                if usedBytes + sz > 256 { break }
                truncated.append(ch)
                usedBytes += sz
            }
            var fallback: [String: Any] = [
                "type": "error",
                "code": code,
                "message": truncated,
            ]
            if !logs.isEmpty || logsTruncated {
                fallback["logsTruncated"] = true
            }
            let minimalOk = io.enqueueJSON(fallback)
            if !minimalOk {
                Darwin._exit(1)
            }
        }
    }

    context.exceptionHandler = { _, value in
        uncaughtException = value?.toString() ?? "JavaScript exception"
    }

    let sendCallBlock: @convention(block) (Int, String, String) -> Bool = { id, tool, argsJsonStr in
        guard !terminalEmitted else { return false }
        guard let data = argsJsonStr.data(using: .utf8),
              let parsed = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any] else {
            emitError(code: "protocol_error", message: "Invalid subcall arguments JSON.")
            return false
        }
        return io.enqueueJSON([
            "type": "call",
            "id": id,
            "tool": tool,
            "arguments": parsed,
        ])
    }

    let sendSleepBlock: @convention(block) (Int, Int) -> Bool = { id, ms in
        guard !terminalEmitted else { return false }
        return io.enqueueJSON([
            "type": "sleep",
            "id": id,
            "ms": ms,
        ])
    }

    let logBlock: @convention(block) (String, String) -> Void = { level, text in
        guard logs.count < maxLogEntries else {
            logsTruncated = true
            return
        }
        let remaining = maxLogBytes - logBytes
        guard remaining > 0 else {
            logsTruncated = true
            return
        }
        var storedText = text
        if storedText.utf8.count > remaining {
            logsTruncated = true
            var acc = ""
            var used = 0
            for ch in storedText {
                let sz = String(ch).utf8.count
                if used + sz > remaining { break }
                acc.append(ch)
                used += sz
            }
            storedText = acc
        }
        logBytes += storedText.utf8.count
        logs.append(["level": level, "text": storedText])
    }

    let emitTerminalBlock: @convention(block) (String) -> Void = { payloadStr in
        guard !terminalEmitted else { return }
        guard let data = payloadStr.data(using: .utf8),
              let payload = (try? JSONSerialization.jsonObject(with: data, options: [])) as? [String: Any],
              let kind = payload["kind"] as? String else {
            emitError(code: "protocol_error", message: "Invalid terminal frame from JS runtime.")
            return
        }
        if kind == "error" {
            let rawCode = payload["code"] as? String ?? "runtime_error"
            let baseCode = fixedTerminalCodes.contains(rawCode) ? rawCode : "runtime_error"
            let message = payload["message"] as? String ?? "browser_repl script failed."
            var wireCode = baseCode
            if baseCode == "runtime_error",
               let tool = payload["tool"] as? String,
               let subcallCode = payload["subcallCode"] as? String,
               allowedToolNames.contains(tool),
               mcpErrorCodes.contains(subcallCode) {
                wireCode = "runtime_error:\(tool):\(subcallCode)"
            }
            emitError(code: wireCode, message: message)
            return
        }
        guard kind == "result",
              let resultStateStr = payload["stateJson"] as? String,
              let resultValueStr = payload["valueJson"] as? String else {
            emitError(code: "protocol_error", message: "Malformed result payload from JS runtime.")
            return
        }
        let stateUTF8 = Data(resultStateStr.utf8)
        if stateUTF8.count > maxStateBytes {
            emitError(code: "invalid_state", message: "REPL state exceeds the \(maxStateBytes)-byte limit.")
            return
        }
        guard let parsedState = (try? JSONSerialization.jsonObject(with: stateUTF8, options: [])) as? [String: Any] else {
            emitError(code: "invalid_state", message: "REPL state is not a valid JSON object.")
            return
        }
        let hasValue = (payload["hasValue"] as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false
        let parsedValue: Any
        if hasValue {
            guard let val = try? JSONSerialization.jsonObject(with: Data(resultValueStr.utf8), options: [.fragmentsAllowed]) else {
                emitError(code: "invalid_result", message: "REPL return value is not valid JSON.")
                return
            }
            parsedValue = val
        } else {
            parsedValue = NSNull()
        }

        terminalEmitted = true
        let frame: [String: Any] = [
            "type": "result",
            "hasValue": hasValue,
            "value": parsedValue,
            "state": parsedState,
            "logs": logs,
            "logsTruncated": logsTruncated,
        ]
        if !io.enqueueJSON(frame) {
            terminalEmitted = false
            emitError(code: "invalid_result", message: "REPL result exceeded IPC transport size limit.")
        }
    }

    context.setObject(sendCallBlock, forKeyedSubscript: "__replSendCall" as NSString)
    context.setObject(sendSleepBlock, forKeyedSubscript: "__replSendSleep" as NSString)
    context.setObject(logBlock, forKeyedSubscript: "__replLog" as NSString)
    context.setObject(emitTerminalBlock, forKeyedSubscript: "__replEmitTerminal" as NSString)

    guard let controller = context.evaluateScript(replBootstrapSource),
          !controller.isUndefined,
          uncaughtException == nil else {
        emitError(code: "runtime_error", message: uncaughtException ?? "Failed to initialize REPL runtime.")
        io.flushAllAndExit(0)
    }

    _ = controller.invokeMethod("start", withArguments: [code, argsJson, stateJson, toolsJson, limitsJson])
    if let ex = uncaughtException {
        emitError(code: "runtime_error", message: ex)
        io.flushAllAndExit(0)
    }
    _ = controller.invokeMethod("checkState", withArguments: [])
    if let ex = uncaughtException {
        emitError(code: "runtime_error", message: ex)
        io.flushAllAndExit(0)
    }

    // Main non-blocking poll(2) loop until terminal frame is emitted.
    while !terminalEmitted {
        while let line = io.popLine(), !terminalEmitted {
            guard let msg = (try? JSONSerialization.jsonObject(with: line, options: [])) as? [String: Any],
                  replCheckDepth(msg, depth: 0, maxDepth: 40),
                  let type = msg["type"] as? String else {
                emitError(code: "protocol_error", message: "Received malformed IPC message from parent.")
                break
            }
            if type == "call_result", let id = (msg["id"] as? NSNumber)?.intValue,
               let lineStr = String(data: line, encoding: .utf8) {
                _ = controller.invokeMethod("resolveCall", withArguments: [id, lineStr])
            } else if type == "sleep_result", let id = (msg["id"] as? NSNumber)?.intValue,
                      let lineStr = String(data: line, encoding: .utf8) {
                _ = controller.invokeMethod("resolveSleep", withArguments: [id, lineStr])
            } else {
                emitError(code: "protocol_error", message: "Unexpected IPC message type '\(type)'.")
                break
            }
            if let ex = uncaughtException {
                emitError(code: "runtime_error", message: ex)
                break
            }
            _ = controller.invokeMethod("checkState", withArguments: [])
            if let ex = uncaughtException {
                emitError(code: "runtime_error", message: ex)
                break
            }
        }
        if terminalEmitted { break }
        if io.stdinEOF {
            emitError(code: "protocol_error", message: "Parent closed IPC transport unexpectedly.")
            break
        }
        if !io.pollStep(readStdin: true) {
            if let limitErr = io.readLimitError, !io.stdoutBroken {
                emitError(code: "ipc_limit_exceeded", message: limitErr)
                break
            }
            Darwin._exit(1)
        }
    }

    io.flushAllAndExit(0)
}

// MARK: - Entrypoint

if CommandLine.arguments.count >= 2 && CommandLine.arguments[1] == "--mcp-repl" {
    runMCPRepl()
} else if CommandLine.arguments.count >= 2 && CommandLine.arguments[1] == "--worker" {
    runPluginWorker()
} else if CommandLine.arguments.count == 1 {
    runLiveFolderPlugin()
} else {
    Darwin._exit(1)
}
