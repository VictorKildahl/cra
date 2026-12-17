import Foundation

/// Cra publishes the same notes for both CPUs. Keep the version pinned even on Stable.
public enum UpdateChangelog {
    public static func url(version: String) -> URL? {
        guard version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil else { return nil }
        return URL(string: "https://api.github.com/repos/VictorKildahl/cra/releases/tags/v\(version)")
    }

    /// Skip the release title, sponsors and download instructions. Older releases use Highlights lists.
    public static func changes(in body: String) -> [String] {
        let lines = body.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        var changes: [String] = []
        var heading: String?
        for line in lines where !line.isEmpty {
            if line.hasPrefix("**"), let end = line.dropFirst(2).range(of: "**") {
                heading = line == "**Highlights**" ? nil : String(line[..<end.upperBound])
            } else if line.hasPrefix("- ") {
                changes.append(String(line.dropFirst(2)))
                heading = nil
            } else if let title = heading {
                changes.append("\(title) — \(line)")
                heading = nil
            }
        }
        return changes
    }
}
