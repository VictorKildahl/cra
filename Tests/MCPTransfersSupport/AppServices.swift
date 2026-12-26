@_exported import CraCore
import CraEngine
import Foundation

// What MCPTransfers.swift calls elsewhere in the app, for scripts/test-mcp-transfers.sh.

enum AppPaths {
    static var root: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("cra-mcp-transfers-default", isDirectory: true)
    static func file(_ name: String) -> URL {
        root.appendingPathComponent(name)
    }
}

@MainActor
enum MCPCDP {
    struct Failure: LocalizedError {
        let message: String
        var dialog: [String: Any]? = nil
        var code: MCPError.Code = .failed
        var setting: String? = nil
        var errorDescription: String? { message }
    }

    static func content(_ value: Any) throws -> [String: Any] {
        MCPProtocol.content(String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]), as: UTF8.self))
    }
}
