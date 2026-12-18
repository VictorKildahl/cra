import Foundation
import CraCore
import Testing

/// A page an extension opens by itself stays out of sight when it belongs to another space's profile (#1792).
struct ExtensionPageForwardTests {
    let work = UUID(), hobbies = UUID(), tab = UUID()

    /// Browsec's sale page, from the profile of a space the window isn't on: it waits there. Cra switched to that space.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1792"))
    func anUnaskedPageForAnotherSpaceStaysBehind() {
        #expect(!ExtensionPagePlacement.comesForward(.create(inSpace: hobbies), focused: work, spaceOfTab: { _ in nil }, askedByCra: false))
        #expect(!ExtensionPagePlacement.comesForward(.select(tab: tab), focused: work, spaceOfTab: { _ in self.hobbies }, askedByCra: false))
    }

    /// From the space in front (a toolbar button, a page's own extension), it opens as in Chrome.
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1792"))
    func anUnaskedPageForThisSpaceComesForward() {
        #expect(ExtensionPagePlacement.comesForward(.create(inSpace: work), focused: work, spaceOfTab: { _ in nil }, askedByCra: false))
        #expect(ExtensionPagePlacement.comesForward(.select(tab: tab), focused: work, spaceOfTab: { _ in self.work }, askedByCra: false))
    }

    /// What Cra opens itself (an options page from Settings ▸ Extensions) goes to its space, as before (#107).
    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1792"))
    func whatCraOpensAlwaysComesForward() {
        #expect(ExtensionPagePlacement.comesForward(.create(inSpace: hobbies), focused: work, spaceOfTab: { _ in nil }, askedByCra: true))
    }
}
