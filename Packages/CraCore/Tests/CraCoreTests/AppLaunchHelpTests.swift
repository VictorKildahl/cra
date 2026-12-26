import CraCore
import Testing

/// Bare `Cra --help` and `Cra -h` print usage to stdout and exit before AppKit launches or replaces a running copy.
struct AppLaunchHelpTests {
    static let cases: [([String], Bool)] = [
        // Exact bare two-argument help requests
        (["/Applications/Cra.app/Contents/MacOS/Cra", "--help"], true),
        (["/Applications/Cra.app/Contents/MacOS/Cra", "-h"], true),
        (["Cra", "--help"], true),
        (["Cra", "-h"], true),
        (["", "--help"], true),
        (["", "-h"], true),

        // Missing or insufficient arguments
        ([], false),
        (["/Applications/Cra.app/Contents/MacOS/Cra"], false),
        (["Cra"], false),
        (["--help"], false),
        (["-h"], false),

        // Three or more arguments must pass through
        (["Cra", "--help", "extra"], false),
        (["Cra", "-h", "tabs_list"], false),
        (["Cra", "--help", "--json"], false),
        (["Cra", "-h", "-h"], false),

        // Existing CLI, MCP, and headless modes keep handling their own flags
        (["Cra", "--cli", "--help"], false),
        (["Cra", "--cli", "-h"], false),
        (["Cra", "--cli", "help"], false),
        (["Cra", "--mcp", "--help"], false),
        (["Cra", "--mcp", "-h"], false),
        (["Cra", "--headless", "--help"], false),
        (["Cra", "--headless=new", "-h"], false),

        // Near-misses and Chromium flags must not be intercepted
        (["Cra", "--user-data-dir=/tmp"], false),
        (["Cra", "--user-data-dir=/tmp", "--help"], false),
        (["Cra", "--remote-debugging-port=9222"], false),
        (["Cra", "--help=1"], false),
        (["Cra", "--help="], false),
        (["Cra", "-h=1"], false),
        (["Cra", "-H"], false),
        (["Cra", "--HELP"], false),
        (["Cra", "--Help"], false),
        (["Cra", "-help"], false),
        (["Cra", "--h"], false),
        (["Cra", " --help"], false),
        (["Cra", "--help "], false),
        (["Cra", " -h"], false),
        (["Cra", "--"], false),
        (["Cra", "--", "--help"], false),
        (["Cra", "--", "-h"], false),
        (["Cra", "help"], false),
        (["Cra", "https://example.com/--help"], false),
        (["Cra", "ext+container:name=Work&url=https://example.com"], false),
    ]

    @Test(arguments: cases)
    func matchesOnlyExactBareHelpOrShortHelp(arguments: [String], expectsUsage: Bool) {
        let actual = AppLaunchHelp.response(for: arguments)
        if expectsUsage {
            #expect(actual == AppLaunchHelp.usageText)
        } else {
            #expect(actual == nil)
        }
    }

    @Test func usageTextNamesSupportedEntryPointsAndEndsWithNewline() {
        let usage = AppLaunchHelp.usageText
        #expect(usage.contains("Cra --cli help"))
        #expect(usage.contains("Cra --mcp"))
        #expect(usage.hasSuffix("\n"))
    }
}
