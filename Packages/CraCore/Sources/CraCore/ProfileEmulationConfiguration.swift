import Foundation

public enum ProfileEmulationValidationError: Error, Equatable, Sendable {
    case invalidUserAgent
    case invalidAcceptLanguage
    case invalidViewport
    case invalidTimezone
    case invalidGeolocation
    case invalidTouchEmulation
}

public struct DevToolsCommand: Equatable, Sendable {
    public var method: String
    public var paramsJSON: String

    public init(method: String, paramsJSON: String) {
        self.method = method
        self.paramsJSON = paramsJSON
    }
}

/// A profile's opt-in developer emulation. Every field is independently optional; nil means the
/// browser default. Values validate rather than being repaired: malformed input never becomes a
/// different emulation configuration.
public struct ProfileEmulationConfiguration: Codable, Equatable, Sendable {
    public var userAgent: String?
    public var acceptLanguage: String?
    public var viewportWidth: Int?
    public var viewportHeight: Int?
    public var deviceScaleFactor: Double?
    public var mobile: Bool?
    public var timezoneID: String?
    public var latitude: Double?
    public var longitude: Double?
    public var accuracy: Double?
    public var touchEnabled: Bool?
    public var maxTouchPoints: Int?

    public init(
        userAgent: String? = nil,
        acceptLanguage: String? = nil,
        viewportWidth: Int? = nil,
        viewportHeight: Int? = nil,
        deviceScaleFactor: Double? = nil,
        mobile: Bool? = nil,
        timezoneID: String? = nil,
        latitude: Double? = nil,
        longitude: Double? = nil,
        accuracy: Double? = nil,
        touchEnabled: Bool? = nil,
        maxTouchPoints: Int? = nil
    ) throws {
        if let userAgent {
            guard Self.isValidUserAgent(userAgent) else { throw ProfileEmulationValidationError.invalidUserAgent }
        }
        if let acceptLanguage {
            guard userAgent != nil, Self.isValidAcceptLanguage(acceptLanguage) else { throw ProfileEmulationValidationError.invalidAcceptLanguage }
        }
        let anyViewport = viewportWidth != nil || viewportHeight != nil || deviceScaleFactor != nil || mobile != nil
        if anyViewport {
            guard let viewportWidth, let viewportHeight,
                  (1...10_000).contains(viewportWidth), (1...10_000).contains(viewportHeight),
                  let deviceScaleFactor, (0.1...10).contains(deviceScaleFactor), mobile != nil else {
                throw ProfileEmulationValidationError.invalidViewport
            }
        }
        if let timezoneID {
            guard !timezoneID.isEmpty, TimeZone(identifier: timezoneID) != nil else { throw ProfileEmulationValidationError.invalidTimezone }
        }
        let anyGeolocation = latitude != nil || longitude != nil || accuracy != nil
        if anyGeolocation {
            guard let latitude, let longitude, let accuracy,
                  (-90...90).contains(latitude), (-180...180).contains(longitude), (0...1_000_000).contains(accuracy) else {
                throw ProfileEmulationValidationError.invalidGeolocation
            }
        }
        let anyTouch = touchEnabled != nil || maxTouchPoints != nil
        if anyTouch {
            guard touchEnabled != nil, let maxTouchPoints, (1...16).contains(maxTouchPoints) else {
                throw ProfileEmulationValidationError.invalidTouchEmulation
            }
        }

        self.userAgent = userAgent
        self.acceptLanguage = acceptLanguage
        self.viewportWidth = viewportWidth
        self.viewportHeight = viewportHeight
        self.deviceScaleFactor = deviceScaleFactor
        self.mobile = mobile
        self.timezoneID = timezoneID
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
        self.touchEnabled = touchEnabled
        self.maxTouchPoints = maxTouchPoints
    }

    private enum CodingKeys: String, CodingKey {
        case userAgent
        case acceptLanguage
        case viewportWidth
        case viewportHeight
        case deviceScaleFactor
        case mobile
        case timezoneID
        case latitude
        case longitude
        case accuracy
        case touchEnabled
        case maxTouchPoints
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            userAgent: container.decodeIfPresent(String.self, forKey: .userAgent),
            acceptLanguage: container.decodeIfPresent(String.self, forKey: .acceptLanguage),
            viewportWidth: container.decodeIfPresent(Int.self, forKey: .viewportWidth),
            viewportHeight: container.decodeIfPresent(Int.self, forKey: .viewportHeight),
            deviceScaleFactor: container.decodeIfPresent(Double.self, forKey: .deviceScaleFactor),
            mobile: container.decodeIfPresent(Bool.self, forKey: .mobile),
            timezoneID: container.decodeIfPresent(String.self, forKey: .timezoneID),
            latitude: container.decodeIfPresent(Double.self, forKey: .latitude),
            longitude: container.decodeIfPresent(Double.self, forKey: .longitude),
            accuracy: container.decodeIfPresent(Double.self, forKey: .accuracy),
            touchEnabled: container.decodeIfPresent(Bool.self, forKey: .touchEnabled),
            maxTouchPoints: container.decodeIfPresent(Int.self, forKey: .maxTouchPoints)
        )
    }

    public var hasOverrides: Bool {
        userAgent != nil || acceptLanguage != nil || viewportWidth != nil || timezoneID != nil || latitude != nil || touchEnabled != nil
    }

    /// A complete page update. Groups absent from the current configuration are cleared before the
    /// present overrides are set, so editing an existing page cannot leave a removed override behind.
    public var applicationCommands: [DevToolsCommand] {
        Self.resetCommands + overrideCommands
    }

    public var overrideCommands: [DevToolsCommand] {
        var commands: [DevToolsCommand] = []
        if let userAgent {
            var params: [String: Any] = ["userAgent": userAgent]
            if let acceptLanguage { params["acceptLanguage"] = acceptLanguage }
            commands.append(DevToolsCommand(method: "Emulation.setUserAgentOverride", paramsJSON: Self.json(params)))
        } else if acceptLanguage != nil {
            // Accept-Language is meaningful only as part of Chromium's user-agent metadata override.
            // The editor always stores both together; a hand-edited language alone is intentionally inert.
        }
        if let viewportWidth, let viewportHeight, let deviceScaleFactor, let mobile {
            commands.append(DevToolsCommand(method: "Emulation.setDeviceMetricsOverride", paramsJSON: Self.json([
                "width": viewportWidth,
                "height": viewportHeight,
                "deviceScaleFactor": deviceScaleFactor,
                "mobile": mobile,
            ])))
        }
        if let timezoneID {
            commands.append(DevToolsCommand(method: "Emulation.setTimezoneOverride", paramsJSON: Self.json(["timezoneId": timezoneID])))
        }
        if let latitude, let longitude, let accuracy {
            commands.append(DevToolsCommand(method: "Emulation.setGeolocationOverride", paramsJSON: Self.json([
                "latitude": latitude,
                "longitude": longitude,
                "accuracy": accuracy,
            ])))
        }
        if let touchEnabled, let maxTouchPoints {
            commands.append(DevToolsCommand(method: "Emulation.setTouchEmulationEnabled", paramsJSON: Self.json([
                "enabled": touchEnabled,
                "maxTouchPoints": maxTouchPoints,
            ])))
        }
        return commands
    }

    public static var resetCommands: [DevToolsCommand] {
        [
            DevToolsCommand(method: "Emulation.setUserAgentOverride", paramsJSON: json(["userAgent": ""])),
            DevToolsCommand(method: "Emulation.clearDeviceMetricsOverride", paramsJSON: "{}"),
            DevToolsCommand(method: "Emulation.setTimezoneOverride", paramsJSON: json(["timezoneId": ""])),
            DevToolsCommand(method: "Emulation.clearGeolocationOverride", paramsJSON: "{}"),
            DevToolsCommand(method: "Emulation.setTouchEmulationEnabled", paramsJSON: json(["enabled": false])),
        ]
    }

    private static func json(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }

    private static func isValidUserAgent(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 512 && !value.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }

    private static func isValidAcceptLanguage(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 255,
              !value.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) else { return false }
        let pattern = #"^\*(?:;q=(?:0(?:\.\d{1,3})?|1(?:\.0{1,3})?))?$|^[A-Za-z0-9-]+(?:;q=(?:0(?:\.\d{1,3})?|1(?:\.0{1,3})?))?$"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return false }
        return value.split(separator: ",", omittingEmptySubsequences: false).allSatisfy { part in
            let token = part.trimmingCharacters(in: .whitespaces)
            return !token.isEmpty && expression.firstMatch(in: token, range: NSRange(token.startIndex..<token.endIndex, in: token)) != nil
        }
    }
}
