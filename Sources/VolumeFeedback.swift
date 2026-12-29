import AppKit

// Reuse the Mac's own short feedback sample. Do not copy it into the bundle.
final class VolumeFeedback {
    private lazy var sound = NSSound(contentsOfFile:
        "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff",
        byReference: false) ?? NSSound(named: "Pop")
    private var gate = FeedbackGate()

    func changed(to level: Double, at time: TimeInterval, began: Bool) {
        if gate.shouldPlay(level, at:time, began:began) { preview() }
    }

    func preview() {
        guard let sound else { NSSound.beep(); return }
        if sound.isPlaying { sound.stop() }
        sound.currentTime = 0
        if !sound.play() { NSSound.beep() }
    }
}
