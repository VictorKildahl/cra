import CraCore
import Testing

struct UpdateChangelogTests {
    @Test func releaseTag() {
        #expect(UpdateChangelog.url(version: "1.0.1")?.lastPathComponent == "v1.0.1")
        #expect(UpdateChangelog.url(version: "../latest") == nil)
    }

    @Test func publishedNotes() {
        let body = "## Cra 1.0.1\r\nDownloads: Cra.zip\r\n**Sync** (#12)\r\nDetails\r\n**Tabs**\r\n- Fixed dragging"
        #expect(UpdateChangelog.changes(in: body) == ["**Sync** — Details", "Fixed dragging"])
        #expect(UpdateChangelog.changes(in: "**Highlights**\n- **Spaces** now sync") == ["**Spaces** now sync"])
        #expect(UpdateChangelog.changes(in: "Download Cra.zip").isEmpty)
    }
}
