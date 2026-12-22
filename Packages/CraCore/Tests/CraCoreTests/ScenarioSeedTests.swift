import Foundation
import Testing
@testable import CraCore

/// Every scenario's seeded data files (`seed sidebar.json {…}` in Tests/Scenarios) load as Cra loads them at launch.
/// A seed Cra can't decode is set aside as .corrupt and the run starts from a fresh file instead, so every check after
/// it fails for a reason that has nothing to do with the change (19 Dec 2026: PR #2024's scenario seeded tab IDs that
/// weren't hex and was never run, since running one needs the engine; CI runs no scenario on a pull request). This
/// runs on every pull request, without the app.
struct ScenarioSeedTests {
    static let scenarios = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Tests/Scenarios", isDirectory: true)

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// A scenario that seeds a broken file on purpose says so on the line before: `# seed-unreadable`.
    static let unreadableOnPurpose = "# seed-unreadable"

    struct Seed: CustomStringConvertible {
        let scenario: String, line: Int, file: String, json: String
        var description: String { "\(scenario):\(line) \(file)" }
    }

    static func seeds() throws -> [Seed] {
        let names = try FileManager.default.contentsOfDirectory(atPath: scenarios.path).filter { $0.hasSuffix(".scenario") }.sorted()
        var found: [Seed] = []
        for name in names {
            let lines = try String(contentsOf: scenarios.appendingPathComponent(name), encoding: .utf8)
                .components(separatedBy: "\n")
            for (i, line) in lines.enumerated() where line.hasPrefix("seed ") {
                if i > 0, lines[i - 1].trimmingCharacters(in: .whitespaces) == unreadableOnPurpose { continue }
                let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                guard parts.count == 3 else { continue }
                found.append(Seed(scenario: name, line: i + 1, file: String(parts[1]), json: String(parts[2])))
            }
        }
        return found
    }

    /// The type Cra decodes each data-folder file as (SidebarStore's JSONStores).
    static func decodes(_ seed: Seed) -> String? {
        let data = Data(seed.json.utf8)
        do {
            switch seed.file {
            case "sidebar.json": _ = try decoder.decode(SidebarDocument.self, from: data)
            case "settings.json": _ = try decoder.decode(AppSettings.self, from: data)
            case "windows.json": _ = try decoder.decode(WindowPrefs.self, from: data)
            case "history.json": _ = try decoder.decode([HistoryEntry].self, from: data)
            case "archive.json": _ = try decoder.decode([ArchivedItem].self, from: data)
            case "quick-actions.json", "quick-action-scripts.json": _ = try decoder.decode([String: String].self, from: data)
            default: return nil
            }
            return nil
        } catch {
            return "\(seed): \(error)"
        }
    }

    @Test func everySeededDataFileLoadsAsCraLoadsIt() throws {
        let seeds = try Self.seeds()
        #expect(seeds.count > 100, "the scenarios were found (\(seeds.count) seeds)")
        let broken = seeds.compactMap(Self.decodes)
        #expect(broken.isEmpty, "seeds Cra would set aside as .corrupt:\n\(broken.joined(separator: "\n"))")
    }

    @Test func aTabIDThatIsNotHexIsCaught() {
        let seed = Seed(scenario: "example.scenario", line: 1, file: "sidebar.json", json: """
            {"version":1,"spaceOrder":[],"spaces":[],"items":[{"id":"T0000000-0000-0000-0000-000000000001","children":[],\
            "isUnread":false,"createdAt":"2026-11-06T08:00:00Z","data":{"tab":{"_0":{"url":"data:text/html,a","title":"A"}}}}]}
            """)
        #expect(Self.decodes(seed) != nil)
        let fixed = Seed(scenario: seed.scenario, line: 1, file: seed.file,
                         json: seed.json.replacingOccurrences(of: "T0000000", with: "B0000000"))
        #expect(Self.decodes(fixed) == nil, "\(Self.decodes(fixed) ?? "")")
    }
}
