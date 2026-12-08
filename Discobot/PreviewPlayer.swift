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
