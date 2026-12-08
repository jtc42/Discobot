import AVFoundation

// Singleton AVQueuePlayer instance for the application.
// Analogous to ApplicationMusicPlayer.shared
final class PreviewPlayer {
    static let shared = PreviewPlayer()
    let player = AVQueuePlayer()

    private init() {
        // The default (.soloAmbient) category is silenced by the ring/silent switch,
        // which makes previews appear broken on muted devices.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
    }
}
