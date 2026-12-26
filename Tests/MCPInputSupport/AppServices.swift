@_exported import CraCore
import CraEngine
import Foundation

// What MCPInput.swift calls elsewhere in the app, for scripts/test-mcp-input.sh.

enum CraLog {
    static func note(_ message: String) {}
}

enum MCPPage {
    static var fileChoosers: [ObjectIdentifier: (node: Int, multiple: Bool)] = [:]
}

@MainActor
final class MCPCDP {
    struct Failure: LocalizedError {
        let message: String
        var dialog: [String: Any]? = nil
        var code: MCPError.Code = .failed
        var errorDescription: String? { message }
    }
    let browser: CraBrowser
    let canContinue: () -> Bool
    init(_ browser: CraBrowser, canContinue: @escaping () -> Bool) {
        self.browser = browser
        self.canContinue = canContinue
    }
    func context() async throws -> Int { 1 }
    func call(_ method: String, _ params: [String: Any] = [:], timeout: Double = 2, cleanup: Bool = false) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: params)
        let (value, error): (String?, String?) = await withCheckedContinuation { continuation in
            browser.sendDevToolsMethod(method, params: String(decoding: data, as: UTF8.self)) { v, e in
                continuation.resume(returning: (v, e))
            }
        }
        if let error {
            let dialog = browser.pendingDialog
            browser.pendingDialog = nil
            throw Failure(message: error, dialog: dialog)
        }
        guard let text = value?.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: text)) as? [String: Any] else {
            throw Failure(message: "Invalid Chromium response.")
        }
        return object
    }
}
