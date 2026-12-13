import Foundation
import MusicKit
import Observation

/// Resolves and caches preview audio for feed items, so moving between cards starts playback quickly.
///
/// Two levels of caching:
/// - **Preview URLs** for each item, which need a MusicKit request for its tracks. Kept for the session.
/// - **First-track audio** for items near the current card, downloaded to disk so playback can start
///   from a local file rather than waiting on the network. Later tracks still stream, and are
///   buffered by `AVQueuePlayer` while the first one plays.
///
/// Observable so views showing track counts update as preview URLs arrive.
@MainActor
@Observable
final class PreviewCache {
    typealias Item = MusicPersonalRecommendation.Item

    static let shared = PreviewCache()

    /// Resolved preview URLs, keyed by item ID
    private var urlsByItem: [MusicItemID: [URL]] = [:]
    /// In-flight URL lookups, so concurrent requests for the same item share a single fetch
    @ObservationIgnored private var urlTasks: [MusicItemID: Task<[URL], Error>] = [:]
    /// Downloaded first-track audio files, keyed by item ID
    @ObservationIgnored private var localAudioByItem: [MusicItemID: URL] = [:]
    /// In-flight first-track downloads, keyed by item ID
    @ObservationIgnored private var downloadTasks: [MusicItemID: Task<Void, Never>] = [:]

    /// Directory holding downloaded preview audio
    @ObservationIgnored private let directory: URL

    private init() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PreviewAudio", isDirectory: true)
        // Start each launch with an empty cache
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: - Public API

    /// Number of preview tracks for `id`, if its previews have been looked up.
    func trackCount(for id: MusicItemID) -> Int? {
        urlsByItem[id]?.count
    }

    /// Preview URLs for `item`, with the first replaced by a local copy if one has been downloaded.
    func playableURLs(for item: Item) async throws -> [URL] {
        var urls = try await previewURLs(for: item)
        if let localURL = localAudioByItem[item.id], !urls.isEmpty {
            urls[0] = localURL
        }
        return urls
    }

    /// Prefetches previews for `items` (typically the current card and its neighbours), and discards
    /// downloaded audio for any items not in the list.
    func prepare(_ items: [Item]) {
        let keptIDs = Set(items.map(\.id))

        for (id, task) in downloadTasks where !keptIDs.contains(id) {
            task.cancel()
            downloadTasks[id] = nil
        }
        for (id, file) in localAudioByItem where !keptIDs.contains(id) {
            try? FileManager.default.removeItem(at: file)
            localAudioByItem[id] = nil
        }

        for item in items where localAudioByItem[item.id] == nil && downloadTasks[item.id] == nil {
            downloadTasks[item.id] = Task {
                await downloadFirstPreview(for: item)
            }
        }
    }

    // MARK: - URL resolution

    private func previewURLs(for item: Item) async throws -> [URL] {
        if let urls = urlsByItem[item.id] {
            return urls
        }
        if let task = urlTasks[item.id] {
            return try await task.value
        }

        // Unstructured so the fetch completes (and is cached) even if the caller moves on
        let task = Task { try await Self.fetchPreviewURLs(for: item) }
        urlTasks[item.id] = task
        defer { urlTasks[item.id] = nil }

        let urls = try await task.value
        urlsByItem[item.id] = urls
        return urls
    }

    private nonisolated static func fetchPreviewURLs(for item: Item) async throws -> [URL] {
        #if DEBUG
        // The sample feed carries its own preview links, as looking up tracks needs Apple Music access
        if SampleFeed.isEnabled {
            return SampleFeed.previewURLs(for: item.id)
        }
        #endif
        return try await fetchCatalogPreviewURLs(for: item)
    }

    /// Looks up the preview links for an album's or playlist's tracks in the Apple Music catalog.
    nonisolated static func fetchCatalogPreviewURLs(for item: Item) async throws -> [URL] {
        let tracks: MusicItemCollection<Track>?
        switch item {
        case .album(let album):
            tracks = try await album.with(.tracks).tracks
        case .playlist(let playlist):
            tracks = try await playlist.with(.tracks).tracks
        default:
            // Stations have no previews; they play through MusicKit instead
            tracks = nil
        }
        return tracks?.compactMap { $0.previewAssets?.first?.url } ?? []
    }

    // MARK: - Audio prefetching

    private func downloadFirstPreview(for item: Item) async {
        defer {
            // Cancelled tasks have already been removed (and possibly replaced) by prepare(_:)
            if !Task.isCancelled {
                downloadTasks[item.id] = nil
            }
        }

        do {
            guard let remoteURL = try await previewURLs(for: item).first else { return }
            let (tempFile, _) = try await URLSession.shared.download(from: remoteURL)
            guard !Task.isCancelled else {
                try? FileManager.default.removeItem(at: tempFile)
                return
            }

            // Keep the extension so AVFoundation can infer the file type
            let destination = directory
                .appendingPathComponent(item.id.rawValue)
                .appendingPathExtension(remoteURL.pathExtension)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: tempFile, to: destination)
            localAudioByItem[item.id] = destination
        } catch {
            if !Task.isCancelled {
                print("Failed to prefetch preview for \(item.title): \(error)")
            }
        }
    }
}
