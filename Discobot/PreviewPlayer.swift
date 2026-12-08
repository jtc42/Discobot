import AVFoundation

// Singleton AVQueuePlayer instance for the application.
// Analogous to ApplicationMusicPlayer.shared
final class PreviewPlayer {
    static let shared = PreviewPlayer()
    let player = AVQueuePlayer()

    /// Whether playback is intended to be running; used to resume after skipping a failed item
    private var wantsPlayback = false
    /// Status observations for queued items, used to detect items that fail to load
    private var statusObservations: [NSKeyValueObservation] = []
    /// Observer for items that fail part-way through playback
    private var failureObserver: NSObjectProtocol?
    /// Observers for audio session interruptions and route changes
    private var interruptionObserver: NSObjectProtocol?
    private var routeChangeObserver: NSObjectProtocol?
    /// Whether an interruption began while previews were playing
    private var interruptedWhilePlaying = false

    /// Called on the main queue when the system stops preview playback and it won't resume
    /// automatically (e.g. headphones unplugged, or an interruption that doesn't allow resuming),
    /// so the UI can reflect that previews are no longer playing.
    var onPlaybackStoppedExternally: (() -> Void)?

    private init() {
        // The default (.soloAmbient) category is silenced by the ring/silent switch,
        // which makes previews appear broken on muted devices.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)

        failureObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.failedToPlayToEndTimeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let item = notification.object as? AVPlayerItem else { return }
            self?.skip(failedItem: item)
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            self?.handleInterruption(notification)
        }

        routeChangeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            self?.handleRouteChange(notification)
        }
    }

    /// Replaces the queue with previews for `urls` and starts playing.
    func playQueue(urls: [URL]) {
        removeAllItems()
        for url in urls {
            let item = AVPlayerItem(url: url)
            // Items can fail to load (bad URL, network error) before or after becoming current
            statusObservations.append(item.observe(\.status) { [weak self] item, _ in
                guard item.status == .failed else { return }
                DispatchQueue.main.async {
                    self?.skip(failedItem: item)
                }
            })
            player.insert(item, after: nil)
        }
        play()
    }

    func play() {
        wantsPlayback = true
        player.play()
    }

    func pause() {
        wantsPlayback = false
        player.pause()
    }

    func removeAllItems() {
        wantsPlayback = false
        statusObservations.removeAll()
        player.removeAllItems()
    }

    /// Resumes after interruptions (calls, Siri, alarms) when the system allows it,
    /// otherwise reports that playback has stopped.
    private func handleInterruption(_ notification: Notification) {
        guard let info = notification.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue)
        else { return }

        switch type {
        case .began:
            // The system has already paused the player
            interruptedWhilePlaying = wantsPlayback && player.currentItem != nil
        case .ended:
            guard interruptedWhilePlaying else { return }
            interruptedWhilePlaying = false
            let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume) {
                player.play()
            } else {
                stoppedExternally()
            }
        @unknown default:
            break
        }
    }

    /// AVPlayer pauses automatically when the current output (e.g. headphones) disappears.
    private func handleRouteChange(_ notification: Notification) {
        guard let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              AVAudioSession.RouteChangeReason(rawValue: reasonValue) == .oldDeviceUnavailable,
              wantsPlayback
        else { return }
        stoppedExternally()
    }

    private func stoppedExternally() {
        pause()
        onPlaybackStoppedExternally?()
    }

    /// Removes a failed item so one bad preview doesn't stall the rest of the queue.
    private func skip(failedItem item: AVPlayerItem) {
        print("Skipping preview that failed to play: \(item.error?.localizedDescription ?? "unknown error")")
        if player.currentItem === item {
            player.advanceToNextItem()
            // A failure stops the player, so resume if we were meant to be playing
            if wantsPlayback {
                player.play()
            }
        } else if player.items().contains(item) {
            // Failed while preloading further down the queue
            player.remove(item)
        }
    }
}
