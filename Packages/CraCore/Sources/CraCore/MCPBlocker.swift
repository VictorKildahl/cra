import Foundation

/// A non-JavaScript browser prompt or external app block surfaced read-only to MCP callers.
public struct MCPBlocker: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case externalApp = "external_app"
    }

    public enum State: String, Equatable, Sendable {
        case blocked, waiting, denied, ignored, cancelled
    }

    public let id: UUID
    public let kind: Kind
    public let state: State
    public let scheme: String?
    public let origin: String?
    public let detail: String?

    public init(
        id: UUID = UUID(),
        kind: Kind,
        state: State,
        scheme: String? = nil,
        origin: String? = nil,
        detail: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.state = state
        self.scheme = scheme.flatMap(Self.sanitizeScheme)
        self.origin = origin
        self.detail = detail
    }

    /// Extracts and validates an RFC 3986 scheme without leaking any target path, address, or query.
    public static func sanitizeScheme(_ raw: String) -> String? {
        guard let colon = raw.firstIndex(of: ":") else { return nil }
        let head = raw[..<colon].lowercased()
        guard let first = head.unicodeScalars.first,
              (first.value >= 97 && first.value <= 122),
              head.unicodeScalars.allSatisfy({ s in
                  let v = s.value
                  return (v >= 97 && v <= 122) || (v >= 48 && v <= 57) || v == 43 || v == 45 || v == 46
              }) else { return nil }
        return head + ":"
    }

    public var dictionary: [String: Any] {
        var dict: [String: Any] = ["kind": kind.rawValue, "state": state.rawValue]
        if let scheme { dict["scheme"] = scheme }
        if let origin { dict["origin"] = origin }
        if let detail { dict["detail"] = detail }
        return dict
    }
}
