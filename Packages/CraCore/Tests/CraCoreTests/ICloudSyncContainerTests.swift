import Foundation
import Testing

/// What a signed build tells macOS about Cra's iCloud container (scripts/build.sh, NSUbiquitousContainers in Info.plist).
struct ICloudSyncContainerTests {
    private static let buildScript = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("scripts/build.sh")

    /// GitHub #1368: Settings ▸ Sync's files showed as a "Cra" folder in iCloud Drive, among the person's own documents,
    /// where Arc's and Crest's sync is app data (System Settings ▸ iCloud ▸ Manage lists it). The container stays the
    /// same, so Macs on an older Cra and the iPhone (which reads it with url(forUbiquityContainerIdentifier:)) still sync
    /// with it; only iCloud Drive stops showing it.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1368"))
    func theSyncContainerIsNotAFolderInICloudDrive() throws {
        let script = try String(contentsOf: Self.buildScript, encoding: .utf8)
        let lines = script.split(separator: "\n").filter { $0.contains("NSUbiquitousContainerIsDocumentScopePublic") }
        #expect(lines.count == 1, "build.sh names the container's iCloud Drive visibility once")
        #expect(lines.allSatisfy { $0.contains("NSUbiquitousContainerIsDocumentScopePublic bool false") },
                "and keeps it out of iCloud Drive: \(lines)")
        #expect(script.contains("icloud-services:0 string CloudDocuments"), "the same iCloud Documents container syncs")
    }

    /// GitHub #1670: a profile that turns iCloud Drive off leaves CloudKit on, so a build that syncs through CloudKit
    /// claims it beside iCloud Documents (same container), and only when the profile allows it: macOS won't launch an
    /// app that claims more than its profile.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1670"))
    func cloudKitIsClaimedWhenTheProfileAllowsIt() throws {
        let script = try String(contentsOf: Self.buildScript, encoding: .utf8)
        #expect(script.contains("icloud-services:0 string CloudDocuments"), "iCloud Documents stays first, for older Macs and the iPhone")
        #expect(script.contains("icloud-services:1 string CloudKit"))
        #expect(script.contains(#"if [ "$services" = "*" ] || grep -qx '[[:space:]]*CloudKit' <<<"$services"; then"#),
                "only when the profile grants CloudKit")
        #expect(script.contains("Print :Entitlements:com.apple.developer.aps-environment"), "push only when the profile carries it")
    }
}
