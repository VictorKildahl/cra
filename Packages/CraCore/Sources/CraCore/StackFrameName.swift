import Foundation

/// What Cra's log calls a frame of its own code (#1298's "a window shows tab … from …").
public enum StackFrameName {
    /// The frame in one line of `Thread.callStackSymbols`: "3   Cra   0x0000000104a3c1f4 $s3Cra…F + 124". A release's
    /// symbols are stripped into its dSYMs, and every frame is then named after the image alone ("Cra + 1688052"): those
    /// read "Cra+0x19c1f4", for `atos -o Cra.dSYM/Contents/Resources/DWARF/Cra -arch arm64 -offset 0x19c1f4`.
    public static func short(_ line: String) -> String {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard parts.count > 3 else { return "?" }
        guard parts[3] == parts[1], parts.count > 5, let offset = Int(parts[5]) else { return parts[3] }
        return "\(parts[1])+0x\(String(offset, radix: 16))"
    }
}
