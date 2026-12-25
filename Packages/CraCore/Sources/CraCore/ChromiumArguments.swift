import Foundation

/// The command line Cra hands to Chromium. On the everyday profile `--remote-debugging-port` and
/// `--remote-debugging-pipe` are left out: they give any program on the Mac every signed-in site, with no question.
/// Chrome refuses them on its own data folder too, but it doesn't know Cra's. "Allow remote debugging" at
/// chrome://inspect still works there, since Cra asks before each connection (#2427), and a data folder of its own
/// (`--user-data-dir`) takes the switches as Chrome does.
public enum ChromiumArguments {
    private static let debuggingSwitches: Set<String> = ["remote-debugging-port", "remote-debugging-pipe", "remote-debugging-address"]

    /// `arguments` (the program first) as Chromium gets them, and the switches left out, for the log.
    public static func forChromium(_ arguments: [String], everydayProfile: Bool) -> (kept: [String], leftOut: [String]) {
        guard everydayProfile else { return (arguments, []) }
        var kept = Array(arguments.prefix(1)), leftOut: [String] = []
        let rest = arguments.dropFirst()
        let end = rest.firstIndex { HeadlessLaunch.asChromiumReads($0) == "--" } ?? rest.endIndex
        for argument in rest[..<end] {
            if debuggingSwitches.contains(name(of: argument)) { leftOut.append(argument) } else { kept.append(argument) }
        }
        return (kept + rest[end...], leftOut)
    }

    /// A switch's name as Chromium reads it (base::CommandLine): after one dash or two, up to "=", whatever
    /// spaces are around the argument.
    private static func name(of argument: String) -> String {
        let argument = HeadlessLaunch.asChromiumReads(argument)
        guard argument.hasPrefix("-") else { return "" }
        return String(argument.dropFirst(argument.hasPrefix("--") ? 2 : 1).prefix { $0 != "=" })
    }
}
