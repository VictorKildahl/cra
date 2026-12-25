import Foundation

/// Exact bare `Cra --help` / `Cra -h` handling before AppKit or Chromium starts.
/// Without this guard, asking the app binary for help falls through to a normal GUI launch
/// (and `NewestCopy.replaceOlderRunningCopy()`). Only the exact two-argument form is
/// intercepted so `--cli`, `--mcp`, and Chromium flags keep their existing behavior.
public enum AppLaunchHelp {
    /// Concise stdout usage pointing callers to the supported shell and MCP entry points.
    public static let usageText = """
        Usage: Cra --cli help                         run browser tools from a shell
               Cra --mcp [--repl-only] <socket-path>  run the stdio MCP bridge
        """ + "\n"

    /// Returns `usageText` when `arguments` is exactly `[argv0, "--help"]` or `[argv0, "-h"]`,
    /// otherwise `nil` so every other launch path proceeds untouched.
    public static func response(for arguments: [String]) -> String? {
        guard arguments.count == 2 else { return nil }
        switch arguments[1] {
        case "--help", "-h":
            return usageText
        default:
            return nil
        }
    }
}
