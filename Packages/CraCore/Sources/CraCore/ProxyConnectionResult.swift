import Foundation

public enum ProxyConnectionResult: Equatable, Sendable {
    case success(exitIP: String?)
    case unreachable
    case authenticationRequired
    case httpError(Int)

    public static func completed(status: Int, body: String) -> ProxyConnectionResult {
        switch status {
        case 0:
            return .unreachable
        case 200:
            return .success(exitIP: exitIP(body))
        case 407:
            return .authenticationRequired
        default:
            return .httpError(status)
        }
    }

    public static func exitIP(_ body: String) -> String? {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ip = object["ip"] as? String,
           !ip.isEmpty {
            return ip
        }
        return trimmed.isEmpty || trimmed.count > 80 || trimmed.contains(where: \.isWhitespace) ? nil : trimmed
    }
}
