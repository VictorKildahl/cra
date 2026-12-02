import CraCore
import Testing

/// Sidebar rows tell accessibility which tab is open and whether a folder is open, as Arc's do (#1084 #1085).
struct SidebarRowAccessibilityTests {
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1085"))
    func theOpenTabsRowIsSelected() {
        #expect(SidebarRowAccessibility.selected(openInWindow: true))
        #expect(!SidebarRowAccessibility.selected(openInWindow: false))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1084"))
    func aFolderOffersTheActionThatTurnsIt() {
        #expect(SidebarRowAccessibility.folderAction(expanded: false) == .expand)
        #expect(SidebarRowAccessibility.folderAction(expanded: true) == .collapse)
        #expect(SidebarRowAccessibility.FolderAction.expand.rawValue == "Expand" && SidebarRowAccessibility.FolderAction.expand.opens)
        #expect(SidebarRowAccessibility.FolderAction.collapse.rawValue == "Collapse" && !SidebarRowAccessibility.FolderAction.collapse.opens)
    }
}
