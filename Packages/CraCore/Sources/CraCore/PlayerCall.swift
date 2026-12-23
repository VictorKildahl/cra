import Foundation

/// A call in the sidebar player (#1054), as Arc's MiniPlayer shows one: its state's `recording
/// {canToggleMicrophone, canToggleCamera, isMicrophoneOn, isCameraOn}` beside the music card's
/// `audioVideo`.
///
/// Measured in Arc 1.176.1 (4 Dec 2026, offline copy, a local call page with Chrome's fake camera and
/// microphone): a tab that captures the camera or microphone gets a card while it is off screen, though a
/// call's sound (WebRTC) never makes the controllable media session a music card needs. At rest the card
/// shows the tab's icon on the left and, on the right, a microphone and a camera: nothing else (no play,
/// volume, hang up or Picture in Picture); open, the title row and its × as on a music card. A button runs
/// the page's media session handler (Google Meet has them) and is dimmed when the page has none (a capture
/// with no handlers still gets both buttons, dimmed). Its glyph shows what the page said with
/// `setMicrophoneActive` / `setCameraActive`; a state the page never set reads as on.
public struct PlayerCall: Equatable, Sendable {
    public var microphoneOn: Bool
    public var cameraOn: Bool
    public var canToggleMicrophone: Bool
    public var canToggleCamera: Bool

    public init(microphoneOn: Bool = true, cameraOn: Bool = true, canToggleMicrophone: Bool, canToggleCamera: Bool) {
        self.microphoneOn = microphoneOn
        self.cameraOn = cameraOn
        self.canToggleMicrophone = canToggleMicrophone
        self.canToggleCamera = canToggleCamera
    }

    /// The call of a tab that captures (`capturing`), from what `Cra.mediaSession` says: the actions the
    /// page's handlers take and the microphone and camera it set ("on" / "off", nil when never set).
    /// nil when the tab captures nothing: its card, if any, is a music card.
    public static func read(capturing: Bool, actions: [String], microphone: String?, camera: String?) -> PlayerCall? {
        guard capturing else { return nil }
        return PlayerCall(microphoneOn: microphone != "off", cameraOn: camera != "off",
                          canToggleMicrophone: actions.contains("togglemicrophone"),
                          canToggleCamera: actions.contains("togglecamera"))
    }

    /// The card's two call buttons, left to right; each runs this media session action.
    public enum Button: String, CaseIterable, Sendable {
        case microphone = "togglemicrophone"
        case camera = "togglecamera"
    }

    public func enabled(_ button: Button) -> Bool {
        button == .microphone ? canToggleMicrophone : canToggleCamera
    }

    /// Arc's glyphs (SF Symbols; AX reads them "Microphone" / "Microphone Off", "Facetime Video Call" /
    /// "Video Camera Off").
    public func symbol(_ button: Button) -> String {
        switch button {
        case .microphone: return microphoneOn ? "mic" : "mic.slash"
        case .camera: return cameraOn ? "video.fill" : "video.slash.fill"
        }
    }

    /// Arc's tooltips; a dimmed button has none, as the music card's dimmed track buttons.
    public func help(_ button: Button) -> String {
        guard enabled(button) else { return "" }
        return button == .microphone ? L10n.tr("Toggle Microphone") : L10n.tr("Toggle Camera")
    }
}

extension PlayerCall {
    /// What a change of the tab's capture does to its card.
    public enum CardChange: Equatable, Sendable {
        case none
        /// Make the tab's card: it captures and has none (a call's sound makes no music card).
        case make
        /// Remove the card: the capture ended and the card was the call's own.
        case remove
    }

    /// The card follows the capture: made when a tab starts capturing without a card, removed when the
    /// capture ends if the call made it (a music card the page had before keeps playing its part).
    public static func cardChange(capturing: Bool, hasCard: Bool, madeByCall: Bool) -> CardChange {
        if capturing { return hasCard ? .none : .make }
        return hasCard && madeByCall ? .remove : .none
    }
}
