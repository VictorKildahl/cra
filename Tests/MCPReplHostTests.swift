import Foundation
import Darwin

@main
struct MCPReplHostTests {
    @_silgen_name("sandbox_check")
    private static func sandbox_check(_ pid: pid_t, _ operation: UnsafePointer<CChar>?, _ type: Int32) -> Int32

    private static var executable: URL!

    static func main() throws {
        guard CommandLine.arguments.count >= 2 else {
            fatalError("Usage: mcp-repl-host-tests <CraPluginHost>")
        }
        executable = URL(fileURLWithPath: CommandLine.arguments[1])

        try testChainedAwaitAndState()
        try testOutOfOrderPromiseAll()
        try testSyncThrowAndRejectedPromise()
        try testCustomThenable()
        try testMicrotaskSpawnedCalls()
        try testUnsettledPromise()
        try testUnawaitedPendingCalls()
        try testInvalidStateRejections()
        try testWebAssemblyDeletedAndBridgeHidden()
        try testSandboxDenied()
        try testInfiniteLoopSIGKILLTimeout()
        try testRunawayAllocationFootprintKill()
        try testParentDeathKqueueSelfExit()
        try testCallRawNonThrowingFailureShape()
        try testHelpAllowlistFiltering()
        try testExplicitTabLifecycleAndNoWithTab()
        try testBidirectionalLargePayloadNonDeadlock()
        try testOversizedCallResultFailsOnlyThatCall()
        try testConsoleBoundsAndSleepAndCommitRace()
        try testImmediateReleaseOnExitDoesNotTrapSuspendedWriteSource()
        try testPrototypeAndGlobalTamperingHardening()
        try testOversizedResultReturnsInvalidResultAndSequentialOwnerLock()
        try testPeerDisconnectWatchdog()
        try testFourSlotAdmissionReclamationStress()
        try testOversizedSubcallRejectsImmediatelyWithIPCError()
        try testFreezeContractStateConstCallRawValidationAndCumulativeReceiveCap()
        try testErrorDiagnosticsHintsAndAccurateLineNumbers()
        try testConcurrentLargeScreenshotsAndEnvelopeLimit()
        try testReturnedImageCapAndDeduplication()
        try testStaleStateHandlesAndFabricatedHandlesRejected()
        try testUnreferencedSaveToFileAndErrorDiscard()
        try testUncaughtCallFailureNamesItsTool()
        try testConsoleInfoAndDebug()

        print("MCP REPL host tests passed (33 suites)")
    }

    // MARK: - Helper runner

    private struct RunResult {
        let outcome: MCPReplRunOutcome
        let reaped: Bool
        let elapsedMs: Double
    }

    private static func runScript(
        code: String,
        args: [String: Any] = [:],
        state: [String: Any] = [:],
        disabledTools: Set<String> = [],
        timeoutMs: Int = 10_000,
        maxFootprintBytes: UInt64 = MCPReplLimits.sampledFootprintThresholdBytes,
        watchdogIntervalMs: Int = 50,
        onSubcall: @escaping (MCPReplSubcallRequest, @escaping (MCPReplSubcallResponse) -> Void) -> Void = { req, done in
            done(.failure(code: "failed", message: "Unexpected subcall \(req.tool)"))
        }
    ) throws -> RunResult {
        let terminalSem = DispatchSemaphore(value: 0)
        let reapSem = DispatchSemaphore(value: 0)
        var capturedOutcome: MCPReplRunOutcome?
        let outcomeLock = NSLock()
        let startNs = DispatchTime.now().uptimeNanoseconds

        let config = MCPReplStartConfiguration(
            executable: executable,
            code: code,
            args: args,
            state: state,
            helpCatalog: MCPReplToolCatalog.helpCatalog(disabledTools: disabledTools),
            timeoutMs: timeoutMs,
            maxFootprintBytes: maxFootprintBytes,
            watchdogIntervalMs: watchdogIntervalMs
        )
        var procRef: MCPReplProcess?
        let process = MCPReplProcess(
            configuration: config,
            onSubcall: onSubcall,
            onTerminal: { outcome in
                if outcome.reason == .completed {
                    guard procRef?.tryBeginCommit() == true else { return }
                    procRef?.finishCommit()
                }
                outcomeLock.lock()
                if capturedOutcome == nil {
                    capturedOutcome = outcome
                    outcomeLock.unlock()
                    terminalSem.signal()
                } else {
                    outcomeLock.unlock()
                }
            },
            onReaped: {
                reapSem.signal()
            }
        )
        procRef = process
        try process.start()

        let waitRes = terminalSem.wait(timeout: .now() + .seconds(15))
        precondition(waitRes == .success, "Timed out waiting for terminal REPL outcome")
        let reapRes = reapSem.wait(timeout: .now() + .seconds(5))
        precondition(reapRes == .success, "Timed out waiting for helper process to be reaped")
        precondition(process.isReaped, "Helper process must be marked reaped")

        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000.0
        outcomeLock.lock()
        let outcome = capturedOutcome!
        outcomeLock.unlock()
        return RunResult(outcome: outcome, reaped: process.isReaped, elapsedMs: elapsedMs)
    }

    // MARK: - 1. Chained await, args freeze, state persistence, console

    private static func testChainedAwaitAndState() throws {
        var seenOrder: [String] = []
        let res = try runScript(
            code: """
            console.log("starting", args.prefix);
            let argsFrozen = Object.isFrozen(args) && Object.isFrozen(args.nested);
            const tabs = await cra.tabs_list({});
            const first = tabs.tabs[0].tabId;
            const page = await cra.page_read({ tabId: first });
            state.count = (state.count || 0) + 1;
            state.lastTitle = page.title;
            console.warn("done", page.title);
            return { argsFrozen, title: page.title, count: state.count };
            """,
            args: ["prefix": "hello", "nested": ["k": 1]],
            state: ["count": 4]
        ) { req, done in
            seenOrder.append(req.tool)
            switch req.tool {
            case "tabs_list":
                done(.success(["tabs": [["tabId": "tab-1"]]]))
            case "page_read":
                precondition(req.arguments["tabId"] as? String == "tab-1")
                done(.success(["title": "Order Summary"]))
            default:
                done(.failure(code: "failed", message: "Unexpected \(req.tool)"))
            }
        }
        precondition(res.outcome.reason == .completed, "Expected completed, got \(res.outcome.reason)")
        precondition(seenOrder == ["tabs_list", "page_read"])
        let val = res.outcome.value as? [String: Any]
        precondition(val?["argsFrozen"] as? Bool == true)
        precondition(val?["title"] as? String == "Order Summary")
        precondition((val?["count"] as? NSNumber)?.intValue == 5)
        let savedState = try JSONSerialization.jsonObject(with: res.outcome.stateData!) as? [String: Any]
        precondition((savedState?["count"] as? NSNumber)?.intValue == 5)
        precondition(savedState?["lastTitle"] as? String == "Order Summary")
        precondition(res.outcome.logs.count == 2)
        precondition(res.outcome.logs[0] == MCPReplLogEntry(level: "log", text: "starting hello"))
        precondition(res.outcome.logs[1] == MCPReplLogEntry(level: "warn", text: "done Order Summary"))
    }

    // MARK: - 2. Out-of-order Promise.all

    private static func testOutOfOrderPromiseAll() throws {
        let queue = DispatchQueue(label: "test.promise.all")
        var pending: [(MCPReplSubcallRequest, (MCPReplSubcallResponse) -> Void)] = []
        let res = try runScript(
            code: """
            const results = await Promise.all([
                cra.page_read({ tabId: "t1" }),
                cra.page_read({ tabId: "t2" }),
                cra.page_read({ tabId: "t3" }),
            ]);
            return results.map(r => r.label);
            """
        ) { req, done in
            queue.async {
                pending.append((req, done))
                if pending.count == 3 {
                    // Reply strictly out of order: 3rd, 1st, 2nd!
                    let ordered = [pending[2], pending[0], pending[1]]
                    for (itemReq, itemDone) in ordered {
                        let tab = itemReq.arguments["tabId"] as? String ?? ""
                        itemDone(.success(["label": "resp-\(tab)"]))
                    }
                }
            }
        }
        precondition(res.outcome.reason == .completed, "Expected completed, got \(res.outcome.reason)")
        precondition(res.outcome.value as? [String] == ["resp-t1", "resp-t2", "resp-t3"])
    }

    // MARK: - 3. Sync throw, rejected Promise, syntax error

    private static func testSyncThrowAndRejectedPromise() throws {
        let syncRes = try runScript(code: "throw new Error('sync boom');")
        if case .scriptError(let code, let msg) = syncRes.outcome.reason {
            precondition(code == "runtime_error" && msg.contains("sync boom"))
        } else {
            fatalError("Expected runtime_error for sync throw, got \(syncRes.outcome.reason)")
        }

        let rejRes = try runScript(code: "return Promise.reject(new Error('async boom'));")
        if case .scriptError(let code, let msg) = rejRes.outcome.reason {
            precondition(code == "runtime_error" && msg.contains("async boom"))
        } else {
            fatalError("Expected runtime_error for rejected promise, got \(rejRes.outcome.reason)")
        }

        let syntaxRes = try runScript(code: "const = ;")
        if case .scriptError(let code, _) = syntaxRes.outcome.reason {
            precondition(code == "syntax_error")
        } else {
            fatalError("Expected syntax_error, got \(syntaxRes.outcome.reason)")
        }
    }

    // MARK: - 4. Custom thenable

    private static func testCustomThenable() throws {
        let okRes = try runScript(code: """
            return {
                then(resolve) { resolve({ fromThenable: 42 }); }
            };
            """)
        precondition(okRes.outcome.reason == .completed, "Expected custom thenable to resolve, got \(okRes.outcome.reason)")
        let val = okRes.outcome.value as? [String: Any]
        precondition((val?["fromThenable"] as? NSNumber)?.intValue == 42)

        let failRes = try runScript(code: """
            return {
                then(_resolve, reject) { reject(new Error('thenable rejected')); }
            };
            """)
        if case .scriptError(let code, let msg) = failRes.outcome.reason {
            precondition(code == "runtime_error" && msg.contains("thenable rejected"))
        } else {
            fatalError("Expected runtime_error for rejecting thenable, got \(failRes.outcome.reason)")
        }

        let hangingThenable = try runScript(code: "return { then() {} };")
        if case .scriptError(let code, _) = hangingThenable.outcome.reason {
            precondition(code == "unsettled_promise")
        } else {
            fatalError("Expected unsettled_promise for hanging thenable, got \(hangingThenable.outcome.reason)")
        }
    }

    // MARK: - 5. Microtask-spawned cra.*

    private static func testMicrotaskSpawnedCalls() throws {
        let awaited = try runScript(
            code: "return await Promise.resolve().then(() => cra.tabs_list({}));"
        ) { req, done in
            precondition(req.tool == "tabs_list")
            done(.success(["count": 3]))
        }
        precondition(awaited.outcome.reason == .completed)
        let val = awaited.outcome.value as? [String: Any]
        precondition((val?["count"] as? NSNumber)?.intValue == 3)

        let unawaited = try runScript(
            code: """
            Promise.resolve().then(() => cra.tabs_list({}));
            return "returned-too-early";
            """
        ) { _, _ in
            // Intentionally never answer; script already resolved with pending call!
        }
        if case .scriptError(let code, _) = unawaited.outcome.reason {
            precondition(code == "unawaited_calls", "Expected unawaited_calls, got \(code)")
        } else {
            fatalError("Expected unawaited_calls for microtask-spawned unawaited call, got \(unawaited.outcome.reason)")
        }
    }

    // MARK: - 6. Unsettled Promise

    private static func testUnsettledPromise() throws {
        let res = try runScript(code: "return new Promise(() => {});")
        if case .scriptError(let code, _) = res.outcome.reason {
            precondition(code == "unsettled_promise", "Expected unsettled_promise, got \(code)")
        } else {
            fatalError("Expected unsettled_promise, got \(res.outcome.reason)")
        }
    }

    // MARK: - 7. Unawaited pending calls & sleeps

    private static func testUnawaitedPendingCalls() throws {
        let callRes = try runScript(
            code: """
            cra.tabs_list({});
            return "early";
            """
        ) { _, _ in }
        if case .scriptError(let code, _) = callRes.outcome.reason {
            precondition(code == "unawaited_calls", "Expected unawaited_calls, got \(code)")
        } else {
            fatalError("Expected unawaited_calls, got \(callRes.outcome.reason)")
        }

        let sleepRes = try runScript(
            code: """
            cra.sleep(5000);
            return "early";
            """
        )
        if case .scriptError(let code, _) = sleepRes.outcome.reason {
            precondition(code == "unawaited_calls", "Expected unawaited_calls for unawaited sleep, got \(code)")
        } else {
            fatalError("Expected unawaited_calls for unawaited sleep, got \(sleepRes.outcome.reason)")
        }
    }

    // MARK: - 8. Invalid state rejections (cyclic, Map, Set, BigInt, NaN, Infinity, function, Symbol, toJSON)

    private static func testInvalidStateRejections() throws {
        let badScripts: [(String, String)] = [
            ("cyclic", "const a = {}; a.self = a; state.a = a; return 1;"),
            ("Map", "state.m = new Map([['k', 1]]); return 1;"),
            ("Set", "state.s = new Set([1, 2]); return 1;"),
            ("BigInt", "state.b = 123n; return 1;"),
            ("NaN", "state.n = NaN; return 1;"),
            ("Infinity", "state.i = Infinity; return 1;"),
            ("function", "state.f = () => 1; return 1;"),
            ("Symbol value", "state.sym = Symbol('x'); return 1;"),
            ("Symbol key", "state[Symbol('k')] = 1; return 1;"),
            ("Date", "state.d = new Date(); return 1;"),
            ("getter", "Object.defineProperty(state, 'g', { enumerable: true, get() { return 1; } }); return 1;"),
        ]
        for (label, script) in badScripts {
            let res = try runScript(code: script)
            if case .scriptError(let code, _) = res.outcome.reason {
                precondition(code == "invalid_state", "\(label): expected invalid_state, got \(code)")
            } else {
                fatalError("\(label): expected invalid_state, got \(res.outcome.reason)")
            }
        }

        // Verify Object.prototype.toJSON tampering does NOT corrupt plain-JSON serialization.
        let toJSONRes = try runScript(code: """
            Object.prototype.toJSON = () => "pwned";
            state.clean = { ok: true };
            return { real: 7 };
            """)
        precondition(toJSONRes.outcome.reason == .completed, "toJSON tampering caused: \(toJSONRes.outcome.reason)")
        let savedState = try JSONSerialization.jsonObject(with: toJSONRes.outcome.stateData!) as? [String: Any]
        let clean = savedState?["clean"] as? [String: Any]
        precondition(clean?["ok"] as? Bool == true)
        let toJSONVal = toJSONRes.outcome.value as? [String: Any]
        precondition((toJSONVal?["real"] as? NSNumber)?.intValue == 7)
    }

    // MARK: - 9. WebAssembly deleted & native bridge hidden

    private static func testWebAssemblyDeletedAndBridgeHidden() throws {
        let res = try runScript(code: """
            return {
                wasmType: typeof WebAssembly,
                wasmInGlobal: ("WebAssembly" in globalThis),
                hasSendCall: ("__replSendCall" in globalThis),
                hasSendSleep: ("__replSendSleep" in globalThis),
                hasLog: ("__replLog" in globalThis),
                hasEmit: ("__replEmitTerminal" in globalThis),
                craFrozen: Object.isFrozen(cra),
                argsFrozen: Object.isFrozen(args),
            };
            """)
        precondition(res.outcome.reason == .completed)
        let val = res.outcome.value as? [String: Any]
        precondition(val?["wasmType"] as? String == "undefined")
        precondition(val?["wasmInGlobal"] as? Bool == false)
        precondition(val?["hasSendCall"] as? Bool == false)
        precondition(val?["hasSendSleep"] as? Bool == false)
        precondition(val?["hasLog"] as? Bool == false)
        precondition(val?["hasEmit"] as? Bool == false)
        precondition(val?["craFrozen"] as? Bool == true)
        precondition(val?["argsFrozen"] as? Bool == true)
    }

    // MARK: - 10. Sandbox file / network / exec denied

    private static func testSandboxDenied() throws {
        var childPID: pid_t = 0
        let paused = DispatchSemaphore(value: 0)
        let releaseSubcall = DispatchSemaphore(value: 0)
        let terminalSem = DispatchSemaphore(value: 0)
        let reapSem = DispatchSemaphore(value: 0)

        let config = MCPReplStartConfiguration(
            executable: executable,
            code: "return await cra.tabs_list({});",
            helpCatalog: MCPReplToolCatalog.helpCatalog(disabledTools: []),
            timeoutMs: 10_000
        )
        var procRef: MCPReplProcess?
        let process = MCPReplProcess(
            configuration: config,
            onSubcall: { _, done in
                childPID = procRef?.processIdentifier ?? 0
                paused.signal()
                _ = releaseSubcall.wait(timeout: .now() + .seconds(5))
                done(.success(["ok": true]))
            },
            onTerminal: { outcome in
                if outcome.reason == .completed {
                    if procRef?.tryBeginCommit() == true { procRef?.finishCommit() }
                }
                terminalSem.signal()
            },
            onReaped: { reapSem.signal() }
        )
        procRef = process
        try process.start()

        precondition(paused.wait(timeout: .now() + .seconds(5)) == .success, "Helper never reached subcall")
        precondition(childPID > 0, "Helper PID missing")
        precondition(sandbox_check(childPID, nil, 0) != 0, "REPL helper must be sandboxed")
        for op in ["file-read-data", "file-read-metadata", "file-write-data", "network-outbound", "network-inbound",
                   "process-exec", "process-fork", "mach-lookup", "mach-register", "sysctl-write"] {
            precondition(sandbox_check(childPID, op, 0) != 0, "REPL helper must be denied \(op)")
        }
        releaseSubcall.signal()
        precondition(terminalSem.wait(timeout: .now() + .seconds(5)) == .success)
        precondition(reapSem.wait(timeout: .now() + .seconds(5)) == .success)
    }

    // MARK: - 11. while(true){} SIGKILL timeout

    private static func testInfiniteLoopSIGKILLTimeout() throws {
        let res = try runScript(
            code: "while (true) {}",
            timeoutMs: 300,
            watchdogIntervalMs: 30
        )
        precondition(res.outcome.reason == .timedOut, "Expected timedOut, got \(res.outcome.reason)")
        precondition(res.elapsedMs < 3_000, "Infinite loop timeout took too long: \(res.elapsedMs) ms")
        precondition(res.reaped, "Timed-out helper must be reaped")
    }

    // MARK: - 12. Runaway allocation sampled footprint kill

    private static func testRunawayAllocationFootprintKill() throws {
        let res = try runScript(
            code: """
            const chunks = [];
            while (true) {
                const buf = new Uint8Array(4 * 1024 * 1024);
                for (let i = 0; i < buf.length; i += 4096) buf[i] = 1;
                chunks.push(buf);
            }
            """,
            timeoutMs: 10_000,
            maxFootprintBytes: MCPReplLimits.sampledFootprintThresholdBytes,
            watchdogIntervalMs: 30
        )
        if case .memoryLimitExceeded(let bytes) = res.outcome.reason {
            precondition(bytes > MCPReplLimits.sampledFootprintThresholdBytes)
        } else {
            fatalError("Expected memoryLimitExceeded, got \(res.outcome.reason)")
        }
        precondition(res.reaped)
    }

    // MARK: - 13. Parent-death kqueue self-exit

    private static func testParentDeathKqueueSelfExit() throws {
        // Spawn an intermediate parent process that spawns `CraPluginHost --mcp-repl --ppid <parentPid>`
        // inheriting a stdin pipe whose write end stays OPEN in THIS Swift test driver.
        // Then SIGKILL the intermediate parent while keeping the stdin pipe open: CraPluginHost sees NO
        // stdin EOF and can ONLY self-exit via its kqueue EVFILT_PROC / NOTE_EXIT watchdog.
        let pythonCode = """
        import os, subprocess, sys, time
        exe = sys.argv[1]
        p = subprocess.Popen([exe, "--mcp-repl", "--ppid", str(os.getpid())],
                             stdin=sys.stdin, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        line = p.stdout.readline()
        assert b'"call"' in line, f"expected call frame, got {line!r}"
        print(p.pid, flush=True)
        time.sleep(60)
        """
        let helperStdinPipe = Pipe()
        let outPipe = Pipe()
        let parent = Process()
        parent.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        parent.arguments = ["-c", pythonCode, executable.path]
        parent.standardInput = helperStdinPipe.fileHandleForReading
        parent.standardOutput = outPipe
        parent.standardError = FileHandle.nullDevice
        try parent.run()
        // Keep helperStdinPipe.fileHandleForWriting OPEN across parent SIGKILL so CraPluginHost never sees EOF.
        defer {
            try? helperStdinPipe.fileHandleForWriting.close()
            if parent.isRunning { Darwin.kill(parent.processIdentifier, SIGKILL) }
            while Darwin.waitpid(parent.processIdentifier, nil, 0) < 0 && errno == EINTR {}
        }

        let startFrame: [String: Any] = [
            "type": "start",
            "code": "return await cra.tabs_list({});",
            "args": [:],
            "state": [:],
            "tools": [["name": "tabs_list", "description": "", "required": [], "parameters": [:], "readOnly": true]],
            "maxCalls": 10, "maxConcurrentSleeps": 2, "maxSleepMs": 1000,
            "maxLogEntries": 10, "maxLogBytes": 1024, "maxStateBytes": 4096, "maxPayloadDepth": 32,
        ]
        var startData = try JSONSerialization.data(withJSONObject: startFrame, options: [.sortedKeys])
        startData.append(0x0A)
        helperStdinPipe.fileHandleForWriting.write(startData)

        var lineData = Data()
        while !lineData.contains(0x0A) {
            let chunk = outPipe.fileHandleForReading.availableData
            precondition(!chunk.isEmpty, "Intermediate parent exited before printing CraPluginHost PID")
            lineData.append(chunk)
        }
        let pidStr = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hostPID = pid_t(pidStr), hostPID > 1 else {
            fatalError("Invalid child PID from intermediate parent: '\(pidStr)'")
        }

        // Verify child is alive and sandboxed before killing its parent.
        precondition(Darwin.kill(hostPID, 0) == 0, "CraPluginHost should be alive")
        precondition(sandbox_check(hostPID, nil, 0) != 0, "CraPluginHost should be sandboxed")

        // SIGKILL the intermediate parent while stdin write-end remains open in this process.
        Darwin.kill(parent.processIdentifier, SIGKILL)
        while Darwin.waitpid(parent.processIdentifier, nil, 0) < 0 && errno == EINTR {}

        let deadline = DispatchTime.now().uptimeNanoseconds + 3_000_000_000
        var exited = false
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if Darwin.kill(hostPID, 0) == -1 && errno == ESRCH {
                exited = true
                break
            }
            usleep(20_000)
        }
        if !exited {
            Darwin.kill(hostPID, SIGKILL)
            fatalError("CraPluginHost (pid \(hostPID)) did not self-exit via kqueue NOTE_EXIT with stdin still open")
        }
    }

    // MARK: - 14. cra.callRaw non-throwing failure shape

    private static func testCallRawNonThrowingFailureShape() throws {
        let res = try runScript(
            code: """
            const rawFail = await cra.callRaw("page_read", { tabId: "missing" });
            const rawOk = await cra.callRaw("tabs_list", {});
            let caughtCode = null;
            try {
                await cra.page_read({ tabId: "missing" });
            } catch (err) {
                caughtCode = err.code;
            }
            return { rawFail, rawOk, caughtCode };
            """
        ) { req, done in
            if req.tool == "page_read" {
                done(.failure(code: "tab_unavailable", message: "No tab with that tabId"))
            } else {
                done(.success(["tabs": []]))
            }
        }
        precondition(res.outcome.reason == .completed)
        let val = res.outcome.value as? [String: Any]
        let rawFail = val?["rawFail"] as? [String: Any]
        let errObj = rawFail?["error"] as? [String: Any]
        precondition(rawFail?["ok"] as? Bool == false)
        precondition(errObj?["code"] as? String == "tab_unavailable")
        precondition(errObj?["message"] as? String == "No tab with that tabId")
        let rawOk = val?["rawOk"] as? [String: Any]
        precondition(rawOk?["ok"] as? Bool == true)
        precondition(val?["caughtCode"] as? String == "tab_unavailable")
    }

    // MARK: - 15. cra.help allowlist filtering

    private static func testHelpAllowlistFiltering() throws {
        let res = try runScript(
            code: """
            const list = cra.help();
            const names = list.map(t => t.name);
            const shot = cra.help("page_screenshot");
            const hdr = cra.help("browser_headers");
            const tabs = cra.help("tabs_list");
            const batch = cra.help("page_batch");
            const evalHelp = cra.help("page_evaluate");
            return {
                count: names.length,
                catalogOmitsSchema: list.every(t => !("inputSchema" in t)),
                hasTabsList: names.includes("tabs_list"),
                hasFolderCreate: names.includes("folder_create"),
                hasPagePdf: names.includes("page_pdf"),
                hasPageDownload: names.includes("page_download"),
                hasBatch: names.includes("page_batch"),
                hasRepl: names.includes("browser_repl"),
                hasHandoff: names.includes("tab_handoff"),
                hasUpload: names.includes("page_upload"),
                hasEvaluate: names.includes("page_evaluate"),
                hasHistory: names.includes("history_search"),
                shotHasSaveToFile: !!(shot && shot.parameters && ("saveToFile" in shot.parameters)),
                shotReadOnly: shot ? shot.readOnly : null,
                tabsReadOnly: tabs ? tabs.readOnly : null,
                hdrHasActionEnum: !!(hdr && hdr.inputSchema && hdr.inputSchema.properties && hdr.inputSchema.properties.action && Array.isArray(hdr.inputSchema.properties.action.enum)),
                batchIsNull: batch === null,
                evalIsNull: evalHelp === null,
                evalPropUndefined: typeof cra.page_evaluate === "undefined",
                withTabUndefined: typeof cra.withTab === "undefined",
            };
            """,
            disabledTools: ["page_evaluate", "history_search"]
        )
        precondition(res.outcome.reason == .completed)
        let val = res.outcome.value as? [String: Any]
        precondition((val?["count"] as? NSNumber)?.intValue == 36) // 38 allowed - 2 disabled
        precondition(val?["catalogOmitsSchema"] as? Bool == true)
        precondition(val?["hasTabsList"] as? Bool == true)
        precondition(val?["hasFolderCreate"] as? Bool == true)
        precondition(val?["hasPagePdf"] as? Bool == true)
        precondition(val?["hasPageDownload"] as? Bool == true)
        precondition(val?["hasBatch"] as? Bool == false)
        precondition(val?["hasRepl"] as? Bool == false)
        precondition(val?["hasHandoff"] as? Bool == false)
        precondition(val?["hasUpload"] as? Bool == false)
        precondition(val?["hasEvaluate"] as? Bool == false)
        precondition(val?["hasHistory"] as? Bool == false)
        precondition(val?["shotHasSaveToFile"] as? Bool == true)
        precondition(val?["shotReadOnly"] as? Bool == false)
        precondition(val?["tabsReadOnly"] as? Bool == true)
        precondition(val?["hdrHasActionEnum"] as? Bool == true)
        precondition(val?["batchIsNull"] as? Bool == true)
        precondition(val?["evalIsNull"] as? Bool == true)
        precondition(val?["evalPropUndefined"] as? Bool == true)
        precondition(val?["withTabUndefined"] as? Bool == true)
    }

    // MARK: - 16. Explicit tab_open / try-finally tab_close lifecycle & no cra.withTab sugar

    private static func testExplicitTabLifecycleAndNoWithTab() throws {
        var calls: [(tool: String, windowless: Bool)] = []
        let okRes = try runScript(
            code: """
            if (typeof cra.withTab !== "undefined") throw new Error("withTab must not exist");
            const { tabId } = await cra.tab_open({ url: "https://example.test/page", windowless: true });
            try {
                const read = await cra.page_read({ tabId });
                return { tabId, text: read.text };
            } finally {
                await cra.tab_close({ tabId });
            }
            """
        ) { req, done in
            let windowless = (req.arguments["windowless"] as? Bool) ?? false
            calls.append((req.tool, windowless))
            switch req.tool {
            case "tab_open":
                done(.success(["tabId": "tab-123"]))
            case "page_read":
                done(.success(["text": "hello"]))
            case "tab_close":
                precondition(req.arguments["tabId"] as? String == "tab-123")
                done(.success(["closed": true]))
            default:
                done(.failure(code: "failed", message: "Unexpected \(req.tool)"))
            }
        }
        precondition(okRes.outcome.reason == .completed)
        precondition(calls.count == 3)
        precondition(calls[0].tool == "tab_open" && calls[0].windowless == true)
        precondition(calls[1].tool == "page_read")
        precondition(calls[2].tool == "tab_close")

        var errCalls: [String] = []
        let errRes = try runScript(
            code: """
            const { tabId } = await cra.tab_open({ url: "https://example.test/err", windowless: true, clean: true });
            try {
                throw new Error("inside try " + tabId);
            } finally {
                await cra.tab_close({ tabId });
            }
            """
        ) { req, done in
            errCalls.append(req.tool)
            if req.tool == "tab_open" {
                precondition(req.arguments["windowless"] as? Bool == true)
                precondition(req.arguments["clean"] as? Bool == true)
                done(.success(["tabId": "tab-err-1"]))
            } else if req.tool == "tab_close" {
                precondition(req.arguments["tabId"] as? String == "tab-err-1")
                done(.success(["closed": true]))
            }
        }
        if case .scriptError(let code, let msg) = errRes.outcome.reason {
            precondition(code == "runtime_error" && msg.contains("inside try tab-err-1"))
        } else {
            fatalError("Expected runtime_error, got \(errRes.outcome.reason)")
        }
        precondition(errCalls == ["tab_open", "tab_close"])
    }

    // MARK: - 17. Bidirectional large-payload non-deadlock

    /// A result over the pipe's 1 MiB line fails its call, and the script goes on.
    private static func testOversizedCallResultFailsOnlyThatCall() throws {
        let res = try runScript(
            code: """
            let code = null;
            try { await cra.page_screenshot({ tabId: "t" }); } catch (e) { code = e.code; }
            const tabs = await cra.tabs_list();
            return { code, tabs: tabs.n };
            """
        ) { req, done in
            done(.success(req.tool == "tabs_list" ? ["n": 2] : ["data": String(repeating: "x", count: 1_200_000)]))
        }
        precondition(res.outcome.reason == .completed, "\(res.outcome.reason)")
        let value = res.outcome.value as? [String: Any]
        precondition(value?["code"] as? String == "result_too_large" && value?["tabs"] as? Int == 2)
    }

    private static func testBidirectionalLargePayloadNonDeadlock() throws {
        // 4 concurrent calls each sending ~200 KiB request AND receiving ~200 KiB response simultaneously
        // (far exceeding the 64 KiB macOS pipe buffer in both directions).
        let responseBlob = String(repeating: "R", count: 200_000)
        let res = try runScript(
            code: """
            const reqBlob = "Q".repeat(200000);
            const results = await Promise.all([
                cra.page_fill({ tabId: "t1", selector: "#a", text: reqBlob }),
                cra.page_fill({ tabId: "t2", selector: "#b", text: reqBlob }),
                cra.page_fill({ tabId: "t3", selector: "#c", text: reqBlob }),
                cra.page_fill({ tabId: "t4", selector: "#d", text: reqBlob }),
            ]);
            return results.map(r => r.echoLen + ":" + r.blob.length);
            """,
            timeoutMs: 15_000
        ) { req, done in
            let text = req.arguments["text"] as? String ?? ""
            DispatchQueue.global().async {
                done(.success(["echoLen": text.count, "blob": responseBlob]))
            }
        }
        precondition(res.outcome.reason == .completed, "Large bidirectional IPC failed: \(res.outcome.reason)")
        precondition(res.outcome.value as? [String] == ["200000:200000", "200000:200000", "200000:200000", "200000:200000"])
    }

    // MARK: - 18. Console bounds, sleep, and tryBeginCommit vs cancel race

    private static func testConsoleBoundsAndSleepAndCommitRace() throws {
        let logRes = try runScript(code: """
            for (let i = 0; i < 150; i++) console.log("entry-" + i);
            await cra.sleep(25);
            let badSleep = false;
            try { await cra.sleep(999999); } catch (_) { badSleep = true; }
            return { badSleep };
            """)
        precondition(logRes.outcome.reason == .completed)
        precondition(logRes.outcome.logs.count == MCPReplLimits.maxLogEntries)
        precondition(logRes.outcome.logsTruncated == true)
        let val = logRes.outcome.value as? [String: Any]
        precondition(val?["badSleep"] as? Bool == true)

        // Verify tryBeginCommit() wins over cancel(reason:) once commit begins.
        let sem = DispatchSemaphore(value: 0)
        let reapSem = DispatchSemaphore(value: 0)
        var terminalCount = 0
        let lock = NSLock()
        let config = MCPReplStartConfiguration(executable: executable, code: "return 1;", timeoutMs: 5_000)
        var proc: MCPReplProcess?
        let p = MCPReplProcess(
            configuration: config,
            onSubcall: { _, done in done(.success(nil)) },
            onTerminal: { outcome in
                lock.lock()
                terminalCount += 1
                lock.unlock()
                if outcome.reason == .completed {
                    precondition(proc?.tryBeginCommit() == true)
                    // Concurrent cancel after commit began must NOT fire onTerminal again.
                    proc?.cancel(message: "late cancel")
                    proc?.finishCommit()
                }
                sem.signal()
            },
            onReaped: { reapSem.signal() }
        )
        proc = p
        try p.start()
        precondition(sem.wait(timeout: .now() + .seconds(5)) == .success)
        precondition(reapSem.wait(timeout: .now() + .seconds(5)) == .success)
        lock.lock()
        precondition(terminalCount == 1, "Single-winner violation: onTerminal fired \(terminalCount) times")
        lock.unlock()
    }

    // MARK: - 19. Immediate release on exit must never SIGTRAP suspended writeSource

    private static func testImmediateReleaseOnExitDoesNotTrapSuspendedWriteSource() throws {
        for _ in 0..<15 {
            let sem = DispatchSemaphore(value: 0)
            let reapSem = DispatchSemaphore(value: 0)
            do {
                let cfg = MCPReplStartConfiguration(executable: executable, code: "return 42;", timeoutMs: 5_000)
                var proc: MCPReplProcess?
                proc = MCPReplProcess(
                    configuration: cfg,
                    onSubcall: { _, done in done(.success(nil)) },
                    onTerminal: { outcome in
                        precondition(outcome.reason == .completed)
                        if proc?.tryBeginCommit() == true { proc?.finishCommit() }
                        proc = nil // drop caller reference immediately!
                        sem.signal()
                    },
                    onReaped: { reapSem.signal() }
                )
                try proc!.start()
                precondition(sem.wait(timeout: .now() + .seconds(5)) == .success)
                precondition(reapSem.wait(timeout: .now() + .seconds(5)) == .success)
            }
        }
    }

    // MARK: - 20. Prototype & global tampering hardening (I13)

    private static func testPrototypeAndGlobalTamperingHardening() throws {
        var sawWindowless = false
        let res = try runScript(
            code: """
            globalThis.Boolean = () => false;
            Function.prototype.call = () => { throw new Error("hijacked call"); };
            Promise.reject = () => { throw new Error("hijacked reject"); };
            const opened = await cra.tab_open({ url: "https://example.test/hardened", windowless: true });
            await cra.tab_close({ tabId: opened.tabId });
            return { tabId: opened.tabId };
            """
        ) { req, done in
            if req.tool == "tab_open" {
                sawWindowless = (req.arguments["windowless"] as? Bool) == true
                done(.success(["tabId": "hardened-tab-1"]))
            } else if req.tool == "tab_close" {
                done(.success(["closed": true]))
            }
        }
        precondition(res.outcome.reason == .completed, "Tampering test failed: \(res.outcome.reason)")
        precondition(sawWindowless == true, "tab_open arguments must remain intact under tampering")
        let val = res.outcome.value as? [String: Any]
        precondition(val?["tabId"] as? String == "hardened-tab-1")
    }

    // MARK: - 21. Oversized (> 1 MiB) result returns invalid_result & sequential owner lock release

    private static func testOversizedResultReturnsInvalidResultAndSequentialOwnerLock() throws {
        let oversized = try runScript(code: "return 'X'.repeat(1_200_000);")
        if case .scriptError(let code, _) = oversized.outcome.reason {
            precondition(code == "invalid_result", "Expected invalid_result for 1.2 MiB result, got \(code)")
        } else {
            fatalError("Expected invalid_result for 1.2 MiB result, got \(oversized.outcome.reason)")
        }

        // Verify sequential call race fix: releaseOwnerLock releases owner immediately when inFlight == 0,
        // while activeHelpers remains held until markHelperReaped.
        var admission = MCPReplAdmission()
        let owner = UUID()
        let inv1 = UUID()
        let inv2 = UUID()
        precondition(admission.admitRun(invocationID: inv1, owner: owner) == nil)
        admission.releaseOwnerLock(invocationID: inv1, owner: owner)
        precondition(admission.activeByOwner[owner] == nil, "Owner lock must release immediately when inFlight == 0")
        precondition(admission.activeHelpers.contains(inv1), "Helper slot must stay occupied until reaped")
        precondition(admission.admitRun(invocationID: inv2, owner: owner) == nil, "Sequential call from same owner must be admitted")
        admission.markHelperReaped(invocationID: inv1)
        precondition(!admission.activeHelpers.contains(inv1))
        admission.releaseOwnerLock(invocationID: inv2, owner: owner)
        admission.markHelperReaped(invocationID: inv2)
        precondition(admission.activeHelpers.isEmpty && admission.activeByOwner.isEmpty)
    }

    // MARK: - 22. Watchdog peer-disconnect termination

    private static func testPeerDisconnectWatchdog() throws {
        let aliveLock = NSLock()
        var alive = true
        let sem = DispatchSemaphore(value: 0)
        let reapSem = DispatchSemaphore(value: 0)
        var reason: MCPReplTerminationReason?

        let cfg = MCPReplStartConfiguration(
            executable: executable,
            code: "await cra.sleep(5000); return 1;",
            timeoutMs: 10_000,
            watchdogIntervalMs: 30
        )
        let p = MCPReplProcess(
            configuration: cfg,
            isPeerAlive: {
                aliveLock.lock()
                defer { aliveLock.unlock() }
                return alive
            },
            onSubcall: { _, done in done(.success(nil)) },
            onTerminal: { outcome in
                reason = outcome.reason
                sem.signal()
            },
            onReaped: { reapSem.signal() }
        )
        try p.start()
        DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(80)) {
            aliveLock.lock()
            alive = false
            aliveLock.unlock()
        }
        precondition(sem.wait(timeout: .now() + .seconds(5)) == .success)
        precondition(reapSem.wait(timeout: .now() + .seconds(5)) == .success)
        precondition(reason == .peerDisconnected, "Expected peerDisconnected, got \(String(describing: reason))")
    }

    // MARK: - 20. 4-slot admission reclamation stress test

    private static func testFourSlotAdmissionReclamationStress() throws {
        var admission = MCPReplAdmission()
        let admissionLock = NSLock()

        // Wave 1: Fill all 4 global slots; hold slot 0 with an in-flight subcall while killing it;
        // verify slot 0 is NOT reclaimed when reaped until finishSubcall() runs!
        let owners = (0..<5).map { _ in UUID() }
        let invIDs = (0..<5).map { _ in UUID() }

        for i in 0..<4 {
            precondition(admission.admitRun(invocationID: invIDs[i], owner: owners[i]) == nil)
        }
        // 5th owner must be refused while all 4 slots are occupied.
        precondition(admission.admitRun(invocationID: invIDs[4], owner: owners[4]) != nil)
        // Duplicate owner must also be refused.
        precondition(admission.admitRun(invocationID: UUID(), owner: owners[0]) != nil)

        // Spawn 4 real helpers; helper 0 blocks in a subcall.
        let slot0SubcallStarted = DispatchSemaphore(value: 0)
        let slot0Reaped = DispatchSemaphore(value: 0)
        let wave1Done = DispatchGroup()

        var procs: [MCPReplProcess] = []
        for i in 0..<4 {
            wave1Done.enter()
            let inv = invIDs[i]
            let owner = owners[i]
            let code = (i == 0) ? "return await cra.tabs_list({});" : "await cra.sleep(30); return \(i);"
            let cfg = MCPReplStartConfiguration(
                executable: executable,
                code: code,
                helpCatalog: MCPReplToolCatalog.helpCatalog(disabledTools: []),
                timeoutMs: 10_000
            )
            var ref: MCPReplProcess?
            let p = MCPReplProcess(
                configuration: cfg,
                onSubcall: { _, done in
                    admissionLock.lock()
                    let err = admission.admitSubcall(invocationID: inv)
                    admissionLock.unlock()
                    precondition(err == nil)
                    if i == 0 {
                        slot0SubcallStarted.signal()
                        // Hold subcall intentionally; test finishes it AFTER process is killed & reaped.
                    } else {
                        admissionLock.lock()
                        admission.finishSubcall(invocationID: inv)
                        admissionLock.unlock()
                        done(.success(["ok": true]))
                    }
                },
                onTerminal: { outcome in
                    if outcome.reason == .completed {
                        if ref?.tryBeginCommit() == true { ref?.finishCommit() }
                    }
                },
                onReaped: {
                    admissionLock.lock()
                    admission.markHelperReaped(invocationID: inv)
                    admission.releaseOwnerLock(invocationID: inv, owner: owner)
                    admissionLock.unlock()
                    if i == 0 { slot0Reaped.signal() }
                    wave1Done.leave()
                }
            )
            ref = p
            procs.append(p)
            try p.start()
        }

        precondition(slot0SubcallStarted.wait(timeout: .now() + .seconds(5)) == .success)
        // Kill slot 0 while its subcall is still in flight!
        procs[0].cancel(reason: .timedOut)
        precondition(slot0Reaped.wait(timeout: .now() + .seconds(5)) == .success)

        // Even though slot 0's child process is REAPED, its subcall is still in flight -> NOT drained yet!
        admissionLock.lock()
        precondition(!admission.isDrained(invocationID: invIDs[0]), "Slot 0 must NOT drain while subcall is in flight")
        precondition(admission.activeHelpers.contains(invIDs[0]), "Helper slot 0 must stay held until subcall finishes")
        precondition(admission.activeByOwner[owners[0]] == invIDs[0], "Owner lock 0 must stay held until drained")
        admissionLock.unlock()

        // Now finish slot 0's subcall -> BOTH helper slot and owner lock must reclaim immediately!
        admissionLock.lock()
        admission.finishSubcall(invocationID: invIDs[0])
        precondition(admission.isDrained(invocationID: invIDs[0]))
        precondition(!admission.activeHelpers.contains(invIDs[0]))
        precondition(admission.activeByOwner[owners[0]] == nil)
        admissionLock.unlock()

        precondition(wave1Done.wait(timeout: .now() + .seconds(10)) == .success)
        admissionLock.lock()
        precondition(admission.activeHelpers.isEmpty && admission.activeByOwner.isEmpty && admission.totalInFlightSubcalls == 0)
        admissionLock.unlock()

        // Stress waves 2..4: 12 more runs across the 4 slots (3 waves x 4 concurrent helpers).
        for wave in 0..<3 {
            let group = DispatchGroup()
            for slot in 0..<4 {
                let inv = UUID()
                let owner = UUID()
                admissionLock.lock()
                let admitErr = admission.admitRun(invocationID: inv, owner: owner)
                admissionLock.unlock()
                precondition(admitErr == nil, "Wave \(wave) slot \(slot) admission failed: \(admitErr ?? "")")

                group.enter()
                let cfg = MCPReplStartConfiguration(
                    executable: executable,
                    code: "const r = await cra.tabs_list({}); return r.wave * 10 + \(slot);",
                    helpCatalog: MCPReplToolCatalog.helpCatalog(disabledTools: []),
                    timeoutMs: 10_000
                )
                var ref: MCPReplProcess?
                let p = MCPReplProcess(
                    configuration: cfg,
                    onSubcall: { _, done in
                        admissionLock.lock()
                        let subErr = admission.admitSubcall(invocationID: inv)
                        admissionLock.unlock()
                        precondition(subErr == nil)
                        DispatchQueue.global().async {
                            admissionLock.lock()
                            admission.finishSubcall(invocationID: inv)
                            admissionLock.unlock()
                            done(.success(["wave": wave]))
                        }
                    },
                    onTerminal: { outcome in
                        precondition(outcome.reason == .completed, "Stress run failed: \(outcome.reason)")
                        let expected = wave * 10 + slot
                        precondition((outcome.value as? NSNumber)?.intValue == expected)
                        if ref?.tryBeginCommit() == true { ref?.finishCommit() }
                    },
                    onReaped: {
                        admissionLock.lock()
                        admission.markHelperReaped(invocationID: inv)
                        admission.releaseOwnerLock(invocationID: inv, owner: owner)
                        admissionLock.unlock()
                        group.leave()
                    }
                )
                ref = p
                try p.start()
            }
            precondition(group.wait(timeout: .now() + .seconds(15)) == .success, "Wave \(wave) timed out")
            admissionLock.lock()
            precondition(admission.activeHelpers.isEmpty && admission.activeByOwner.isEmpty && admission.totalInFlightSubcalls == 0)
            admissionLock.unlock()
        }
    }

    // MARK: - 24. Oversized subcall frame rejects immediately with ipc_error instead of hanging until timeout

    private static func testOversizedSubcallRejectsImmediatelyWithIPCError() throws {
        let res = try runScript(
            code: """
            const huge = "A".repeat(1_200_000);
            let caughtCode = null;
            let caughtTool = null;
            try {
                await cra.page_fill({ tabId: "t1", selector: "#x", text: huge });
            } catch (e) {
                caughtCode = e.code;
                caughtTool = e.tool;
            }
            const raw = await cra.callRaw("page_fill", { tabId: "t1", selector: "#x", text: huge });
            return { caughtCode, caughtTool, rawOk: raw.ok, rawCode: raw.error && raw.error.code };
            """,
            timeoutMs: 10_000
        )
        precondition(res.outcome.reason == .completed, "Expected immediate ipc_error handling, got \(res.outcome.reason)")
        precondition(res.elapsedMs < 3_000, "Oversized subcall hung instead of rejecting immediately (\(res.elapsedMs) ms)")
        let val = res.outcome.value as? [String: Any]
        precondition(val?["caughtCode"] as? String == "ipc_error")
        precondition(val?["caughtTool"] as? String == "page_fill")
        precondition(val?["rawOk"] as? Bool == false)
        precondition(val?["rawCode"] as? String == "ipc_error")
    }

    // MARK: - 25. JS contract freeze checks: const state binding, callRaw local validation, and 8 MiB receive cap

    private static func testFreezeContractStateConstCallRawValidationAndCumulativeReceiveCap() throws {
        // 1. Reassigning `state = { ... }` must throw loudly (TypeError) instead of silently losing state.
        let reassignRes = try runScript(
            code: """
            state = { lost: true };
            return state;
            """,
            timeoutMs: 10_000
        )
        if case .scriptError(let code, _) = reassignRes.outcome.reason {
            precondition(code == "runtime_error", "Expected runtime_error on state reassignment, got \(code)")
        } else {
            fatalError("Expected scriptError on state reassignment, got \(reassignRes.outcome.reason)")
        }

        // 2. cra.callRaw returns structured {ok:false, error:{code:"invalid_argument"}} on local validation errors (never throws).
        let rawValRes = try runScript(
            code: """
            const badName = await cra.callRaw("", {});
            const badNull = await cra.callRaw("page_read", null);
            const badArr = await cra.callRaw("page_read", [1, 2]);
            const badBig = await cra.callRaw("page_read", { n: 1n });
            return { badName, badNull, badArr, badBig };
            """,
            timeoutMs: 10_000
        )
        precondition(rawValRes.outcome.reason == .completed, "Expected callRaw local validation to resolve, got \(rawValRes.outcome.reason)")
        let val = rawValRes.outcome.value as? [String: Any]
        for key in ["badName", "badNull", "badArr", "badBig"] {
            let obj = val?[key] as? [String: Any]
            let err = obj?["error"] as? [String: Any]
            precondition(obj?["ok"] as? Bool == false, "\(key) must resolve ok:false")
            precondition(err?["code"] as? String == "invalid_argument", "\(key) expected invalid_argument, got \(err ?? [:])")
        }

        // 3. Exceeding the 8 MiB cumulative IPC receive limit returns structured ipc_limit_exceeded with preserved logs.
        let bigChunk = String(repeating: "Z", count: 200_000)
        let capRes = try runScript(
            code: """
            console.log("before-cap");
            for (let i = 0; i < 60; i++) {
                await cra.page_read({ tabId: "t1" });
            }
            return "unreachable";
            """,
            timeoutMs: 15_000
        ) { _, done in
            done(.success(["text": bigChunk]))
        }
        if case .scriptError(let code, let msg) = capRes.outcome.reason {
            precondition(code == "ipc_limit_exceeded", "Expected ipc_limit_exceeded, got \(code): \(msg)")
        } else {
            fatalError("Expected structured ipc_limit_exceeded, got \(capRes.outcome.reason)")
        }
        precondition(capRes.outcome.logs.contains(where: { $0.text == "before-cap" }), "Logs should be preserved on ipc_limit_exceeded")
        precondition(capRes.reaped)
    }

    // MARK: - 26. Error diagnostics: accurate user line numbers + page/sandbox ReferenceError hints

    private static func testErrorDiagnosticsHintsAndAccurateLineNumbers() throws {
        // 1. Page DOM global misuse on line 2 points to line 2 and cra.page_evaluate
        let domRes = try runScript(
            code: """
            const ok = 1;
            const t = document.title;
            return t;
            """,
            timeoutMs: 10_000
        )
        if case .scriptError(let code, let msg) = domRes.outcome.reason {
            precondition(code == "runtime_error", "Expected runtime_error, got \(code)")
            precondition(msg.contains("line 2"), "Expected accurate 'line 2' in: \(msg)")
            precondition(msg.contains("document.title"), "Expected source snippet in: \(msg)")
            precondition(msg.contains("Hint:") && msg.contains("cra.page_evaluate"), "Expected page_evaluate hint in: \(msg)")
        } else {
            fatalError("Expected scriptError for document.title, got \(domRes.outcome.reason)")
        }

        // 2. Sandbox global misuse (fetch) on line 2 points to cra.<tool>() / cra.sleep
        let fetchRes = try runScript(
            code: """
            const a = 1;
            await fetch("https://example.com");
            """,
            timeoutMs: 10_000
        )
        if case .scriptError(let code, let msg) = fetchRes.outcome.reason {
            precondition(code == "runtime_error", "Expected runtime_error, got \(code)")
            precondition(msg.contains("line 2"), "Expected accurate 'line 2' in: \(msg)")
            precondition(msg.contains("Hint:") && msg.contains("cra.sleep"), "Expected sandbox hint in: \(msg)")
        } else {
            fatalError("Expected scriptError for fetch, got \(fetchRes.outcome.reason)")
        }

        // 3. Syntax error on line 3 reports line 3 and source snippet
        let synRes = try runScript(
            code: """
            const a = 1;
            const b = 2;
            const broken = ;
            """,
            timeoutMs: 10_000
        )
        if case .scriptError(let code, let msg) = synRes.outcome.reason {
            precondition(code == "syntax_error", "Expected syntax_error, got \(code)")
            precondition(msg.contains("line 3"), "Expected accurate 'line 3' in: \(msg)")
            precondition(msg.contains("const broken = ;"), "Expected syntax snippet in: \(msg)")
        } else {
            fatalError("Expected syntax_error, got \(synRes.outcome.reason)")
        }
    }

    // MARK: - Image handle host-integration helpers

    private static func makeScreenshotMCPResult(
        mimeType: String = "image/png",
        base64Data: String,
        metadataJSON: String? = nil
    ) -> [String: Any] {
        var content: [[String: Any]] = []
        if let metadataJSON {
            content.append(["type": "text", "text": metadataJSON])
        }
        content.append(["type": "image", "mimeType": mimeType, "data": base64Data])
        return [
            "content": content,
            "isError": false,
        ]
    }

    private static func bridgedSubcallResponse(
        from mcpResult: [String: Any],
        imageStore: inout MCPReplImageStore
    ) -> MCPReplSubcallResponse {
        switch MCPReplImageStore.subcallOutcome(from: mcpResult, imageStore: &imageStore) {
        case .success(let result):
            return .success(result)
        case .failure(let code, let message, let setting, let result):
            return .failure(code: code, message: message, setting: setting, result: result)
        }
    }

    private static func parseSuccessBodyAndImages(
        from mcpResult: [String: Any]
    ) throws -> (body: [String: Any], images: [[String: Any]]) {
        precondition(mcpResult["isError"] as? Bool == false, "Expected non-error MCP result")
        let content = mcpResult["content"] as? [[String: Any]] ?? []
        precondition(!content.isEmpty, "Expected content items")
        precondition(content[0]["type"] as? String == "text", "First content block must be text JSON")
        let text = content[0]["text"] as? String ?? ""
        let body = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        precondition(body != nil, "Primary text block must be a JSON object")
        let images = content.filter { ($0["type"] as? String) == "image" }
        return (body!, images)
    }

    // MARK: - 27. 4 concurrent 900 KB screenshots via Promise.all & envelope limit omission

    private static func testConcurrentLargeScreenshotsAndEnvelopeLimit() throws {
        let storeLock = NSLock()
        var imageStore = MCPReplImageStore()
        var ledger = MCPReplLedger()
        let payloadByTab: [String: String] = [
            "t1": String(repeating: "A", count: 900_000),
            "t2": String(repeating: "B", count: 900_000),
            "t3": String(repeating: "C", count: 900_000),
            "t4": String(repeating: "D", count: 900_000),
        ]

        let res = try runScript(
            code: """
            const shots = await Promise.all([
                cra.page_screenshot({ tabId: "t1" }),
                cra.page_screenshot({ tabId: "t2" }),
                cra.page_screenshot({ tabId: "t3" }),
                cra.page_screenshot({ tabId: "t4" }),
            ]);
            for (const shot of shots) {
                if (typeof shot.imageId !== "string" || !shot.imageId.startsWith("img_")) {
                    throw new Error("missing imageId");
                }
                if (shot.mimeType !== "image/png") {
                    throw new Error("unexpected mimeType: " + shot.mimeType);
                }
                if (shot.base64Bytes !== 900000) {
                    throw new Error("unexpected base64Bytes: " + shot.base64Bytes);
                }
                if ("data" in shot) {
                    throw new Error("raw base64 data must never cross REPL IPC");
                }
            }
            return shots;
            """,
            timeoutMs: 15_000
        ) { req, done in
            precondition(req.tool == "page_screenshot")
            let tabId = req.arguments["tabId"] as? String ?? ""
            guard let b64 = payloadByTab[tabId] else {
                done(.failure(code: "failed", message: "Unexpected tabId \(tabId)"))
                return
            }
            DispatchQueue.global().async {
                let mcpResult = makeScreenshotMCPResult(
                    mimeType: "image/png",
                    base64Data: b64,
                    metadataJSON: "{\"tabId\":\"\(tabId)\"}"
                )
                storeLock.lock()
                ledger.recordCallStart(id: req.id, tool: req.tool, arguments: req.arguments)
                ledger.recordCallResult(id: req.id, tool: req.tool, arguments: req.arguments, result: mcpResult, runIsAlive: true)
                let response = bridgedSubcallResponse(from: mcpResult, imageStore: &imageStore)
                storeLock.unlock()
                done(response)
            }
        }

        precondition(res.outcome.reason == .completed, "Concurrent 900 KB screenshots failed: \(res.outcome.reason)")
        storeLock.lock()
        let finalStore = imageStore
        let summary = ledger.safetySummary()
        let notices = ledger.notices
        storeLock.unlock()

        precondition(finalStore.count == 4, "Expected 4 stored screenshots, got \(finalStore.count)")
        precondition(finalStore.totalBase64Bytes == 3_600_000)

        let returnedShots = res.outcome.value as? [[String: Any]] ?? []
        precondition(returnedShots.count == 4)
        let returnedIDs = returnedShots.compactMap { $0["imageId"] as? String }
        precondition(returnedIDs.count == 4)

        let (mcpResult, overflowed) = MCPReplLedger.buildSuccessResult(
            hasValue: res.outcome.hasValue,
            value: res.outcome.value,
            logs: res.outcome.logs.map { $0.toDictionary() },
            logsTruncated: res.outcome.logsTruncated,
            summary: summary,
            ledgerNotices: notices,
            imageStore: finalStore
        )
        precondition(!overflowed, "Envelope-limited image attachment must not overflow the REPL result")
        precondition(MCPReplJSON.fitsEnvelopeLimits(result: mcpResult), "Result must fit within 1 MiB MCP envelope")

        let (body, images) = try parseSuccessBodyAndImages(from: mcpResult)
        precondition(images.count == 1, "Only one 900 KB screenshot fits in the 1 MiB envelope, got \(images.count)")
        precondition(images[0]["mimeType"] as? String == "image/png")
        precondition(images[0]["data"] as? String == payloadByTab["t1"], "First returned handle must be attached")

        let omitted = body["omittedImages"] as? [[String: Any]] ?? []
        precondition(omitted.count == 3, "Expected 3 envelope-omitted images, got \(omitted.count)")
        for (idx, item) in omitted.enumerated() {
            precondition(item["imageId"] as? String == returnedIDs[idx + 1])
            precondition(item["reason"] as? String == "envelope_limit")
        }
    }

    // MARK: - 28. Returning 5 handles caps at 4 in array order + deduplicates repeats

    private static func testReturnedImageCapAndDeduplication() throws {
        // 1. 5 distinct handles returned -> first 4 attached in array order, 5th omitted with limit_exceeded.
        let storeLock = NSLock()
        var imageStore = MCPReplImageStore()
        var ledger = MCPReplLedger()
        let payloads = (0..<5).map { Data("shot-payload-\($0)".utf8).base64EncodedString() }

        let fiveRes = try runScript(
            code: """
            const shots = [];
            for (let i = 0; i < 5; i++) {
                shots.push(await cra.page_screenshot({ tabId: "tab-" + i }));
            }
            return shots;
            """
        ) { req, done in
            let tab = req.arguments["tabId"] as? String ?? ""
            let idx = Int(tab.replacingOccurrences(of: "tab-", with: "")) ?? 0
            let mcpResult = makeScreenshotMCPResult(mimeType: "image/png", base64Data: payloads[idx])
            storeLock.lock()
            ledger.recordCallStart(id: req.id, tool: req.tool, arguments: req.arguments)
            ledger.recordCallResult(id: req.id, tool: req.tool, arguments: req.arguments, result: mcpResult, runIsAlive: true)
            let response = bridgedSubcallResponse(from: mcpResult, imageStore: &imageStore)
            storeLock.unlock()
            done(response)
        }
        precondition(fiveRes.outcome.reason == .completed, "Expected completed, got \(fiveRes.outcome.reason)")

        let shots = fiveRes.outcome.value as? [[String: Any]] ?? []
        precondition(shots.count == 5)
        let fifthID = shots[4]["imageId"] as? String ?? ""

        let (fiveMCP, fiveOverflowed) = MCPReplLedger.buildSuccessResult(
            hasValue: fiveRes.outcome.hasValue,
            value: fiveRes.outcome.value,
            logs: [],
            logsTruncated: false,
            summary: ledger.safetySummary(),
            ledgerNotices: ledger.notices,
            imageStore: imageStore
        )
        precondition(!fiveOverflowed)
        let (fiveBody, fiveImages) = try parseSuccessBodyAndImages(from: fiveMCP)
        precondition(fiveImages.count == 4, "Expected 4 attached images, got \(fiveImages.count)")
        for i in 0..<4 {
            precondition(fiveImages[i]["data"] as? String == payloads[i], "Image \(i) out of order")
        }
        let fiveOmitted = fiveBody["omittedImages"] as? [[String: Any]] ?? []
        precondition(fiveOmitted.count == 1, "Expected 1 omitted image, got \(fiveOmitted.count)")
        precondition(fiveOmitted[0]["imageId"] as? String == fifthID)
        precondition(fiveOmitted[0]["reason"] as? String == "limit_exceeded")

        // 2. Duplicate handles ([s0, s0, s1]) are deduplicated and preserve first-seen order.
        var dedupStore = MCPReplImageStore()
        var dedupLedger = MCPReplLedger()
        let dedupPayloads = [
            Data("dup-zero".utf8).base64EncodedString(),
            Data("dup-one".utf8).base64EncodedString(),
        ]
        let dedupRes = try runScript(
            code: """
            const s0 = await cra.page_screenshot({ tabId: "d0" });
            const s1 = await cra.page_screenshot({ tabId: "d1" });
            return [s0, s0, s1];
            """
        ) { req, done in
            let tab = req.arguments["tabId"] as? String ?? ""
            let idx = tab == "d0" ? 0 : 1
            let mcpResult = makeScreenshotMCPResult(mimeType: "image/png", base64Data: dedupPayloads[idx])
            dedupLedger.recordCallStart(id: req.id, tool: req.tool, arguments: req.arguments)
            dedupLedger.recordCallResult(id: req.id, tool: req.tool, arguments: req.arguments, result: mcpResult, runIsAlive: true)
            done(bridgedSubcallResponse(from: mcpResult, imageStore: &dedupStore))
        }
        precondition(dedupRes.outcome.reason == .completed)
        let (dedupMCP, dedupOverflowed) = MCPReplLedger.buildSuccessResult(
            hasValue: dedupRes.outcome.hasValue,
            value: dedupRes.outcome.value,
            logs: [],
            logsTruncated: false,
            summary: dedupLedger.safetySummary(),
            ledgerNotices: dedupLedger.notices,
            imageStore: dedupStore
        )
        precondition(!dedupOverflowed)
        let (dedupBody, dedupImages) = try parseSuccessBodyAndImages(from: dedupMCP)
        precondition(dedupImages.count == 2, "Expected 2 deduplicated images, got \(dedupImages.count)")
        precondition(dedupImages[0]["data"] as? String == dedupPayloads[0])
        precondition(dedupImages[1]["data"] as? String == dedupPayloads[1])
        precondition(dedupBody["omittedImages"] == nil, "Deduplication must not report omittedImages")
    }

    // MARK: - 29. Stale handles in state & fabricated handles rejected with unknown_handle

    private static func testStaleStateHandlesAndFabricatedHandlesRejected() throws {
        let run1Payload = Data("run1-secret-image".utf8).base64EncodedString()
        let run2FreshPayload = Data("run2-fresh-image".utf8).base64EncodedString()

        // Run 1: capture screenshot and persist handle into `state`.
        var store1 = MCPReplImageStore()
        var ledger1 = MCPReplLedger()
        let run1 = try runScript(
            code: """
            const shot = await cra.page_screenshot({ tabId: "t1" });
            state.staleShot = shot;
            return shot;
            """
        ) { req, done in
            let mcpResult = makeScreenshotMCPResult(mimeType: "image/png", base64Data: run1Payload)
            ledger1.recordCallStart(id: req.id, tool: req.tool, arguments: req.arguments)
            ledger1.recordCallResult(id: req.id, tool: req.tool, arguments: req.arguments, result: mcpResult, runIsAlive: true)
            done(bridgedSubcallResponse(from: mcpResult, imageStore: &store1))
        }
        precondition(run1.outcome.reason == .completed)
        let run1Val = run1.outcome.value as? [String: Any]
        let staleID = run1Val?["imageId"] as? String ?? ""
        precondition(staleID.hasPrefix("img_"))
        let savedState = try JSONSerialization.jsonObject(with: run1.outcome.stateData!) as! [String: Any]
        store1.clear()
        precondition(store1.isEmpty)

        // Run 2a: returning stale state handle + fabricated handle alone -> 0 images, both unknown_handle.
        let store2a = MCPReplImageStore()
        let ledger2a = MCPReplLedger()
        let run2a = try runScript(
            code: """
            return [state.staleShot, { imageId: "img_fake_1", mimeType: "image/png" }];
            """,
            state: savedState
        )
        precondition(run2a.outcome.reason == .completed)
        let (mcp2a, overflow2a) = MCPReplLedger.buildSuccessResult(
            hasValue: run2a.outcome.hasValue,
            value: run2a.outcome.value,
            logs: [],
            logsTruncated: false,
            summary: ledger2a.safetySummary(),
            ledgerNotices: ledger2a.notices,
            imageStore: store2a
        )
        precondition(!overflow2a)
        let (body2a, images2a) = try parseSuccessBodyAndImages(from: mcp2a)
        precondition(images2a.isEmpty, "Stale/fake handles alone must attach 0 images")
        let omitted2a = body2a["omittedImages"] as? [[String: Any]] ?? []
        precondition(omitted2a.count == 2)
        precondition(omitted2a[0]["imageId"] as? String == staleID)
        precondition(omitted2a[0]["reason"] as? String == "unknown_handle")
        precondition(omitted2a[1]["imageId"] as? String == "img_fake_1")
        precondition(omitted2a[1]["reason"] as? String == "unknown_handle")

        // Run 2b: stale + fabricated mixed with a fresh Run 2 screenshot -> attaches ONLY fresh screenshot.
        var store2b = MCPReplImageStore()
        var ledger2b = MCPReplLedger()
        let run2b = try runScript(
            code: """
            const fresh = await cra.page_screenshot({ tabId: "t2" });
            return [state.staleShot, { imageId: "img_fake_1", mimeType: "image/png" }, fresh];
            """,
            state: savedState
        ) { req, done in
            let mcpResult = makeScreenshotMCPResult(mimeType: "image/png", base64Data: run2FreshPayload)
            ledger2b.recordCallStart(id: req.id, tool: req.tool, arguments: req.arguments)
            ledger2b.recordCallResult(id: req.id, tool: req.tool, arguments: req.arguments, result: mcpResult, runIsAlive: true)
            done(bridgedSubcallResponse(from: mcpResult, imageStore: &store2b))
        }
        precondition(run2b.outcome.reason == .completed)
        let (mcp2b, overflow2b) = MCPReplLedger.buildSuccessResult(
            hasValue: run2b.outcome.hasValue,
            value: run2b.outcome.value,
            logs: [],
            logsTruncated: false,
            summary: ledger2b.safetySummary(),
            ledgerNotices: ledger2b.notices,
            imageStore: store2b
        )
        precondition(!overflow2b)
        let (body2b, images2b) = try parseSuccessBodyAndImages(from: mcp2b)
        precondition(images2b.count == 1, "Only fresh Run 2 screenshot must be attached, got \(images2b.count)")
        precondition(images2b[0]["data"] as? String == run2FreshPayload)
        let omitted2b = body2b["omittedImages"] as? [[String: Any]] ?? []
        precondition(omitted2b.count == 2)
        precondition(omitted2b[0]["imageId"] as? String == staleID)
        precondition(omitted2b[0]["reason"] as? String == "unknown_handle")
        precondition(omitted2b[1]["imageId"] as? String == "img_fake_1")
        precondition(omitted2b[1]["reason"] as? String == "unknown_handle")
    }

    // MARK: - 30. Unreferenced screenshots, saveToFile pass-through, and throw cleanup

    private static func testUnreferencedSaveToFileAndErrorDiscard() throws {
        // 1. Unreferenced screenshots taken in script but not returned -> 0 images, no omittedImages.
        var unrefStore = MCPReplImageStore()
        var unrefLedger = MCPReplLedger()
        let unrefRes = try runScript(
            code: """
            const shot = await cra.page_screenshot({ tabId: "t1" });
            return { capturedBytes: shot.base64Bytes, attached: false };
            """
        ) { req, done in
            let mcpResult = makeScreenshotMCPResult(
                mimeType: "image/png",
                base64Data: Data("unreferenced-shot".utf8).base64EncodedString()
            )
            unrefLedger.recordCallStart(id: req.id, tool: req.tool, arguments: req.arguments)
            unrefLedger.recordCallResult(id: req.id, tool: req.tool, arguments: req.arguments, result: mcpResult, runIsAlive: true)
            done(bridgedSubcallResponse(from: mcpResult, imageStore: &unrefStore))
        }
        precondition(unrefRes.outcome.reason == .completed)
        precondition(unrefStore.count == 1)
        let (unrefMCP, unrefOverflow) = MCPReplLedger.buildSuccessResult(
            hasValue: unrefRes.outcome.hasValue,
            value: unrefRes.outcome.value,
            logs: [],
            logsTruncated: false,
            summary: unrefLedger.safetySummary(),
            ledgerNotices: unrefLedger.notices,
            imageStore: unrefStore
        )
        precondition(!unrefOverflow)
        let (unrefBody, unrefImages) = try parseSuccessBodyAndImages(from: unrefMCP)
        precondition(unrefImages.isEmpty, "Unreferenced screenshots must not be attached")
        precondition(unrefBody["omittedImages"] == nil, "Unreferenced screenshots must not emit omittedImages")

        // 2. saveToFile: true text results pass through untouched without consuming imageStore.
        var fileStore = MCPReplImageStore()
        var fileLedger = MCPReplLedger()
        let fileRes = try runScript(
            code: """
            const saved = await cra.page_screenshot({ tabId: "t1", saveToFile: true });
            if ("imageId" in saved) throw new Error("saveToFile result must not become an image handle");
            return saved;
            """
        ) { req, done in
            precondition(req.arguments["saveToFile"] as? Bool == true)
            let mcpResult: [String: Any] = [
                "content": [["type": "text", "text": "{\"path\":\"/tmp/example.png\",\"bytes\":4096}"]],
                "isError": false,
            ]
            fileLedger.recordCallStart(id: req.id, tool: req.tool, arguments: req.arguments)
            fileLedger.recordCallResult(id: req.id, tool: req.tool, arguments: req.arguments, result: mcpResult, runIsAlive: true)
            done(bridgedSubcallResponse(from: mcpResult, imageStore: &fileStore))
        }
        precondition(fileRes.outcome.reason == .completed)
        precondition(fileStore.isEmpty && fileStore.totalBase64Bytes == 0, "saveToFile must not consume imageStore")
        let (fileMCP, fileOverflow) = MCPReplLedger.buildSuccessResult(
            hasValue: fileRes.outcome.hasValue,
            value: fileRes.outcome.value,
            logs: [],
            logsTruncated: false,
            summary: fileLedger.safetySummary(),
            ledgerNotices: fileLedger.notices,
            imageStore: fileStore
        )
        precondition(!fileOverflow)
        let (fileBody, fileImages) = try parseSuccessBodyAndImages(from: fileMCP)
        precondition(fileImages.isEmpty)
        precondition(fileBody["omittedImages"] == nil)
        let fileVal = fileBody["value"] as? [String: Any]
        precondition(fileVal?["path"] as? String == "/tmp/example.png")
        precondition((fileVal?["bytes"] as? NSNumber)?.intValue == 4096)

        // 3. Script throw discards captured images and clears imageStore.
        var errStore = MCPReplImageStore()
        var errLedger = MCPReplLedger()
        let errRes = try runScript(
            code: """
            const shot = await cra.page_screenshot({ tabId: "t1" });
            if (!shot.imageId) throw new Error("expected handle");
            throw new Error("boom after capture");
            """
        ) { req, done in
            let mcpResult = makeScreenshotMCPResult(
                mimeType: "image/png",
                base64Data: Data("discarded-on-throw".utf8).base64EncodedString()
            )
            errLedger.recordCallStart(id: req.id, tool: req.tool, arguments: req.arguments)
            errLedger.recordCallResult(id: req.id, tool: req.tool, arguments: req.arguments, result: mcpResult, runIsAlive: true)
            done(bridgedSubcallResponse(from: mcpResult, imageStore: &errStore))
        }
        if case .scriptError(let code, let msg) = errRes.outcome.reason {
            precondition(code == "runtime_error" && msg.contains("boom after capture"))
            precondition(errStore.count == 1, "Image should have been stored before script threw")
            errStore.clear()
            precondition(errStore.isEmpty && errStore.totalBase64Bytes == 0)
            let failResult = MCPReplLedger.buildFailureResult(
                mcpCode: .failed,
                replErrorCode: code,
                message: msg,
                logs: errRes.outcome.logs.map { $0.toDictionary() },
                logsTruncated: errRes.outcome.logsTruncated,
                summary: errLedger.safetySummary(),
                ledgerNotices: errLedger.notices
            )
            precondition(failResult["isError"] as? Bool == true)
            let failContent = failResult["content"] as? [[String: Any]] ?? []
            precondition(failContent.allSatisfy { ($0["type"] as? String) != "image" })
        } else {
            fatalError("Expected runtime_error, got \(errRes.outcome.reason)")
        }
    }

    // MARK: - 32. An uncaught call failure names its tool

    /// A failed `cra.*` call nobody caught ends the script with the tool and its code; a script can't make those up.
    private static func testUncaughtCallFailureNamesItsTool() throws {
        func failure(_ code: String) throws -> (code: String, message: String) {
            let res = try runScript(code: code) { req, done in
                if req.tool == "page_click" { done(.failure(code: "reference_unavailable", message: "That element is gone.")) } else { done(.success(["ok": true])) }
            }
            guard case .scriptError(let code, let message) = res.outcome.reason else {
                fatalError("Expected a script error, got \(res.outcome.reason)")
            }
            return (code, message)
        }
        let click = "cra.page_click({ tabId: 't1', ref: 'e1' })"
        let named = "runtime_error:page_click:reference_unavailable"

        let uncaught = try failure("await cra.tabs_list(); await \(click);")
        precondition(uncaught.code == named, "Expected the click's name and code, got \(uncaught.code)")
        precondition(uncaught.message.hasPrefix("cra.page_click failed (reference_unavailable): "), uncaught.message)

        // The record is the host's: what a script writes on the error changes nothing.
        let renamed = try failure("try { await \(click); } catch (e) { try { e.tool = 'tabs_list'; e.code = 'authorization'; } catch (_) {} throw e; }")
        precondition(renamed.code == named, "A script renamed its failure: \(renamed.code)")

        for forged in [
            "const e = new Error('mine'); e.tool = 'page_click'; e.code = 'authorization'; throw e;",
            "throw { tool: 'page_click', code: 'authorization', message: 'mine' };",
            "try { WeakMap.prototype.get = () => ({ tool: 'page_click', code: 'authorization' }); } catch (_) {} throw new Error('mine');",
        ] {
            let made = try failure(forged)
            precondition(made.code == "runtime_error", "A script made up a failed call: \(made.code)")
            precondition(!made.message.hasPrefix("cra."), made.message)
        }
    }

    // MARK: - 33. console.info and console.debug levels, bounds, failure preservation, and tampering hardening

    private static func testConsoleInfoAndDebug() throws {
        // 1. All 5 console levels preserve exact levels, order, multi-arg formatting, globalThis alias, and frozen console.
        let basicRes = try runScript(
            code: """
            const circular = {};
            circular.self = circular;
            const { info, debug } = console;
            console.log("l", 1, true, false);
            console.info("i", { a: 1 }, null, undefined, 9n, Symbol("s"), () => 1, circular);
            console.debug("d", { b: 2 }, null, undefined, 10n, Symbol("t"), function f() {}, circular);
            globalThis.console.info("gi", 42);
            globalThis.console.debug("gd", 43);
            info("di");
            debug("dd");
            console.warn("w");
            console.error("e");
            return {
                sameObj: console === globalThis.console,
                frozen: Object.isFrozen(console),
                infoType: typeof console.info,
                debugType: typeof console.debug,
            };
            """
        )
        precondition(basicRes.outcome.reason == .completed, "console.info/debug basic run failed: \(basicRes.outcome.reason)")
        let basicVal = basicRes.outcome.value as? [String: Any]
        precondition(basicVal?["sameObj"] as? Bool == true)
        precondition(basicVal?["frozen"] as? Bool == true)
        precondition(basicVal?["infoType"] as? String == "function")
        precondition(basicVal?["debugType"] as? String == "function")

        let expectedLogs: [MCPReplLogEntry] = [
            MCPReplLogEntry(level: "log", text: "l 1 true false"),
            MCPReplLogEntry(level: "info", text: #"i {"a":1} null undefined 9n Symbol(s) [Function] [Object]"#),
            MCPReplLogEntry(level: "debug", text: #"d {"b":2} null undefined 10n Symbol(t) [Function] [Object]"#),
            MCPReplLogEntry(level: "info", text: "gi 42"),
            MCPReplLogEntry(level: "debug", text: "gd 43"),
            MCPReplLogEntry(level: "info", text: "di"),
            MCPReplLogEntry(level: "debug", text: "dd"),
            MCPReplLogEntry(level: "warn", text: "w"),
            MCPReplLogEntry(level: "error", text: "e"),
        ]
        precondition(basicRes.outcome.logs == expectedLogs, "Unexpected logs: \(basicRes.outcome.logs)")

        let (successMCP, successOverflow) = MCPReplLedger.buildSuccessResult(
            hasValue: basicRes.outcome.hasValue,
            value: basicRes.outcome.value,
            logs: basicRes.outcome.logs.map { $0.toDictionary() },
            logsTruncated: basicRes.outcome.logsTruncated,
            summary: MCPReplLedger().safetySummary(),
            ledgerNotices: []
        )
        precondition(!successOverflow)
        let (successBody, _) = try parseSuccessBodyAndImages(from: successMCP)
        let successLogs = successBody["logs"] as? [[String: Any]] ?? []
        precondition(successLogs.count == expectedLogs.count)
        for (idx, expected) in expectedLogs.enumerated() {
            precondition(successLogs[idx]["level"] as? String == expected.level)
            precondition(successLogs[idx]["text"] as? String == expected.text)
        }

        // 2. Shared maxLogEntries bounding across log/info/debug/warn/error.
        let countRes = try runScript(
            code: """
            const levels = ["log", "info", "debug", "warn", "error"];
            for (let i = 0; i < 120; i++) {
                console[levels[i % levels.length]]("n-" + i);
            }
            return true;
            """
        )
        precondition(countRes.outcome.reason == .completed)
        precondition(countRes.outcome.logs.count == MCPReplLimits.maxLogEntries)
        precondition(countRes.outcome.logsTruncated == true)
        let levelCycle = ["log", "info", "debug", "warn", "error"]
        for (idx, entry) in countRes.outcome.logs.enumerated() {
            precondition(entry.level == levelCycle[idx % levelCycle.count])
            precondition(entry.text == "n-\(idx)")
        }

        // 3. Shared maxLogBytes bounding across info/debug/log/warn/error.
        let byteRes = try runScript(
            code: """
            const chunk = "a".repeat(5000);
            console.log(chunk);
            console.info(chunk);
            console.debug(chunk);
            console.warn(chunk);
            console.error("never-fits");
            return true;
            """
        )
        precondition(byteRes.outcome.reason == .completed)
        precondition(byteRes.outcome.logsTruncated == true)
        let totalLogBytes = byteRes.outcome.logs.reduce(0) { $0 + $1.text.utf8.count }
        precondition(totalLogBytes == MCPReplLimits.maxLogBytes, "Expected \(MCPReplLimits.maxLogBytes) bytes, got \(totalLogBytes)")
        precondition(byteRes.outcome.logs.map(\.level) == ["log", "info", "debug", "warn"])

        // 4. info/debug logs are preserved on script failure and rendered as [info] / [debug] in buildFailureResult.
        let failRes = try runScript(
            code: """
            console.info("before-fail-info");
            console.debug("before-fail-debug");
            throw new Error("boom after info/debug");
            """
        )
        if case .scriptError(let code, let msg) = failRes.outcome.reason {
            precondition(code == "runtime_error" && msg.contains("boom after info/debug"))
            precondition(failRes.outcome.logs == [
                MCPReplLogEntry(level: "info", text: "before-fail-info"),
                MCPReplLogEntry(level: "debug", text: "before-fail-debug"),
            ])
            let failMCP = MCPReplLedger.buildFailureResult(
                mcpCode: .failed,
                replErrorCode: code,
                message: msg,
                logs: failRes.outcome.logs.map { $0.toDictionary() },
                logsTruncated: failRes.outcome.logsTruncated,
                summary: MCPReplLedger().safetySummary(),
                ledgerNotices: []
            )
            let failContent = failMCP["content"] as? [[String: Any]] ?? []
            let failText = failContent.first?["text"] as? String ?? ""
            precondition(failText.contains("[info] before-fail-info"), "Missing [info] in failure text: \(failText)")
            precondition(failText.contains("[debug] before-fail-debug"), "Missing [debug] in failure text: \(failText)")
            let failStructured = failMCP["structuredContent"] as? [String: Any] ?? [:]
            let failLogs = failStructured["logs"] as? [[String: Any]] ?? []
            precondition(failLogs.count == 2)
            precondition(failLogs[0]["level"] as? String == "info" && failLogs[0]["text"] as? String == "before-fail-info")
            precondition(failLogs[1]["level"] as? String == "debug" && failLogs[1]["text"] as? String == "before-fail-debug")
        } else {
            fatalError("Expected runtime_error, got \(failRes.outcome.reason)")
        }

        // 5. Prototype tampering, hijacked built-ins, circular objects, and throwing toJSON do not break info/debug.
        let tamperRes = try runScript(
            code: """
            Object.defineProperty(Object.prototype, "0", { value: "polluted", configurable: true });
            Array.prototype.join = () => "hijacked join";
            Function.prototype.call = () => { throw new Error("hijacked call"); };
            JSON.stringify = () => "hijacked stringify";
            String.prototype.toString = () => "hijacked str";
            globalThis.String = () => "hijacked String";

            const circular = {};
            circular.self = circular;
            const ownThrowingToJSON = { toJSON() { throw new Error("own toJSON boom"); } };
            console.info();
            console.debug();
            console.info("ok", { k: 1 }, 42, true, null, undefined, 7n, () => 1, circular, ownThrowingToJSON);
            console.debug("dbg", { m: 2 }, circular, ownThrowingToJSON);

            Object.prototype.toJSON = () => { throw new Error("proto toJSON boom"); };
            console.info("after-proto", { p: 1 });
            console.debug("after-proto", { p: 2 });
            return true;
            """
        )
        precondition(tamperRes.outcome.reason == .completed, "Tampering test failed: \(tamperRes.outcome.reason)")
        let expectedTamperLogs: [MCPReplLogEntry] = [
            MCPReplLogEntry(level: "info", text: ""),
            MCPReplLogEntry(level: "debug", text: ""),
            MCPReplLogEntry(level: "info", text: #"ok {"k":1} 42 true null undefined 7n [Function] [Object] [Object]"#),
            MCPReplLogEntry(level: "debug", text: #"dbg {"m":2} [Object] [Object]"#),
            MCPReplLogEntry(level: "info", text: "after-proto [Object]"),
            MCPReplLogEntry(level: "debug", text: "after-proto [Object]"),
        ]
        precondition(tamperRes.outcome.logs == expectedTamperLogs, "Unexpected tampered logs: \(tamperRes.outcome.logs)")
    }
}
