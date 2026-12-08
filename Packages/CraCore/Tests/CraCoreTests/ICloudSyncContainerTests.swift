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
}
