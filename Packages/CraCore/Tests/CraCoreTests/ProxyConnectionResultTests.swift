import CraCore
import Foundation
import Testing

struct ProxyConnectionResultTests {
    @Test func parsesPublicIPResponse() {
        #expect(ProxyConnectionResult.completed(status: 200, body: #"{"ip":"203.0.113.8"}"#) == .success(exitIP: "203.0.113.8"))
        #expect(ProxyConnectionResult.completed(status: 200, body: "2001:db8::8") == .success(exitIP: "2001:db8::8"))
    }

    @Test func classifiesFailures() {
        #expect(ProxyConnectionResult.completed(status: 0, body: "") == .unreachable)
        #expect(ProxyConnectionResult.completed(status: 407, body: "") == .authenticationRequired)
        #expect(ProxyConnectionResult.completed(status: 502, body: "") == .httpError(502))
    }
}
