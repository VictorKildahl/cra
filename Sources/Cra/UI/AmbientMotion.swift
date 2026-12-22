import QuartzCore

/// Motion that goes on for as long as something lasts: the bars while music plays, the light round a tab while an agent
/// works. The window server composites the window again for every frame of it, 120 times a second on a ProMotion display,
/// for minutes or hours. A slow, small movement looks the same at 30.
enum AmbientMotion {
    static let frameRate = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
}

extension CAAnimation {
    /// Repeats until it is removed, at AmbientMotion's frame rate.
    func repeatAsAmbient() {
        repeatCount = .infinity
        preferredFrameRateRange = AmbientMotion.frameRate
    }
}
