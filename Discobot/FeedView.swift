//
//  SongsViewModel.swift
//  Discobot
//
//  Created by Joel Collins on 11/03/2023.
//
// TODO: Support landscape layout
// TODO: Support iPad

import AVFoundation
import MusicKit
import SwiftUI
import SwiftUIPageView

struct FeedPage: Identifiable, Hashable {
    var id = UUID()
    let recommendationReason: String?
    let recommendationTitle: String?
    let item: MusicPersonalRecommendation.Item
}

struct FeedView: View {
    @State var musicAuthorizationStatus: MusicAuthorization.Status?

    /// Binding to the parent view's selected content types
    @Binding public var albumsOn: Bool
    @Binding public var playlistsOn: Bool
    @Binding public var stationsOn: Bool

    /// If the first request is currently loading
    @State var isLoading: Bool = true
    /// If the request resulted in an error
    @State var isError: Bool = false
    @State var errorMessage: String?
    @State var musicTokenRequestError: MusicTokenRequestError?

    /// Flattened array of feed itemsß
    @State var flatPages: [FeedPage] = []

    /// ID of the item currently playing in the system player.
    /// Tracked by ID rather than page index so it survives filter changes.
    @State var nowPlayingID: MusicItemID? = nil
    /// Page index of the item currently in view
    @State var currentIndex: Int = 0

    @State var previewMuted: Bool = true
    @State var previewProgress: Float = 0

    /// In-flight task loading/starting a preview. Cancelled whenever a newer preview is requested,
    /// so a slow track fetch for a previous page can't start playing over the current one.
    @State private var previewTask: Task<Void, Never>?
    /// Token for the preview player's periodic time observer
    @State private var timeObserver: Any?
    /// Incremented when the preview queue finishes, to trigger moving to the next page
    @State private var queueFinishedCount = 0

    /// Most recently loaded batch of recommendations, used to page in more
    @State private var recommendationsBatch: MusicItemCollection<MusicPersonalRecommendation>?
    /// If more recommendations are currently being loaded
    @State private var isLoadingMore = false
    /// How close to the end of the feed (in pages) to start loading more
    private let loadMoreThreshold = 5

    /// The MusicKit player to use for full system Apple Music playback.
    private let systemPlayer = SystemMusicPlayer.shared

    /// The MusicKit player to use for application-specific Apple Music playback.
    private let applicationPlayer = ApplicationMusicPlayer.shared

    // Track if the user has changed page yet (used to auto-unmute)
    @State var firstPageMove: Bool = true

    // Padding between pages
    let itemPadding = 40.0

    /// How far the soft scroll edge effect extends below the navigation bar,
    /// used to keep the current card clear of it
    private let edgeEffectClearance = 12.0

    // Item currently being previewed
    private var currentPreviewItem: MusicPersonalRecommendation.Item? {
        if filteredPages.isEmpty || currentIndex >= filteredPages.count {
            return nil
        }
        return filteredPages[currentIndex].item
    }

    // Item previously previewed
    @State var previousPreviewItem: MusicPersonalRecommendation.Item?

    /// The color scheme of the environment.
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack {
            if isLoading || musicAuthorizationStatus == nil {
                ProgressView().progressViewStyle(CircularProgressViewStyle())
            } else if isError {
                VStack(spacing: 15.0) {
                    VStack(spacing: 10.0) {
                        if let errorDescription = musicTokenRequestError?.errorDescription {
                            Text(errorDescription).bold()
                        } else {
                            Text(LocalizedStringKey("musicTokenRequestError")).bold()
                            if let message = musicTokenRequestError?.description ?? errorMessage {
                                Text(message)
                            }
                        }
                        if let errorReason = musicTokenRequestError?.failureReason {
                            Text(errorReason)
                        }
                        if let recoverySuggestion = musicTokenRequestError?.recoverySuggestion {
                            Text(recoverySuggestion)
                        }
                    }.font(.body).multilineTextAlignment(.center).padding(.horizontal, 26)

                    Button(action: {
                        Task {
                            await fetchMusic()
                        }
                    }) {
                        Text("Try again").font(.body)
                    }
                }
            } else {
                // The pager isn't a scroll view, so host it in a non-scrolling ScrollView purely
                // to get the system's soft scroll edge effect behind the navigation bar.
                // The effect only shows once content has scrolled under the bar, so add a spacer
                // above the feed and anchor to the bottom: the view rests slightly scrolled, with
                // the spacer hidden under the bar and the feed exactly where it would otherwise be.
                GeometryReader { geometry in
                    ScrollView {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 20)
                            mainFeedView
                                .frame(width: geometry.size.width, height: geometry.size.height)
                        }
                    }
                    .defaultScrollAnchor(.bottom)
                    .scrollDisabled(true)
                    .scrollEdgeEffectStyle(.soft, for: .top)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task {
                        await refresh()
                    }
                }
                .disabled(isLoading)
            }
        }
        // As soon as we know the users auth status, decide if we should fetch content
        .onReceive(WelcomeView.PresentationCoordinator.shared.$musicAuthorizationStatus, perform: { status in
            musicAuthorizationStatus = status
            if musicAuthorizationStatus == .authorized {
                Task {
                    await fetchMusic()
                    if !previewMuted {
                        resumeOrStartPreview()
                    }
                }
            }
        })
    }

    // Step 2: Computed Property for Filtering
    var filteredPages: [FeedPage] {
        flatPages.filter { page in
            // If no chips are selected
            if !(albumsOn || playlistsOn || stationsOn) {
                return true
            }
            switch page.item {
            case .album:
                return albumsOn
            case .playlist:
                return playlistsOn
            case .station:
                return stationsOn
            @unknown default:
                return false
            }
        }
    }

    private var mainFeedView: some View {
        GeometryReader { geometry in
            PageViewReader { proxy in
                // Cards are inset from the top by edgeEffectClearance (to sit below the navigation
                // bar's soft edge effect) and shortened by twice that, keeping each card centred so the
                // previous and next cards peek out symmetrically
                VPageView(alignment: .top, pageHeight: geometry.size.height * 0.9 - edgeEffectClearance * 2, spacing: 24, index: $currentIndex) {
                    /// See https://stackoverflow.com/questions/59295206/how-do-you-use-enumerated-with-foreach-in-swiftui
                    // Identify cards by page ID (not index) so views and artwork aren't reused
                    // for different items when the filters change
                    ForEach(Array(filteredPages.enumerated()), id: \.element.id) { index, page in
                        FeedItemCardView(
                            item: page.item,
                            pageIndex: index,
                            recommendationTitle: page.recommendationTitle,
                            recommendationReason: page.recommendationReason,
                            nowPlayingID: $nowPlayingID,
                            currentIndex: $currentIndex,
                            previewMuted: $previewMuted,
                            // Only the card whose item is being previewed gets live progress. Other cards
                            // get a constant so they don't re-render on every tick, and a newly current card
                            // doesn't briefly show the previous card's progress before its preview starts.
                            previewProgress: index == currentIndex && page.item == previousPreviewItem ? previewProgress : 0
                        )
                        .onTapGesture {
                            // Tapping before first page change will unmute
                            initiatePreviews()
                            // Tapping will move to the tapped page
                            withAnimation {
                                proxy.moveTo(index)
                            }
                        }
                        // Previous cards sit under the navigation bar, so don't let taps there
                        // (including on their Open/Play buttons) reach them
                        .allowsHitTesting(index >= currentIndex)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, edgeEffectClearance)
                // When filter selections change
                .onChange(of: [albumsOn, playlistsOn, stationsOn]) {
                    print("Selection changed")
                    // Empty filter is a full filter
                    if !(albumsOn || playlistsOn || stationsOn) {
                        albumsOn = true
                        playlistsOn = true
                        stationsOn = true
                    }

                    // Scroll to top if not already there
                    if currentIndex != 0 {
                        proxy.moveTo(0)
                    } else {
                        // Manually trigger a change in preview item
                        onIndexChange()
                    }
                }
                // When page changes
                .onChange(of: currentIndex) {
                    print("onChange of currentIndex")
                    onIndexChange()
                }
                .onAppear {
                    // When the current item's previews have all played, move on to the next card
                    // (which then starts previewing via onIndexChange)
                    // The proxy captured here isn't connected to the page view yet, so just
                    // signal via state and do the move in onChange below with the current proxy
                    PreviewPlayer.shared.onQueueFinished = {
                        queueFinishedCount += 1
                    }
                }
                .onChange(of: queueFinishedCount) {
                    guard !previewMuted else { return }
                    let finishedIndex = currentIndex
                    let nextIndex = finishedIndex + 1
                    guard nextIndex < filteredPages.count else {
                        // Last card: loop its previews
                        print("Preview queue finished on last card, replaying")
                        PreviewPlayer.shared.replay()
                        return
                    }
                    print("Preview queue finished, advancing to page \(nextIndex)")
                    withAnimation {
                        proxy.moveTo(nextIndex)
                    }
                    // Fallback: if the page didn't change, loop the current previews instead
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        if currentIndex == finishedIndex && !previewMuted {
                            print("Page didn't advance, replaying")
                            PreviewPlayer.shared.replay()
                        }
                    }
                }
                // When preview mute changes
                .onChange(of: previewMuted) {
                    PreviewPlayer.shared.player.isMuted = previewMuted
                    if previewMuted {
                        stopPreviews()
                    } else {
                        resumeOrStartPreview()
                    }
                }
            }.onAppear {
                // Keep the mute button in sync if the system stops previews (calls, headphones unplugged)
                PreviewPlayer.shared.onPlaybackStoppedExternally = {
                    previewMuted = true
                }
                // Only register once; this view is torn down and recreated on reload/retry
                guard timeObserver == nil else { return }
                timeObserver = PreviewPlayer.shared.player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { time in
                    guard let item = PreviewPlayer.shared.player.currentItem else {
                        return
                    }
                    // Duration is indefinite (NaN) until the item has loaded
                    let duration = item.duration.seconds
                    guard duration.isFinite, duration > 0 else { return }
                    self.previewProgress = min(Float(time.seconds / duration), 1.0)
                }
            }.onDisappear {
                if let timeObserver {
                    PreviewPlayer.shared.player.removeTimeObserver(timeObserver)
                    self.timeObserver = nil
                }
            }
        }
    }

    private func onIndexChange() {
        print("Current index changed")
        // If it's the first time the user has changed page, unmute
        initiatePreviews()
        if !previewMuted {
            resumeOrStartPreview()
        }
        loadMoreIfNeeded()
    }

    /// Reloads recommendations from scratch and returns to the top of the feed.
    private func refresh() async {
        stopPreviews()
        PreviewPlayer.shared.removeAllItems()
        previousPreviewItem = nil
        currentIndex = 0
        await fetchMusic()
        if !previewMuted {
            resumeOrStartPreview()
        }
    }

    /// Appends the next batch of recommendations when nearing the end of the feed.
    private func loadMoreIfNeeded() {
        guard !isLoadingMore,
              currentIndex >= filteredPages.count - loadMoreThreshold,
              let batch = recommendationsBatch, batch.hasNextBatch
        else { return }

        isLoadingMore = true
        Task {
            defer { isLoadingMore = false }
            do {
                guard let nextBatch = try await batch.nextBatch() else { return }
                // Ignore if the feed was refreshed while this was loading
                guard recommendationsBatch == batch else { return }
                recommendationsBatch = nextBatch

                // Skip items already in the feed
                let existingIDs = Set(flatPages.map(\.item.id))
                let newPages = flattenRecommendations(recommendations: nextBatch)
                    .filter { !existingIDs.contains($0.item.id) }
                print("Loaded \(newPages.count) more feed items")
                flatPages.append(contentsOf: newPages)
            } catch {
                print("Failed to load more recommendations: \(error)")
            }
        }
    }

    /// Resumes the existing preview if it's for the current item, otherwise starts a new one.
    private func resumeOrStartPreview() {
        guard let item = currentPreviewItem else { return }
        if item == previousPreviewItem {
            if PreviewPlayer.shared.player.currentItem != nil {
                // Same item, queue still loaded: just resume rather than restarting from track 1
                PreviewPlayer.shared.play()
            } else if previewTask == nil {
                // Same item but nothing loaded or loading (e.g. after muting, or a station)
                schedulePreview(for: item)
            }
            // Otherwise a preview for this item is already loading
        } else {
            schedulePreview(for: item)
        }
    }

    /// Cancels any in-flight preview load and starts a new one for `item`.
    private func schedulePreview(for item: MusicPersonalRecommendation.Item) {
        previewTask?.cancel()

        // Stop the previous item's preview straight away, rather than letting it keep playing
        // (and driving the progress bar) while the new item's tracks load
        if case .station = previousPreviewItem {
            applicationPlayer.stop()
        }
        PreviewPlayer.shared.removeAllItems()
        previewProgress = 0

        previousPreviewItem = item
        previewTask = Task {
            await startPreviewFor(item: item)
        }
    }

    /// Stops all preview audio, including station previews on the application player.
    private func stopPreviews() {
        previewTask?.cancel()
        previewTask = nil
        PreviewPlayer.shared.pause()
        if case .station = previousPreviewItem {
            applicationPlayer.stop()
        }
    }

    private func initiatePreviews() {
        if firstPageMove {
            firstPageMove = false
            previewMuted = false
        }
    }

    private func resetPreviewPlayer() {
        PreviewPlayer.shared.removeAllItems()
    }

    private func startPreviewQueue(previewUrlStrings: [String]) {
        PreviewPlayer.shared.playQueue(urls: previewUrlStrings.compactMap { URL(string: $0) })
    }

    private func startPreviewFor(item: MusicPersonalRecommendation.Item) async {
        do {
            print("previewing item: " + item.title)
            switch item {
            case .album(let album):
                ApplicationMusicPlayer.shared.stop()
                let fullAlbum = try await album.with(.tracks)
                // The user may have moved on while tracks were loading
                guard !Task.isCancelled else { return }
                if let tracks = fullAlbum.tracks {
                    let previewUrlStrings = tracks.compactMap {
                        $0.previewAssets?.first?.url?.absoluteString
                    }
                    previewProgress = 0.0
                    startPreviewQueue(previewUrlStrings: previewUrlStrings)
                }
            case .playlist(let playlist):
                ApplicationMusicPlayer.shared.stop()
                let fullPlaylist = try await playlist.with(.tracks)
                guard !Task.isCancelled else { return }
                if let tracks = fullPlaylist.tracks {
                    let previewUrlStrings = tracks.compactMap {
                        $0.previewAssets?.first?.url?.absoluteString
                    }
                    previewProgress = 0.0
                    startPreviewQueue(previewUrlStrings: previewUrlStrings)
                }
            case .station(let station):
                // Override preview progress
                resetPreviewPlayer()
                previewProgress = 1.0

                // Use application MusicKit player to start radio station
                applicationPlayer.queue = [station]
                try await ApplicationMusicPlayer.shared.play()
                // If we were superseded while the station was starting, stop it again
                if Task.isCancelled {
                    applicationPlayer.stop()
                }
            @unknown default: break
            }

        } catch {
            print("Failed to start preview: \(error)")
            // Allow a retry of the same item (e.g. by toggling mute) after a failure
            if !Task.isCancelled {
                previewTask = nil
            }
        }
    }

    private func fetchMusic() async {
        // Request permission
        let status = await MusicAuthorization.request()

        switch status {
        case .authorized:
            // Request -> Response
            do {
                isLoading = true
                var request = MusicPersonalRecommendationsRequest()
                // Further batches are loaded on demand by loadMoreIfNeeded()
                request.limit = 25
                request.offset = 0

                let result = try await request.response()
                recommendationsBatch = result.recommendations
                flatPages = flattenRecommendations(recommendations: result.recommendations)

                isLoading = false
                isError = false
            } catch let error as MusicTokenRequestError {
                isLoading = false
                isError = true
                musicTokenRequestError = error
                errorMessage = nil
            } catch {
                isLoading = false
                isError = true
                // Clear any stale token error from a previous attempt
                musicTokenRequestError = nil
                errorMessage = error.localizedDescription
            }
        default:
            break
        }
    }

    private func flattenRecommendations(
        recommendations: MusicItemCollection<MusicPersonalRecommendation>,
        maxGroupSize: Int = 3
    ) -> [FeedPage] {
        // Items to show at the top of the feed
        var items: [FeedPage] = []
        // Spares to put at the end of the feed
        var spares: [FeedPage] = []

        // For each recommendation group
        for recommendation in recommendations {
            // Keep count of how many items in this recommendation
            var groupCount = 0
            // For each recommendation in the group
            for item in recommendation.items {
                // Iterate the group counter
                groupCount += 1

                switch item {
                case .album, .playlist, .station:
                    // Create a feed item
                    let item = FeedPage(
                        recommendationReason: recommendation.reason,
                        recommendationTitle: recommendation.title,
                        item: item
                    )
                    // If we've not hit the max group size
                    if groupCount <= maxGroupSize {
                        // Add the item to the top of the feed
                        items.append(item)
                    } else {
                        // Add the item to the spares at the bottom
                        spares.append(item)
                    }
                @unknown default: break
                }
            }
        }
        // Shuffle spares
        spares.shuffle()

        // Join spare items to the bottom of the feed, dropping repeats of items that appear in more
        // than one recommendation group. The first occurrence is kept, so an item in the top section
        // wins over a copy among the spares.
        var seenIDs = Set<MusicItemID>()
        return (items + spares).filter { seenIDs.insert($0.item.id).inserted }
    }
}
