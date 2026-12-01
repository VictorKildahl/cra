import CraCore
import Testing

/// Arc 1.176.0's Rename Space… dialog, from the space menu on the sidebar's empty part (captured 30 Nov 2026).
struct SpaceRenameDialogTests {
    @Test func titleNamesTheSpaceInCurlyQuotes() {
        #expect(SpaceRenameDialog.title("TEST") == "Rename “TEST”")
    }

    /// Cancel with its ESC key at the left, the blue Rename with its ↩ key last; Rename is dimmed while the field
    /// is empty.
    @Test func renameIsTheDefaultAndCancelTheEscape() {
        let actions = DialogActions(SpaceRenameDialog.actions)
        #expect(actions.buttons == [DialogAction("Rename"), DialogAction("Cancel", role: .cancel)])
        #expect(actions.trailingOrder == [1, 0])
        #expect(actions.key(at: 0) == "↩")
        #expect(actions.key(at: 1) == "ESC")
        #expect(!actions.isEnabled(at: 0, input: " ", requiresInput: true))
        #expect(actions.isEnabled(at: 0, input: "Work", requiresInput: true))
    }

    /// Rename writes the name trimmed and cut to a space's length, and writes nothing when that leaves the name
    /// empty or as it was.
    @Test func renameWritesOnlyANewName() {
        #expect(SpaceRenameDialog.newName("  Work \n", current: "TEST") == "Work")
        #expect(SpaceRenameDialog.newName("TEST", current: "TEST") == nil)
        #expect(SpaceRenameDialog.newName(" TEST ", current: "TEST") == nil)
        #expect(SpaceRenameDialog.newName(" \t", current: "TEST") == nil)
        let long = String(repeating: "W", count: Space.maximumTitleLength + 10)
        #expect(SpaceRenameDialog.newName(long, current: "TEST") == String(repeating: "W", count: Space.maximumTitleLength))
    }
}
