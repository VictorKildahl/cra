/// Which window takes the keyboard when a browser window goes while a video plays in Picture in Picture. macOS's own
/// pick is the Picture in Picture window, which never takes it: no window had the keyboard, and the video stayed out
/// with its page black in the window left (#2530).
public enum KeysAfterClose {
    public struct Window: Equatable {
        public var isVideo, isClosing, onScreenHere, takesKeys, isPanel: Bool

        /// `onScreenHere`: visible, on the desktop in front. `isPanel`: hangs from another window, or is never main.
        public init(isVideo: Bool, isClosing: Bool, onScreenHere: Bool, takesKeys: Bool, isPanel: Bool) {
            self.isVideo = isVideo
            self.isClosing = isClosing
            self.onScreenHere = onScreenHere
            self.takesKeys = takesKeys
            self.isPanel = isPanel
        }
    }

    /// The place in `windows` (front to back) of the one that takes the keys, nil to leave it to macOS.
    public static func next(_ windows: [Window], appActive: Bool, someWindowHasKeys: Bool) -> Int? {
        guard appActive, !someWindowHasKeys, windows.contains(where: { $0.isVideo && $0.onScreenHere }) else { return nil }
        return windows.firstIndex { !$0.isVideo && !$0.isClosing && $0.onScreenHere && $0.takesKeys && !$0.isPanel }
    }
}
