import CraCore
import Testing

/// Whether a browser window lays itself out for full screen (the sidebar toggle in the traffic lights' place), fed
/// with AppKit's calls and the style mask each one comes with, as measured on macOS 26.5: the mask changes only
/// after windowWillEnterFullScreen and windowWillExitFullScreen return.
struct WindowFullscreenLayoutTests {
    @Test func anEntryMovesTheToggleAsItStarts() {
        var layout = WindowFullscreenLayout()
        #expect(!layout.fullscreen)
        layout.window(.willEnter, styleMaskFullscreen: false)
        #expect(layout.fullscreen, "the toggle takes the lights' place as the window starts for full screen, as in Arc")
        layout.window(.didEnter, styleMaskFullscreen: true)
        #expect(layout.fullscreen)
    }

    @Test func aFailedEntryGivesTheWindowedLayout() {
        // Cra relaunched by its updater going back into full screen behind a locked screen: AppKit said it would
        // enter, then that it couldn't, and the toggle stayed at the left edge under the lights.
        var layout = WindowFullscreenLayout()
        layout.window(.willEnter, styleMaskFullscreen: false)
        layout.window(.didFailToEnter, styleMaskFullscreen: false)
        #expect(!layout.fullscreen, "a window that failed to enter full screen keeps the toggle right of the lights")
    }

    @Test func enteringAndLeavingGivesTheWindowedLayout() {
        var layout = WindowFullscreenLayout()
        layout.window(.willEnter, styleMaskFullscreen: false)
        layout.window(.didEnter, styleMaskFullscreen: true)
        layout.window(.willExit, styleMaskFullscreen: true)
        #expect(!layout.fullscreen, "the toggle goes back as the window starts to leave, with the lights")
        layout.window(.didExit, styleMaskFullscreen: false)
        #expect(!layout.fullscreen)
    }

    @Test func anEntryNoCallAnsweredIsWindowedOnceTheWindowIsKey() {
        // Neither windowDidEnterFullScreen nor windowDidFailToEnterFullScreen came: the window's own style mask
        // decides the next time it becomes key.
        var layout = WindowFullscreenLayout()
        layout.window(.willEnter, styleMaskFullscreen: false)
        layout.window(.becameKey, styleMaskFullscreen: false)
        #expect(!layout.fullscreen, "a windowed style mask after a will-enter gives the windowed layout")
    }

    @Test func aWindowThatLeftWithoutWillExitIsWindowed() {
        var layout = WindowFullscreenLayout()
        layout.window(.willEnter, styleMaskFullscreen: false)
        layout.window(.didEnter, styleMaskFullscreen: true)
        layout.window(.didExit, styleMaskFullscreen: false)
        #expect(!layout.fullscreen, "windowDidExitFullScreen with no will-exit before it gives the windowed layout")

        var silent = WindowFullscreenLayout()
        silent.window(.willEnter, styleMaskFullscreen: false)
        silent.window(.didEnter, styleMaskFullscreen: true)
        silent.window(.becameKey, styleMaskFullscreen: false)
        #expect(!silent.fullscreen, "a window out of full screen with no call at all is windowed once it is key")
    }

    @Test func aWindowMadeKeyOnItsWayInStaysFullscreen() {
        // AppKit makes the window key on its new Space before windowDidEnterFullScreen, the mask already set.
        var layout = WindowFullscreenLayout()
        layout.window(.willEnter, styleMaskFullscreen: false)
        layout.window(.becameKey, styleMaskFullscreen: true)
        #expect(layout.fullscreen)
        layout.window(.didEnter, styleMaskFullscreen: true)
        #expect(layout.fullscreen)
    }

    @Test func aFailedExitFollowsTheWindow() {
        // macOS 26.5 sends windowDidFailToExitFullScreen and then windowDidExitFullScreen for a window that did
        // leave (an app that isn't active): the mask, not the call's name, says where the window is.
        var left = WindowFullscreenLayout()
        left.window(.willEnter, styleMaskFullscreen: false)
        left.window(.didEnter, styleMaskFullscreen: true)
        left.window(.willExit, styleMaskFullscreen: true)
        left.window(.didFailToExit, styleMaskFullscreen: false)
        #expect(!left.fullscreen)
        left.window(.didExit, styleMaskFullscreen: false)
        #expect(!left.fullscreen)

        var stayed = WindowFullscreenLayout()
        stayed.window(.willEnter, styleMaskFullscreen: false)
        stayed.window(.didEnter, styleMaskFullscreen: true)
        stayed.window(.willExit, styleMaskFullscreen: true)
        stayed.window(.didFailToExit, styleMaskFullscreen: true)
        #expect(stayed.fullscreen, "a window still in full screen after a failed exit keeps the full-screen layout")
    }
}
