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

    // MARK: Track fades

    /// Fade-out at the natural end of a track
    private static let endFadeDuration: TimeInterval = 0.8
    /// Fade-out before skipping forward or back
    private static let skipFadeDuration: TimeInterval = 0.2
    /// Fade-in at the start of each track
    private static let startFadeDuration: TimeInterval = 0.5

    /// Volume set by `PreviewPlayer` for crossfading between cards
    private var mixVolume: Float = 0
    /// Per-track fade (0 to 1), multiplied with `mixVolume`, for smooth transitions between tracks
    private var trackFade: Float = 1
    private var fadeTask: Task<Void, Never>?
    /// A skip waiting for its fade-out to finish
    private var pendingTransition: (() -> Void)?
    /// The item already fading out at its natural end, so the fade only starts once
    private weak var endFadingItem: AVPlayerItem?
    private var currentItemObservation: NSKeyValueObservation?
    private var timeObserver: Any?

    init(urls: [URL]) {
        self.urls = urls
        // Silent until mixed in
        player.volume = 0
        enqueue()
        observeTrackChanges()
    }

    var volume: Float {
        get { mixVolume }
        set {
            mixVolume = newValue
            applyVolume()
        }
    }

    var isAudioPlaying: Bool {
        player.timeControlStatus == .playing && mixVolume > 0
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
            // Restarting the same track is instant, with no fade (and undoes any end fade-out)
            player.seek(to: .zero)
            endFadingItem = nil
            fade(to: 1, over: Self.skipFadeDuration)
            return
        }
        // AVQueuePlayer drops tracks once played, so rebuild the queue from the previous track.
        // (If the queue has run out, trackIndex is trackCount, so this goes to the last track.)
        let previousIndex = max(trackIndex - 1, 0)
        transition { [weak self] in
            guard let self else { return }
            self.enqueue(startingAt: previousIndex)
            if self.isPlaying {
                self.player.play()
            }
        }
    }

    /// Skips to the next preview, finishing the queue if this is the last one.
    func skipToNext() {
        if player.currentItem == nil || player.currentItem === lastItem {
            finish()
        } else {
            transition { [weak self] in
                self?.player.advanceToNextItem()
            }
        }
    }

    /// Stops playback and removes observers. Call before discarding the channel.
    func invalidate() {
        pause()
        fadeTask?.cancel()
        removeObservers()
        currentItemObservation = nil
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        player.removeAllItems()
    }

    // MARK: - Track fades

    private func applyVolume() {
        player.volume = mixVolume * trackFade
    }

    /// Fades out quickly, then performs `action` (which changes track). A new transition requested
    /// mid-fade completes the pending one first, so rapid taps still skip once per tap.
    private func transition(_ action: @escaping () -> Void) {
        if let pending = pendingTransition {
            pendingTransition = nil
            pending()
        }
        pendingTransition = action
        fade(to: 0, over: Self.skipFadeDuration) { [weak self] in
            guard let self, let action = self.pendingTransition else { return }
            self.pendingTransition = nil
            action()
        }
    }

    /// Ramps the track fade to `target`, replacing any fade in progress.
    private func fade(to target: Float, over duration: TimeInterval, then completion: (() -> Void)? = nil) {
        fadeTask?.cancel()
        let start = trackFade
        fadeTask = Task { [weak self] in
            let steps = max(Int(duration * 60), 1)
            for step in 1...steps {
                try? await Task.sleep(for: .seconds(duration / Double(steps)))
                guard let self, !Task.isCancelled else { return }
                self.trackFade = start + (target - start) * Float(step) / Float(steps)
                self.applyVolume()
            }
            completion?()
        }
    }

    /// Fades each new track in, and fades tracks out as they reach their natural end.
    private func observeTrackChanges() {
        currentItemObservation = player.observe(\.currentItem, options: [.new]) { [weak self] player, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, player.currentItem != nil else { return }
                    self.trackFade = 0
                    self.applyVolume()
                    self.fade(to: 1, over: Self.startFadeDuration)
                }
            }
        }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let item = self.player.currentItem, item !== self.endFadingItem,
                      self.pendingTransition == nil
                else { return }
                let remaining = item.duration.seconds - time.seconds
                guard remaining.isFinite, remaining > 0, remaining <= Self.endFadeDuration else { return }
                self.endFadingItem = item
                self.fade(to: 0, over: remaining)
            }
        }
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
