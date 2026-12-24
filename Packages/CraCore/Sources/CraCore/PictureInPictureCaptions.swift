import CoreGraphics
import Foundation

/// Subtitles on the Picture in Picture window. Chromium's window shows the video's pixels only, so a site's subtitles
/// (its `<track>` cues, or text its player lays over the video) stay behind in the page: `script` reads the line that
/// shows there, and Cra draws it over the window. It shows what the player shows, so the site's own subtitle switch
/// turns it on and off. Text a player paints on a canvas can't be read.
public enum PictureInPictureCaptions {
    public static let maxLines = 4
    public static let maxLength = 400
    /// The dark box behind the lines.
    public static let boxAlpha: CGFloat = 0.6
    public static let boxRadius: CGFloat = 4

    /// The line to show for what the page said (PictureInPictureCaptionScript: its showing tracks' cues, then its
    /// player's own text): the track's, which the site declares as its subtitles, else the player's, else none.
    public static func line(from said: String) -> String {
        let sources = (try? JSONDecoder().decode([String].self, from: Data(said.utf8))) ?? []
        return sources.lazy.map(text).first { !$0.isEmpty } ?? ""
    }

    /// Lines from one source, as the window draws them: trimmed lines, no empty ones, the last `maxLines`.
    public static func text(_ raw: String) -> String {
        let lines = raw.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
        return String(lines.suffix(maxLines).joined(separator: "\n").prefix(maxLength))
    }

    /// The type grows with the window, within what reads.
    public static func fontSize(width: CGFloat) -> CGFloat { min(max((width * 0.042).rounded(), 11), 32) }

    /// How far above the window's bottom edge the lines sit: clear of the scrubber while the controls show. In a tall
    /// window they rest higher than that already, and stay.
    public static func bottom(in size: CGSize, controlsShown: Bool) -> CGFloat {
        let rest = max(6, (size.height * 0.05).rounded())
        return controlsShown ? max(rest, PictureInPictureScrubber.track(in: size).maxY + 8) : rest
    }
}
