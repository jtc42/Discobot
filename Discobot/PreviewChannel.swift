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
    /// Every item enqueued, in order, used to work out which track is playing
    private var items: [AVPlayerItem] = []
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

    /// Number of preview tracks in the queue
    var trackCount: Int {
        urls.count
    }

    /// Index of the track playing, or `trackCount` once the queue has run out
    var trackIndex: Int {
        guard let currentItem = player.currentItem else { return trackCount }
        return items.firstIndex { $0 === currentItem } ?? 0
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

    /// How far into a track going back restarts it, rather than going to the previous track
    private static let restartThreshold: Double = 3

    /// Like a music player's back button: restarts the current track if it's past the first few
    /// seconds, otherwise goes back to the previous track.
    func skipToPrevious() {
        let isNearStart = player.currentItem == nil || player.currentTime().seconds < Self.restartThreshold
        guard isNearStart else {
            player.seek(to: .zero)
            return
        }
        // AVQueuePlayer drops tracks once played, so rebuild the queue from the previous track.
        // (If the queue has run out, trackIndex is trackCount, so this goes to the last track.)
        enqueue(startingAt: max(trackIndex - 1, 0))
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

    /// Replaces the queue with fresh items, starting playback from track `startIndex`.
    private func enqueue(startingAt startIndex: Int = 0) {
        removeObservers()
        player.removeAllItems()
        items.removeAll()

        for (index, url) in urls.enumerated() {
            let item = AVPlayerItem(url: url)
            // Keep an item for every track (even skipped ones) so trackIndex lines up with urls
            items.append(item)
            guard index >= startIndex else { continue }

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
