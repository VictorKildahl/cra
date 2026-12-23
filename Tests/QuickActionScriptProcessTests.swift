import Foundation

enum QuickActionScriptProcessTests {
    /// How long a call that answers may take. Only a hung one gets there: with every suite running at once, the helper
    /// alone can take over 2 seconds to start.
    private static let answers: TimeInterval = 30

    static func run(executable: URL) throws {
        let github = #"""
            if (args.length !== 1) { return null; }
            const repo = currentURL?.match(/^https:\/\/github\.com\/([^/]+\/[^/]+)/)?.[1];
            return repo ? `https://github.com/${repo}/pull/${args[0]}` : null;
            """#
        var actions = QuickActions(["work": "https://example.test/team"])
        precondition(actions.save(alias: "gh", action: .javaScript(github)) == nil)
        let url = "https://github.com/team/app/issues"
        let invocation = actions.invocation(for: "gh 123", currentURL: url)!
        precondition(invocation.resolve(executable: executable, timeout: answers) == "https://github.com/team/app/pull/123")
        precondition(actions.invocation(for: "gh 123", currentURL: nil)?.resolve(executable: executable, timeout: answers) == nil)
        precondition(actions.invocation(for: "work", currentURL: url) == nil)
        precondition(actions.invocation(for: "npm zod", currentURL: url) == nil)

        // The user writes only the body. Runtime failures and non-string values all return to the original query.
        for script in [
            "return null;", "return undefined;", "return 42;", "return {url: 'https://example.test'};",
            "return false;", "return true;", "return 0;", "return -0;", "return NaN;", "return Infinity;",
            "return '';", "return '   ';", "return [];", "return ['https://example.test'];",
            "return 0n;", "return new String('https://example.test');",
            "return {toJSON() { return 'https://example.test'; }};",
            "throw new Error('test');", "(not valid javascript", "const value = 42;",
            "return Promise.resolve('https://example.test');", "return 'javascript:alert(1)';",
            "return 'https://example.test/' + 'a'.repeat(8193);",
            "return cra.session.fetch('https://example.test');",
            "return command;", "return document.URL;", "return fetch('https://example.test');",
        ] {
            precondition(actions.save(alias: "test", action: .javaScript(script), replacing: "test") == nil)
            let failed = actions.invocation(for: "test original query", currentURL: url)!
            precondition(failed.resolve(executable: executable, timeout: answers) == nil, "Did not fall back after: \(script)")
        }
        precondition(actions.save(alias: "loop", action: .javaScript("while (true) {}")) == nil)
        precondition(actions.invocation(for: "loop", currentURL: nil)?.resolve(executable: executable, timeout: 0.2) == nil)
        precondition(invocation.resolve(executable: executable, timeout: answers) == "https://github.com/team/app/pull/123",
                     "A previous timeout must not affect later invocations")

        let inspect = #"""
            if (currentURL !== null || args[0] !== 'a"b' || args[1] !== "é") { return null; }
            return "https://example.test/" + encodeURIComponent(args.join(" "));
            """#
        precondition(actions.save(alias: "inspect", action: .javaScript(inspect)) == nil)
        let unusual = actions.invocation(for: "inspect a\"b é", currentURL: nil)!
        precondition(unusual.resolve(executable: executable, timeout: answers) == "https://example.test/a%22b%20%C3%A9")
        print("Dynamic Quick Action dispatch, snippet body, context, fallback and timeout checks passed")
    }
}
