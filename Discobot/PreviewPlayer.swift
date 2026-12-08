import AVFoundation
import MusicKit

/// The app's shared preview audio output.
///
/// Owns the audio session and a small set of `PreviewChannel`s, one per nearby feed item, and mixes
/// between them by volume so previews can crossfade as the feed scrolls.
@MainActor
final class PreviewPlayer {
    static let shared = PreviewPlayer()

    /// ID of the item whose preview is current (the card the feed has settled on)
    var currentID: MusicItemID?

    /// Called when the current channel's queue runs out while playing.
    var onQueueFinished: (() -> Void)?

    /// Called when the system stops preview playback and it won't resume automatically
    /// (e.g. headphones unplugged, or an interruption that doesn't allow resuming),
    /// so the UI can reflect that previews are no longer playing.
    var onPlaybackStoppedExternally: (() -> Void)?

    private var channels: [MusicItemID: PreviewChannel] = [:]
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?

    private init() {
        // The default (.soloAmbient) category is silenced by the ring/silent switch,
        // which makes previews appear broken on muted devices.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                self?.handleInterruption(notification)
            }
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                self?.handleRouteChange(notification)
            }
        }
    }

    // MARK: - Channels

    /// The channel for the current item, if one has been loaded
    var currentChannel: PreviewChannel? {
        currentID.flatMap { channels[$0] }
    }

    func hasChannel(for id: MusicItemID) -> Bool {
        channels[id] != nil
    }

    /// Adds a silent, paused channel for `id` playing `urls`, unless one already exists.
    func addChannel(for id: MusicItemID, urls: [URL]) {
        guard channels[id] == nil else { return }
        let channel = PreviewChannel(urls: urls)
        channel.onFinished = { [weak self] in
            // Neighbouring channels finishing while faded in mid-scroll don't count
            guard let self, self.currentID == id else { return }
            self.onQueueFinished?()
        }
        channels[id] = channel
    }

    /// Discards channels for any items not in `ids`.
    func retainChannels(for ids: Set<MusicItemID>) {
        for (id, channel) in channels where !ids.contains(id) {
            channel.invalidate()
            channels[id] = nil
        }
    }

    /// Discards all channels.
    func removeAll() {
        channels.values.forEach { $0.invalidate() }
        channels.removeAll()
        currentID = nil
    }

    // MARK: - Mixing

    /// Sets each channel's volume, playing channels that are audible and pausing the rest.
    /// Channels not in `volumes` are silenced.
    func setVolumes(_ volumes: [MusicItemID: Float]) {
        for (id, channel) in channels {
            let volume = volumes[id] ?? 0
            channel.volume = volume
            if volume > 0, !channel.isPlaying {
                channel.play()
            } else if volume == 0, channel.isPlaying {
                channel.pause()
            }
        }
    }

    func pauseAll() {
        channels.values.forEach { $0.pause() }
    }

    // MARK: - Current channel controls

    func skipToNext() {
        currentChannel?.skipToNext()
    }

    func skipToPrevious() {
        currentChannel?.skipToPrevious()
    }

    func replayCurrent() {
        currentChannel?.restart()
    }

    // MARK: - System events

    /// Resumes after interruptions (calls, Siri, alarms) when the system allows it,
    /// otherwise reports that playback has stopped.
    private func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue)
        else { return }

        // The system pauses the players itself, but channels still record that they should be playing
        let interruptedChannels = channels.values.filter(\.isPlaying)
        guard type == .ended, !interruptedChannels.isEmpty else { return }

        let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
        if AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume) {
            interruptedChannels.forEach { $0.play() }
        } else {
            stoppedExternally()
        }
    }

    /// AVPlayer pauses automatically when the current output (e.g. headphones) disappears.
    private func handleRouteChange(_ notification: Notification) {
        guard let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: reasonValue) == .oldDeviceUnavailable,
              channels.values.contains(where: \.isPlaying)
        else { return }
        stoppedExternally()
    }

    private func stoppedExternally() {
        pauseAll()
        onPlaybackStoppedExternally?()
    }
}
