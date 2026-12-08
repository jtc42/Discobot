import AVFoundation

/// Plays the preview tracks for a single feed item on its own `AVQueuePlayer`.
///
/// `PreviewPlayer` keeps a few channels alive at once (the current card and its neighbours) and
/// sets their volumes to crossfade between them as the feed scrolls.
@MainActor
final class PreviewChannel {
    /// Called when the queue runs out while playing (last preview ended, or skipped/failed past it)
    var onFinished: (() -> Void)?

    /// Whether the channel is meant to be playing, as opposed to paused by us
    private(set) var isPlaying = false

    private let player = AVQueuePlayer()
    private let urls: [URL]
    /// The final item in the queue, used to detect the end of the queue
    private weak var lastItem: AVPlayerItem?
    private var statusObservations: [NSKeyValueObservation] = []
    private var notificationObservers: [NSObjectProtocol] = []

    init(urls: [URL]) {
        self.urls = urls
        // Silent until mixed in
        player.volume = 0
        enqueue()
    }

    var volume: Float {
        get { player.volume }
        set { player.volume = newValue }
    }

    /// Progress through the current preview track, from 0 to 1
    var progress: Float {
        guard let item = player.currentItem else { return 0 }
        // Duration is indefinite (NaN) until the item has loaded
        let duration = item.duration.seconds
        guard duration.isFinite, duration > 0 else { return 0 }
        return min(Float(player.currentTime().seconds / duration), 1)
    }

    func play() {
        isPlaying = true
        player.play()
    }

    func pause() {
        isPlaying = false
        player.pause()
    }

    /// Restarts the queue from the first preview, keeping the current play state.
    func restart() {
        enqueue()
        if isPlaying {
            player.play()
        }
    }

    /// Skips to the next preview, finishing the queue if this is the last one.
    func skipToNext() {
        if player.currentItem == nil || player.currentItem === lastItem {
            finish()
        } else {
            player.advanceToNextItem()
        }
    }

    /// Stops playback and removes observers. Call before discarding the channel.
    func invalidate() {
        pause()
        removeObservers()
        player.removeAllItems()
    }

    // MARK: - Queue management

    private func enqueue() {
        removeObservers()
        player.removeAllItems()

        for url in urls {
            let item = AVPlayerItem(url: url)
            // Items can fail to load (bad URL, network error) before or after becoming current
            statusObservations.append(item.observe(\.status) { [weak self] item, _ in
                guard item.status == .failed else { return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.skip(failedItem: item)
                    }
                }
            })
            // ...or part-way through playback
            notificationObservers.append(NotificationCenter.default.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                object: item,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.skip(failedItem: item)
                }
            })
            player.insert(item, after: nil)
            lastItem = item
        }

        // Checked against lastItem when fired, as that changes if a trailing item fails to load
        notificationObservers.append(NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, let item = notification.object as? AVPlayerItem,
                      item === self.lastItem
                else { return }
                self.finish()
            }
        })
    }

    private func removeObservers() {
        statusObservations.removeAll()
        notificationObservers.forEach(NotificationCenter.default.removeObserver)
        notificationObservers.removeAll()
    }

    private func finish() {
        // Only report if we're meant to be playing (not paused or silenced)
        guard isPlaying else { return }
        onFinished?()
    }

    /// Removes a failed item so one bad preview doesn't stall the rest of the queue.
    private func skip(failedItem item: AVPlayerItem) {
        print("Skipping preview that failed to play: \(item.error?.localizedDescription ?? "unknown error")")
        if player.currentItem === item {
            if item === lastItem {
                // Nothing left to skip to
                finish()
            } else {
                player.advanceToNextItem()
                // A failure stops the player, so resume if we were meant to be playing
                if isPlaying {
                    player.play()
                }
            }
        } else if player.items().contains(item) {
            // Failed while preloading further down the queue
            player.remove(item)
            lastItem = player.items().last
        }
    }
}
