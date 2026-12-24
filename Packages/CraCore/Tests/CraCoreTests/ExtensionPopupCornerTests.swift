@testable import CraCore
import CoreGraphics
import Testing

/// Where an extension's popup opens without a button: Arc's window corner (#1703).
struct ExtensionPopupCornerTests {
    /// Arc 1.177, measured: a 1280 × 1084 window at x 43 and at x 224 (top on the menu bar of a 1117 pt screen) opened
    /// the popup from its shortcut 40 pt right and 10 pt down of the window's top left both times, sidebar shown or hidden.
    @Test(.bug("https://github.com/crabrowser/cra/issues/1703"))
    func aShortcutsPopupOpensAtTheWindowsTopLeft() {
        let window = CGRect(x: 43, y: 0, width: 1280, height: 1084)
        #expect(ExtensionPopupCorner.anchor(inWindow: window) == CGPoint(x: 83, y: 1074))
        // It moves with the window, not with the screen.
        #expect(ExtensionPopupCorner.anchor(inWindow: window.offsetBy(dx: 181, dy: -200)) == CGPoint(x: 264, y: 874))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1703"))
    func onlyAPopupWithoutAButtonGoesToTheCorner() {
        // The shortcut and the command bar's row press no button.
        #expect(ExtensionPopupCorner.hangsFromWindowCorner(pressedButton: false, popover: false))
        // A toolbar, sidebar or menu button: under it.
        #expect(!ExtensionPopupCorner.hangsFromWindowCorner(pressedButton: true, popover: false))
        // The popover (#1379) points at a button, so it stays under the toolbar.
        #expect(!ExtensionPopupCorner.hangsFromWindowCorner(pressedButton: false, popover: true))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1703"))
    func theCornerHoldsTheLeftEdgeAndAButtonTheRight() {
        let anchor = CGPoint(x: 500, y: 900)
        // At the corner a wider page grows to the right; under a button, to the left.
        #expect(ExtensionPopupCorner.topLeft(anchor: anchor, edge: .topLeft, width: 300, offset: .zero) == CGPoint(x: 500, y: 900))
        #expect(ExtensionPopupCorner.topLeft(anchor: anchor, edge: .topLeft, width: 720, offset: .zero) == CGPoint(x: 500, y: 900))
        #expect(ExtensionPopupCorner.topLeft(anchor: anchor, edge: .topRight, width: 300, offset: .zero) == CGPoint(x: 200, y: 900))
        // Moved by where the user dragged the last one to.
        #expect(ExtensionPopupCorner.topLeft(anchor: anchor, edge: .topLeft, width: 300, offset: CGPoint(x: 20, y: -30))
                == CGPoint(x: 520, y: 870))
    }

    @Test(.bug("https://github.com/crabrowser/cra/issues/1703"))
    func aDropIsKeptFromWherePopupWouldHaveOpened() {
        let anchor = CGPoint(x: 500, y: 900)
        for edge in [ExtensionPopupCorner.Edge.topLeft, .topRight] {
            let dropped = CGPoint(x: 610, y: 850)
            let offset = ExtensionPopupCorner.offset(dropped: dropped, anchor: anchor, edge: edge, width: 300)
            // The next popup of the same width opens where this one was dropped.
            #expect(ExtensionPopupCorner.topLeft(anchor: anchor, edge: edge, width: 300, offset: offset) == dropped)
        }
        #expect(ExtensionPopupCorner.offset(dropped: CGPoint(x: 610, y: 850), anchor: anchor, edge: .topLeft, width: 300)
                == CGPoint(x: 110, y: -50))
    }

    /// "Attach popups to their icon" (#1379) with the toolbar hidden: a popup run from the menu bar or its shortcut has no
    /// icon to point at, so it opens as with the setting off, in Arc's window at the window's corner.
    @Test(.bug("https://github.com/crabrowser/cra/issues/2434"))
    func aPopoverWithNoIconToPointAtOpensAsArcsWindow() {
        let noIcon = ExtensionPopupStyle.popover.shown(pressedButton: false, toolbarShown: false)
        #expect(noIcon == .window)
        #expect(ExtensionPopupCorner.hangsFromWindowCorner(pressedButton: false, popover: noIcon == .popover))
        // The toolbar is there to point at, or a button was pressed (the sidebar's, with the toolbar hidden).
        #expect(ExtensionPopupStyle.popover.shown(pressedButton: false, toolbarShown: true) == .popover)
        #expect(ExtensionPopupStyle.popover.shown(pressedButton: true, toolbarShown: false) == .popover)
        // Switched off, it is Arc's window whatever shows.
        for pressed in [true, false] {
            for toolbar in [true, false] {
                #expect(ExtensionPopupStyle.window.shown(pressedButton: pressed, toolbarShown: toolbar) == .window)
            }
        }
    }
}
