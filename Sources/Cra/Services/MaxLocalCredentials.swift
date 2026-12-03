import Darwin
import Foundation

/// Stores the optional local Max endpoint API key outside `settings.json` in an owner-only (0600)
/// file so credentials are never synced across Macs, included in telemetry, or exposed to other users.
enum MaxLocalCredentials {
    private struct Payload: Codable {
        var apiKey: String
    }

    static var defaultFileURL: URL { AppPaths.file("max-endpoint.json") }

    static func loadAPIKey(from url: URL = defaultFileURL) -> String {
        guard let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return ""
        }
        return payload.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    static func saveAPIKey(_ apiKey: String, to url: URL = defaultFileURL) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let fm = FileManager.default
        if trimmed.isEmpty {
            guard fm.fileExists(atPath: url.path) else { return true }
            do {
                try fm.removeItem(at: url)
                return true
            } catch {
                return false
            }
        }
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(Payload(apiKey: trimmed)) else { return false }

        let staging = dir.appendingPathComponent(".\(url.lastPathComponent).tmp.\(UUID().uuidString)")
        let fd = open(staging.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        var closed = false
        defer {
            if !closed { close(fd) }
            try? fm.removeItem(at: staging)
        }
        let written = data.withUnsafeBytes { ptr -> Bool in
            guard let base = ptr.baseAddress else { return true }
            var offset = 0
            while offset < ptr.count {
                let n = Darwin.write(fd, base.advanced(by: offset), ptr.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
        guard written, fchmod(fd, 0o600) == 0 else { return false }
        closed = true
        guard close(fd) == 0 else { return false }
        return rename(staging.path, url.path) == 0
    }
}
