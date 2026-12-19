import Foundation
import FoundationModels

@available(macOS 26.0, *)
@Generable
private struct TestAnswer {
    var title: String
    var tabs: [Int]
}

@main
struct MaxProviderTests {
    static func main() async throws {
        guard #available(macOS 26.0, *) else { return }
        precondition(MaxProvider.selected == .apple)
        precondition(MaxProvider.apple.executable == nil)
        precondition(MaxProvider.codex.arguments.contains("--ignore-user-config"))
        precondition(MaxProvider.claude.arguments.contains("--strict-mcp-config"))
        let fixture = URL(fileURLWithPath: CommandLine.arguments[1])
        let defaults = UserDefaults.standard
        defer { defaults.removeObject(forKey: MaxProvider.key) }
        for provider in [MaxProvider.codex, .claude] {
            defaults.set(provider.rawValue, forKey: MaxProvider.key)
            let raw = try await MaxProvider.content(TestAnswer.generationSchema, "Group titles", "Synthetic title") { selected in
                precondition(selected == provider)
                return fixture
            }
            let result = try TestAnswer(raw)
            precondition(result.title == provider.rawValue && result.tabs == [1])
            do {
                _ = try await MaxProvider.content(TestAnswer.generationSchema, "", "") { _ in nil }
                fatalError("Unavailable provider accepted")
            } catch {}
        }
        defaults.removeObject(forKey: MaxProvider.key)
        let input = #"{"title":"Travel","tabs":[1,2]}"#
        let text = try await MaxProvider.run(input, executable: URL(fileURLWithPath: "/bin/cat"), arguments: [])
        precondition(text == input)
        for reply in [text, "```json\n\(text)\n```"] {
            let answer = try TestAnswer(MaxProvider.decode(reply))
            precondition(answer.title == "Travel" && answer.tabs == [1, 2])
        }
        for invalid in ["{}", "[]", "not JSON", "{\"title\":\"partial\""] {
            do {
                _ = try TestAnswer(MaxProvider.decode(invalid))
                fatalError("Invalid answer accepted")
            } catch {}
        }
        do {
            _ = try await MaxProvider.run(input, executable: URL(fileURLWithPath: "/usr/bin/false"), arguments: [])
            fatalError("Failed process accepted")
        } catch {}
        let task = Task { try await MaxProvider.run(input, executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["10"]) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        do {
            _ = try await task.value
            fatalError("Cancelled process returned a result")
        } catch is CancellationError {}
        print("Max provider tests passed")
    }
}
