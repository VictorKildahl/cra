import CraCore
import Testing

struct MCPIsolatedWorldCacheTests {
    @Test func hitRequiresMatchingFrameAndLoaderID() {
        var cache = MCPIsolatedWorldCache()
        cache.store(frameID: "F1", loaderID: "L1", contextID: 7)

        #expect(cache.contextID(frameID: "F1", loaderID: "L1") == 7)
        #expect(cache.contextID(frameID: "F1", loaderID: "L2") == nil)
        #expect(cache.contextID(frameID: "F2", loaderID: "L1") == nil)
    }

    @Test func clearsOnMainFrameNavigationButNotSubframeNavigation() {
        var cache = MCPIsolatedWorldCache()
        cache.store(frameID: "F1", loaderID: "L1", contextID: 7)

        cache.didNavigateFrame(isMainFrame: false)
        #expect(cache.current == MCPIsolatedWorldCache.Entry(frameID: "F1", loaderID: "L1", contextID: 7))

        cache.didNavigateFrame(isMainFrame: true)
        #expect(cache.current == nil)
    }

    @Test func clearsOnContextsClearedAndMatchingContextDestroyedOnly() {
        var cache = MCPIsolatedWorldCache()
        cache.store(frameID: "F1", loaderID: "L1", contextID: 11)

        cache.didDestroyExecutionContext(99)
        #expect(cache.current?.contextID == 11)

        cache.didDestroyExecutionContext(11)
        #expect(cache.current == nil)

        cache.store(frameID: "F1", loaderID: "L2", contextID: 12)
        cache.didClearExecutionContexts()
        #expect(cache.current == nil)
    }

    @Test func clearsOnStaleContextErrorsAndDetachOnly() {
        var cache = MCPIsolatedWorldCache()
        cache.store(frameID: "F1", loaderID: "L1", contextID: 5)

        let ignored = cache.invalidateIfStaleContextError("Script timed out.")
        #expect(!ignored)
        #expect(cache.current?.contextID == 5)

        let missing = cache.invalidateIfStaleContextError("Cannot find context with specified id")
        #expect(missing)
        #expect(cache.current == nil)

        cache.store(frameID: "F1", loaderID: "L1", contextID: 6)
        let destroyed = cache.invalidateIfStaleContextError("Execution context was destroyed.")
        #expect(destroyed)
        #expect(cache.current == nil)

        cache.store(frameID: "F1", loaderID: "L1", contextID: 7)
        cache.invalidate()
        #expect(cache.current == nil)
    }

    @Test func networkQuietSkipsDelayWhenNoEventsFiredAfterBaseline() {
        #expect(MCPIsolatedWorldCache.isNetworkQuiet(hasEventsAfterBaseline: false, quietMilliseconds: 0))
        #expect(!MCPIsolatedWorldCache.isNetworkQuiet(hasEventsAfterBaseline: true, quietMilliseconds: 50))
        #expect(!MCPIsolatedWorldCache.isNetworkQuiet(hasEventsAfterBaseline: true, quietMilliseconds: 120))
        #expect(MCPIsolatedWorldCache.isNetworkQuiet(hasEventsAfterBaseline: true, quietMilliseconds: 121))
    }
}
