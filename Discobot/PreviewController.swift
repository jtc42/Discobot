import Foundation
import MusicKit
import Observation

/// Coordinates preview playback for the feed: which item is current, starting previews (and
/// stations), keeping neighbouring cards loaded, crossfading between them while scrolling,
/// and reporting progress.
@MainActor
@Observable
final class PreviewController {
    typealias Item = MusicPersonalRecommendation.Item

    /// Playback position within the current item's preview tracks
    private(set) var playback = TrackProgress()
    private(set) var isPlaying = false
    /// The item previews are focused on: the card the feed has settled on
    private(set) var currentItem: Item?
    /// Whether previews are audible (the inverse of the feed's mute state)
    private(set) var isEnabled = false

    /// Called when the current item's previews have all played
    @ObservationIgnored var onQueueFinished: (() -> Void)?
    /// Called when the system stops previews and they won't resume by themselves
    @ObservationIgnored var onStoppedExternally: (() -> Void)?

    @ObservationIgnored private let player = PreviewPlayer.shared
    @ObservationIgnored private let cache = PreviewCache.shared
    @ObservationIgnored private let stationPlayer = ApplicationMusicPlayer.shared

    /// The current item and its neighbours, whose channels are kept loaded for crossfading
    @ObservationIgnored private var nearbyItems: [Item] = []
    /// In-flight channel loads, keyed by item ID
    @ObservationIgnored private var loadTasks: [MusicItemID: Task<Void, Never>] = [:]
    /// Station currently playing on the application player, if any
    @ObservationIgnored private var playingStationID: MusicItemID?
    @ObservationIgnored private var progressTask: Task<Void, Never>?

    // MARK: - Public API

    /// Enables or disables preview audio.
    func setEnabled(_ enabled: Bool) {
        connectPlayer()
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            refreshPlayback()
        } else {
            // Pause rather than discard, so unmuting resumes where previews left off
            player.pauseAll()
            stopStation()
            stopProgressUpdates()
        }
    }

    /// Focuses previews on `item` (the settled card), keeping `neighbours` loaded so they can be
    /// crossfaded in while scrolling. Channels for any other items are discarded.
    func focus(on item: Item?, neighbours: [Item]) {
        connectPlayer()
        nearbyItems = ([item].compactMap { $0 } + neighbours)

        let nearbyIDs = Set(nearbyItems.map(\.id))
        player.retainChannels(for: nearbyIDs)
        for (id, task) in loadTasks where !nearbyIDs.contains(id) {
            task.cancel()
            loadTasks[id] = nil
        }

        if item?.id != currentItem?.id {
            isPlaying = false
            currentItem = item
            playback = TrackProgress()
        }
        refreshPlayback()
    }

    /// Crossfades between the cards either side of a scroll position: `lower` is the card at or
    /// above the position, `upper` the one after it, and `fraction` how far the feed is towards `upper`.
    func crossfade(lower: Item?, upper: Item?, fraction: Double) {
        guard isEnabled else { return }
        // Equal-power curve, so overall loudness doesn't dip mid-transition
        let angle = min(max(fraction, 0), 1) * .pi / 2
        var volumes: [MusicItemID: Float] = [:]
        if let lower {
            volumes[lower.id] = Float(cos(angle))
        }
        if let upper {
            volumes[upper.id] = Float(sin(angle))
        }
        player.setVolumes(volumes)
    }

    /// Restarts the current item's previews from the first track.
    func replay() {
        player.replayCurrent()
    }

    /// Stops and discards all previews, e.g. before reloading the feed.
    func reset() {
        loadTasks.values.forEach { $0.cancel() }
        loadTasks.removeAll()
        player.removeAll()
        stopStation()
        stopProgressUpdates()
        nearbyItems = []
        currentItem = nil
        playback = TrackProgress()
    }

    // MARK: - Playback

    /// Routes player events to this controller. Done lazily rather than in `init`, as SwiftUI may
    /// create throwaway instances when initialising `@State`.
    private func connectPlayer() {
        player.onQueueFinished = { [weak self] in
            self?.onQueueFinished?()
        }
        player.onPlaybackStoppedExternally = { [weak self] in
            self?.onStoppedExternally?()
        }
    }

    /// Plays the current item at full volume, and makes sure neighbours are loaded.
    private func refreshPlayback() {
        guard isEnabled, let item = currentItem else { return }
        player.currentID = item.id

        if case .station(let station) = item {
            // Stations play through MusicKit, which has no volume control, so they can't be crossfaded
            player.setVolumes([:])
            playStation(station)
        } else {
            stopStation()
            if player.hasChannel(for: item.id) {
                player.setVolumes([item.id: 1])
            } else {
                player.setVolumes([:])
                loadChannel(for: item)
            }
        }

        for neighbour in nearbyItems where neighbour.id != item.id {
            loadChannel(for: neighbour)
        }
        startProgressUpdates()
    }

    /// Loads a silent channel for `item`'s previews, playing it if it's current by the time it's ready.
    private func loadChannel(for item: Item) {
        if case .station = item { return }
        guard !player.hasChannel(for: item.id), loadTasks[item.id] == nil else { return }

        loadTasks[item.id] = Task {
            defer {
                // Cancelled tasks have already been removed (and possibly replaced) by focus(on:neighbours:)
                if !Task.isCancelled {
                    loadTasks[item.id] = nil
                }
            }
            do {
                // Usually already cached (or in flight) from PreviewCache prefetching
                let urls = try await cache.playableURLs(for: item)
                guard !Task.isCancelled, nearbyItems.contains(where: { $0.id == item.id }) else { return }
                player.addChannel(for: item.id, urls: urls)
                if isEnabled, currentItem?.id == item.id {
                    player.setVolumes([item.id: 1])
                }
            } catch {
                print("Failed to load previews for \(item.title): \(error)")
            }
        }
    }

    private func playStation(_ station: Station) {
        guard playingStationID != station.id else { return }
        playingStationID = station.id
        stationPlayer.queue = [station]
        Task {
            do {
                try await stationPlayer.play()
            } catch {
                print("Failed to play station: \(error)")
            }
            // If stations were stopped while this one was starting, stop it again
            if playingStationID == nil {
                stationPlayer.stop()
            }
        }
    }

    private func stopStation() {
        guard playingStationID != nil else { return }
        playingStationID = nil
        stationPlayer.stop()
    }

    // MARK: - Progress

    private func startProgressUpdates() {
        guard progressTask == nil else { return }
        progressTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.updateProgress()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func stopProgressUpdates() {
        progressTask?.cancel()
        progressTask = nil
        isPlaying = false
    }

    private func updateProgress() {
        var newPlayback = TrackProgress()
        if case .station = currentItem {
            // Stations are live and have no tracks, so they keep the empty default
            isPlaying = stationPlayer.state.playbackStatus == .playing
        } else if let channel = player.currentChannel, currentItem?.id == player.currentID {
            isPlaying = channel.isAudioPlaying
            newPlayback = TrackProgress(
                index: channel.trackIndex,
                count: channel.trackCount,
                progress: channel.progress
            )
        } else {
            isPlaying = false
        }
        // Avoid needless observation updates
        if newPlayback != playback {
            playback = newPlayback
        }
    }
}
