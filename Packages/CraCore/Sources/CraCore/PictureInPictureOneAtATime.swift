/// One Picture in Picture window at a time, whichever engine plays the video (#1309). Chromium keeps one for all its
/// pages: a second video's replaces the first. A protected-media tab plays in WebKit, whose video goes to the system's
/// own window, and neither engine knew of the other's, so a WebKit video and a Chromium one floated side by side.
/// Now the newer one stays and the older goes back into its page.
public enum PictureInPictureOneAtATime {
    public enum Engine: Sendable { case chromium, webKit }

    /// Whether a tab whose video is in Picture in Picture, played by `engine`, takes it back into its page when
    /// another tab's video, played by `newcomer`, goes in. Chromium replaces its own already: Cra leaves that to it.
    public static func leaves(_ engine: Engine, when newcomer: Engine) -> Bool {
        !(engine == .chromium && newcomer == .chromium)
    }
}
