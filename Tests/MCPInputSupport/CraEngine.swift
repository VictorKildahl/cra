import Foundation

/// What MCPInput.swift takes from CraEngine, for scripts/test-mcp-input.sh.
public final class CraBrowser {
    public struct Call {
        public let method: String
        public let params: [String: Any]
    }
    public var isClosed = false
    public var suppressesContextMenu = false
    public var interceptedDragData: String?
    public var pendingDialog: [String: Any]?
    public var calls: [Call] = []
    public var handler: ((String, [String: Any]) -> (String?, String?))?

    public init() {}

    public func sendDevToolsMethod(_ method: String, params: String, completion: @escaping @Sendable (String?, String?) -> Void) {
        let parsed = (params.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) }) as? [String: Any] ?? [:]
        calls.append(Call(method: method, params: parsed))
        if let handler {
            let (value, error) = handler(method, parsed)
            completion(value, error)
        } else {
            completion("{}", nil)
        }
    }
}
