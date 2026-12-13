//
//  SongsViewModel.swift
//  Discobot
//
//  Created by Joel Collins on 11/03/2023.
//
// TODO: Support landscape layout
// TODO: Support iPad

import MusicKit
import SwiftUI

struct FeedPage: Identifiable, Hashable {
    var id = UUID()
    let recommendationReason: String?
    let recommendationTitle: String?
    let item: MusicPersonalRecommendation.Item
}

/// What the pager's scroll geometry is read for: where it is, and the height it's laid out in.
private struct PagerMetrics: Equatable {
    var position: Double
    var containerHeight: CGFloat
}

struct FeedView: View {
    @State var musicAuthorizationStatus: MusicAuthorization.Status?

    /// Binding to the parent view's selected content types
    @Binding public var albumsOn: Bool
    @Binding public var playlistsOn: Bool
    @Binding public var stationsOn: Bool

    /// Whether the feed is loading its first page, including after refresh.
    @State var isLoading: Bool = true
    @State private var reloadTask: Task<Void, Never>?
    /// A reload needs fresh pager identity even when the source returns in the same update.
    @State private var feedGeneration = 0
    /// If the request resulted in an error
    @State var isError: Bool = false
    @State var errorMessage: String?
    @State var musicTokenRequestError: MusicTokenRequestError?

    /// Flattened array of feed itemsß
    @State var flatPages: [FeedPage] = []

    /// ID of the item currently playing in the system player.
    /// Tracked by ID rather than page index so it survives filter changes.
    @State var nowPlayingID: MusicItemID? = nil
    /// Space the pager reserves at the top for the navigation bar. It changes with the window (e.g.
    /// moving between an iPhone Duo's displays), sometimes a layout pass after the page height does.
    @State private var topContentInset: CGFloat = 0
    /// True while the window is resizing and the feed is re-pinning its current page. Scroll
    /// positions read in that time are measured against a stale offset (the old offset with the
    /// new page height), so they'd wrongly move the current item to a neighbour.
    @State private var isResizing = false
    @State private var resizeTask: Task<Void, Never>?
    /// Whether the feed has already snapped back onto a page since the user last touched it
    @State private var hasRealigned = false
    /// Whether the user is dragging or the feed is still moving, ignoring a finger that's just resting
    @State private var isPagerScrolling = false
    /// Page index of the card the feed has settled on
    @State var currentIndex: Int = 0

    @State var previewMuted: Bool = true

    /// Coordinates preview audio for the feed
    @State private var previews = PreviewController()
    /// Used to scroll the feed programmatically (tapping a card, auto-advance, filter changes)
    @State private var scrollPosition = ScrollPosition(idType: FeedPage.ID.self)
    /// Incremented when the preview queue finishes, to trigger moving to the next page
    @State private var queueFinishedCount = 0
    /// The card nearest the scroll position, updated mid-scroll, used to tick a haptic detent
    /// as soon as the next card takes over (rather than waiting for the scroll to settle)
    @State private var nearestPage = 0
    /// Live scroll position, read only by the background so it can follow scrolling every frame
    /// without redrawing the rest of the feed
    @State private var scrollState = FeedScrollState()
    /// Incremented on each refresh tap, to trigger haptic feedback
    @State private var refreshTapCount = 0
    /// Incremented each time the feed is shuffled, to trigger the wobble and haptic
    @State private var shuffleCount = 0

    /// Most recently loaded batch of recommendations, used to page in more
    @State private var recommendationsBatch: MusicItemCollection<MusicPersonalRecommendation>?
    @State private var loadMoreTask: Task<Void, Never>?
    /// How close to the end of the feed (in pages) to start loading more
    private let loadMoreThreshold = 5

    // Track if the user has changed page yet (used to auto-unmute)
    @State var firstPageMove: Bool = true

    /// The color scheme of the environment.
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack {
            if isLoading || musicAuthorizationStatus == nil {
                FeedPlaceholderView()
            } else if isError {
                ContentUnavailableView {
                    Label(
                        musicTokenRequestError?.errorDescription ?? "Couldn't Load Recommendations",
                        systemImage: "exclamationmark.icloud"
                    )
                } description: {
                    Text(errorDetails)
                } actions: {
                    Button("Try Again", action: refresh)
                        .buttonStyle(.glassProminent)
                }
            } else if flatPages.isEmpty {
                ContentUnavailableView("No Recommendations", systemImage: "music.note.list")
            } else {
                mainFeedView
                    .id(feedGeneration)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button {
                    refreshTapCount += 1
                    refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .symbolEffect(.bounce, value: refreshTapCount)
                }
                .accessibilityLabel("Refresh")
                .disabled(isLoading)
                .sensoryFeedback(.impact(weight: .light), trigger: refreshTapCount)

                Button("Shuffle Upcoming Recommendations", systemImage: "shuffle", action: shuffleUpcoming)
                    .disabled(shuffleStartIndex == nil)
            }
        }
        // As soon as we know the users auth status, decide if we should fetch content
        .onReceive(WelcomeView.PresentationCoordinator.shared.$musicAuthorizationStatus, perform: { status in
            guard status != musicAuthorizationStatus else { return }
            musicAuthorizationStatus = status
            if status == .authorized {
                refresh()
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
        pager
            // A custom bar, so the feed scrolls behind the chevron and gets the same soft edge
            // effect as the navigation bar, rather than being cut off above it
            .safeAreaBar(edge: .bottom) {
                nextPageButton
            }
            // The current item's artwork colours, moving behind everything and crossfading as you scroll
            .background {
                FeedBackgroundView(
                    palettes: filteredPages.map {
                        ArtworkPalette(artwork: $0.item.artwork, colorScheme: colorScheme).background
                    },
                    scroll: scrollState,
                    speed: previewMuted ? 0.1 : 0.4
                )
            }
    }

    /// One item per page, filling the space between the navigation bar and the next page button.
    /// The scroll view itself runs behind both bars, so content fades out under them.
    private var pager: some View {
        GeometryReader { geometry in
            let pageHeight = geometry.size.height
            let pages = filteredPages
            let generation = feedGeneration

            ScrollView {
                LazyVStack(spacing: 0) {
                    // Identify cards by page ID (not index) so views and artwork aren't reused
                    // for different items when the filters change
                    ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                        FeedItemView(
                            item: page.item,
                            pageIndex: index,
                            recommendationTitle: page.recommendationTitle,
                            recommendationReason: page.recommendationReason,
                            nowPlayingID: $nowPlayingID,
                            currentIndex: $currentIndex,
                            previewMuted: $previewMuted,
                            trackProgress: trackProgress(for: page, at: index),
                            isPreviewPlaying: index == currentIndex && page.item == previews.currentItem && previews.isPlaying,
                            onNextCard: { scrollToCard(at: index + 1, in: pages) },
                            onPreviousCard: { scrollToCard(at: index - 1, in: pages) }
                        )
                        .frame(width: geometry.size.width, height: pageHeight)
                        // A quick wobble when the feed is shuffled. Applied inside the scroll transition,
                        // so the depth effect stays outermost and keeps updating.
                        .keyframeAnimator(initialValue: 0.0, trigger: shuffleCount) { [reduceMotion] content, angle in
                            content.rotationEffect(.degrees(reduceMotion ? 0 : angle))
                        } keyframes: { _ in
                            KeyframeTrack {
                                CubicKeyframe(-3, duration: 0.08)
                                CubicKeyframe(3, duration: 0.1)
                                CubicKeyframe(-2, duration: 0.1)
                                SpringKeyframe(0, duration: 0.3, spring: .bouncy)
                            }
                        }
                        // Give the feed depth: content shrinks slightly and fades as it scrolls away,
                        // tracking the scroll position exactly
                        .scrollTransition(.interactive, axis: .vertical) { [reduceMotion] content, phase in
                            let distance = abs(phase.value)
                            return content
                                .scaleEffect(reduceMotion ? 1 : 1 - 0.1 * distance)
                                .opacity(1 - distance)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition($scrollPosition, anchor: .top)
            // Snap to exactly one page per swipe, however hard the flick
            .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
            .scrollIndicators(.hidden)
            .scrollEdgeEffectStyle(.soft, for: .vertical)
            // The navigation bar's soft edge reaches a couple of points into the settled artwork, so
            // only show it while cards are moving under the bar.
            .scrollEdgeEffectHidden(!isPagerScrolling, for: .top)
            // Pages are sized to the window, so after it resizes (rotating, folding or unfolding an
            // iPhone Duo, split view) the old scroll offset would sit between pages. The inset the
            // scroll view reserves for the navigation bar can update after the page height does, so
            // either change starts a resize.
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, inset in
                guard generation == feedGeneration, !isLoading else { return }
                topContentInset = inset
            }
            .onChange(of: [geometry.size.width, pageHeight, topContentInset]) {
                guard generation == feedGeneration, !isLoading else { return }
                beginResize()
            }
            // Crossfade previews continuously as the feed moves, including while it settles
            .onScrollGeometryChange(for: PagerMetrics.self) { scrollGeometry in
                PagerMetrics(
                    position: pagePosition(of: scrollGeometry, pageStride: pageHeight),
                    containerHeight: scrollGeometry.containerSize.height
                )
            } action: { old, new in
                guard generation == feedGeneration, !isLoading else { return }
                // The scroll view resized, and this position is measured against the old offset. Start
                // the resize now, rather than waiting for the layout change to reach the handler
                // below, so the wrong position never reaches the background or audio.
                if old.containerHeight != new.containerHeight {
                    beginResize()
                }
                // Mid-resize positions are meaningless (see isResizing)
                guard !isResizing else { return }
                let position = new.position
                crossfade(at: position)
                scrollState.position = position
                let nearest = Int(position.rounded())
                if nearest != nearestPage {
                    nearestPage = nearest
                }
            }
            .sensoryFeedback(.selection, trigger: nearestPage)
            // Only change the current card once scrolling has come to rest
            .onScrollPhaseChange { _, phase, context in
                guard generation == feedGeneration, !isLoading else { return }
                let isScrolling = phase.isScrolling && phase != .tracking
                if isScrolling != isPagerScrolling {
                    withAnimation(.easeOut(duration: 0.2)) {
                        isPagerScrolling = isScrolling
                    }
                }
                if phase == .interacting {
                    hasRealigned = false
                }
                guard phase == .idle, !isResizing else { return }
                settle(at: pagePosition(of: context.geometry, pageStride: pageHeight))
            }
            // When filter selections change
            .onChange(of: [albumsOn, playlistsOn, stationsOn]) {
                guard generation == feedGeneration, !isLoading else { return }
                print("Selection changed")
                // Empty filter is a full filter
                if !(albumsOn || playlistsOn || stationsOn) {
                    albumsOn = true
                    playlistsOn = true
                    stationsOn = true
                }

                // Scroll to top if not already there. This jump isn't animated, so it doesn't go
                // through the scroll phases that normally settle the index; set it directly.
                scrollPosition.scrollTo(edge: .top)
                if currentIndex != 0 {
                    currentIndex = 0
                } else {
                    // Manually trigger a change in preview item
                    onIndexChange()
                }
            }
            // When page changes
            // Shake to shuffle the cards still to come
            .onShake(perform: shuffleUpcoming)
            .sensoryFeedback(.impact(weight: .heavy), trigger: shuffleCount)
            .onChange(of: currentIndex) {
                guard generation == feedGeneration, !isLoading else { return }
                print("onChange of currentIndex")
                onIndexChange()
            }
            .onChange(of: queueFinishedCount) {
                // When the current item's previews have all played, move on to the next card
                // (which then starts previewing via onIndexChange)
                guard generation == feedGeneration, !isLoading, !previewMuted else { return }
                let finishedIndex = currentIndex
                let nextIndex = finishedIndex + 1
                guard nextIndex < pages.count else {
                    // Last card: loop its previews
                    print("Preview queue finished on last card, replaying")
                    previews.replay()
                    return
                }
                print("Preview queue finished, advancing to page \(nextIndex)")
                withAnimation {
                    scrollPosition.scrollTo(id: pages[nextIndex].id, anchor: .top)
                }
                // Fallback: if the page didn't change, loop the current previews instead
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    if generation == feedGeneration && !isLoading && currentIndex == finishedIndex && !previewMuted {
                        print("Page didn't advance, replaying")
                        previews.replay()
                    }
                }
            }
            // When preview mute changes
            .onChange(of: previewMuted) {
                previews.setEnabled(!previewMuted)
            }
            .onAppear {
                previews.onQueueFinished = {
                    queueFinishedCount += 1
                }
                // Keep the mute button in sync if the system stops previews (calls, headphones unplugged)
                previews.onStoppedExternally = {
                    previewMuted = true
                }
            }
        }
    }

    /// Track progress to show on a card. Only the card whose item is being previewed gets live
    /// progress; others get a constant (so they don't re-render on every tick, and a newly current
    /// card doesn't briefly show the previous card's progress), with the track count if known.
    private func trackProgress(for page: FeedPage, at index: Int) -> TrackProgress {
        #if DEBUG
        if let progress = SampleFeed.screenshotProgress(for: page.item.id) {
            return progress
        }
        #endif
        let knownCount = PreviewCache.shared.trackCount(for: page.item.id) ?? 0
        guard index == currentIndex, page.item == previews.currentItem else {
            return TrackProgress(count: knownCount)
        }
        var playback = previews.playback
        if playback.count == 0 {
            // Still loading: show the empty segments rather than a single placeholder
            playback.count = knownCount
        }
        return playback
    }

    /// A chevron at the bottom showing there's more below, which moves to the next item when tapped.
    private var nextPageButton: some View {
        let pages = filteredPages
        let hasNextPage = currentIndex + 1 < pages.count
        let artwork = pages.indices.contains(currentIndex) ? pages[currentIndex].item.artwork : nil
        let color = ArtworkPalette(artwork: artwork, colorScheme: colorScheme).primaryText

        return Button {
            scrollToCard(at: currentIndex + 1, in: pages)
        } label: {
            Image(systemName: "chevron.down")
                .font(.title3.weight(.semibold))
                // A gentle nudge downwards every few seconds
                .symbolEffect(.bounce.down, options: .repeat(.periodic(delay: 3)), isActive: !reduceMotion)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(color)
        .animation(.easeInOut, value: color)
        .opacity(hasNextPage ? 1 : 0)
        .disabled(!hasNextPage)
        .accessibilityLabel("Next")
    }

    /// Explanation and suggested fix for the current error
    private var errorDetails: String {
        let parts = [
            musicTokenRequestError?.failureReason,
            musicTokenRequestError?.recoverySuggestion,
            musicTokenRequestError == nil ? errorMessage : nil,
        ]
        let details = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        return details.isEmpty ? "Something went wrong while loading your Apple Music recommendations." : details
    }

    // MARK: - Scrolling

    /// Scrolls to the card at `index`, if there is one.
    private func scrollToCard(at index: Int, in pages: [FeedPage]) {
        guard pages.indices.contains(index) else { return }
        withAnimation {
            scrollPosition.scrollTo(id: pages[index].id, anchor: .top)
        }
    }

    /// Fractional page index of the feed's scroll position (e.g. 2.5 is halfway between cards 2 and 3).
    private func pagePosition(of scrollGeometry: ScrollGeometry, pageStride: CGFloat) -> Double {
        guard pageStride > 0 else { return 0 }
        // contentInsets includes the navigation bar and content margins, so this is 0 at the first card
        return Double((scrollGeometry.contentOffset.y + scrollGeometry.contentInsets.top) / pageStride)
    }

    /// Keeps the current page in place through a window resize. Pins it straight away, then pins it
    /// again once layout has stopped changing, as the scroll view's insets can arrive late. The
    /// feed ignores its own scroll position until then, so a resize can't change the current item.
    private func beginResize() {
        isResizing = true
        pinCurrentPage()
        resizeTask?.cancel()
        resizeTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            pinCurrentPage()
            // Let that scroll land before trusting scroll positions again
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            isResizing = false
            // Ease the background onto the current item rather than snapping to it
            scrollState.isSmoothing = true
            withAnimation(.easeInOut(duration: 0.4)) {
                scrollState.position = Double(currentIndex)
            }
            crossfade(at: Double(currentIndex))
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            scrollState.isSmoothing = false
        }
    }

    /// Scrolls the current page back into place. By ID rather than offset: the lazy stack only
    /// measures pages near the screen, so straight after a resize an offset computed from the page
    /// height can land on a neighbour.
    private func pinCurrentPage() {
        let pages = filteredPages
        guard pages.indices.contains(currentIndex) else { return }
        scrollPosition.scrollTo(id: pages[currentIndex].id, anchor: .top)
    }

    /// Crossfades preview audio between the cards either side of a scroll position.
    private func crossfade(at position: Double) {
        let pages = filteredPages
        guard !pages.isEmpty else { return }
        // Ignore rubber-banding past either end
        let position = min(max(position, 0), Double(pages.count - 1))
        let lowerIndex = Int(position.rounded(.down))
        let upperIndex = lowerIndex + 1
        previews.crossfade(
            lower: pages[lowerIndex].item,
            upper: upperIndex < pages.count ? pages[upperIndex].item : nil,
            fraction: position - Double(lowerIndex)
        )
    }

    /// Updates the current card once the feed has come to rest.
    private func settle(at position: Double) {
        let pages = filteredPages
        guard !pages.isEmpty else { return }
        let index = min(max(Int(position.rounded()), 0), pages.count - 1)

        // Scrolling can come to rest between pages, e.g. when a swipe collides with auto-advance's
        // programmatic scroll. Snap to the nearest page, once: if that lands off too, leave it be
        // rather than loop.
        if abs(position - Double(index)) > 0.01, !hasRealigned {
            hasRealigned = true
            withAnimation {
                scrollPosition.scrollTo(id: pages[index].id, anchor: .top)
            }
        }

        if index != currentIndex {
            currentIndex = index
        } else {
            // Back where we started (e.g. a cancelled swipe), so restore the mix exactly
            crossfade(at: Double(index))
        }
    }

    // MARK: - Previews

    private func onIndexChange() {
        print("Current index changed")
        // If it's the first time the user has changed page, unmute
        initiatePreviews()
        focusPreviews()
        loadMoreIfNeeded()
    }

    /// Focuses previews on the current card, prefetching and preloading its neighbours so moving
    /// between them (and crossfading) is quick.
    private func focusPreviews() {
        let pages = filteredPages
        guard pages.indices.contains(currentIndex) else {
            previews.focus(on: nil, neighbours: [])
            return
        }
        let current = pages[currentIndex].item
        let nearby = pages[max(currentIndex - 1, 0)...min(currentIndex + 1, pages.count - 1)].map(\.item)
        PreviewCache.shared.prepare(nearby)
        previews.focus(on: current, neighbours: nearby.filter { $0.id != current.id })
    }

    private func initiatePreviews() {
        if firstPageMove {
            firstPageMove = false
            previewMuted = false
        }
    }

    // MARK: - Loading

    private var shuffleStartIndex: Int? {
        guard !isLoading else { return nil }
        let pages = filteredPages
        guard pages.indices.contains(currentIndex),
              let currentPosition = flatPages.firstIndex(where: { $0.id == pages[currentIndex].id }),
              flatPages.count - currentPosition > 2 else { return nil }
        return currentPosition + 1
    }

    /// Shuffles the cards after the current one, leaving the current card and its preview alone.
    /// Refreshing restores the normal order, as it rebuilds the feed from scratch.
    private func shuffleUpcoming() {
        guard let startIndex = shuffleStartIndex else { return }

        var upcoming = Array(flatPages[startIndex...])
        upcoming.shuffle()
        withAnimation(.spring(duration: 0.5, bounce: 0.2)) {
            flatPages.replaceSubrange(startIndex..., with: upcoming)
        }
        shuffleCount += 1
        // The next card has changed, so preload its preview instead
        focusPreviews()
    }

    /// Reloads recommendations from scratch and returns to the top of the feed.
    private func refresh() {
        guard reloadTask == nil else { return }
        isLoading = true
        feedGeneration += 1

        resizeTask?.cancel()
        resizeTask = nil
        isResizing = false
        hasRealigned = false
        isPagerScrolling = false
        topContentInset = 0
        currentIndex = 0
        nearestPage = 0
        scrollPosition = ScrollPosition(idType: FeedPage.ID.self, edge: .top)
        scrollState = FeedScrollState()

        loadMoreTask?.cancel()
        loadMoreTask = nil
        recommendationsBatch = nil
        flatPages = []
        queueFinishedCount = 0
        previews.reset()
        isError = false
        musicTokenRequestError = nil
        errorMessage = nil

        reloadTask = Task {
            defer {
                isLoading = false
                reloadTask = nil
            }
            await fetchMusic()
        }
    }

    /// Appends the next batch of recommendations when nearing the end of the feed.
    private func loadMoreIfNeeded() {
        guard !isLoading, loadMoreTask == nil,
              currentIndex >= filteredPages.count - loadMoreThreshold,
              let batch = recommendationsBatch, batch.hasNextBatch
        else { return }

        let generation = feedGeneration
        loadMoreTask = Task {
            defer {
                if generation == feedGeneration {
                    loadMoreTask = nil
                }
            }
            do {
                guard let nextBatch = try await batch.nextBatch(), !Task.isCancelled,
                      generation == feedGeneration else { return }
                recommendationsBatch = nextBatch

                // Skip items already in the feed
                let existingIDs = Set(flatPages.map(\.item.id))
                let newPages = flattenRecommendations(recommendations: nextBatch)
                    .filter { !existingIDs.contains($0.item.id) }
                print("Loaded \(newPages.count) more feed items")
                flatPages.append(contentsOf: newPages)
                // The next card may be one of the new items
                focusPreviews()
            } catch {
                guard !Task.isCancelled else { return }
                print("Failed to load more recommendations: \(error)")
            }
        }
    }

    private func fetchMusic() async {
        #if DEBUG
        // Development builds can load a canned feed instead (see SampleFeed)
        if SampleFeed.isEnabled {
            await loadFeed(startingWith: SampleFeed.screenshotItemID) { try SampleFeed.load() }
            return
        }
        #endif

        guard await MusicAuthorization.request() == .authorized else {
            isError = true
            errorMessage = String(localized: "Music access is required to load recommendations.")
            return
        }

        await loadFeed {
            var request = MusicPersonalRecommendationsRequest()
            // Further batches are loaded on demand by loadMoreIfNeeded()
            request.limit = 25
            request.offset = 0
            return try await request.response().recommendations
        }

        #if DEBUG
        if SampleFeed.shouldCapture {
            Task { await SampleFeed.capture() }
        }
        #endif
    }

    /// Loads recommendations from `source` into the feed, showing the loading and error states.
    private func loadFeed(
        startingWith itemID: String? = nil,
        from source: () async throws -> MusicItemCollection<MusicPersonalRecommendation>
    ) async {
        do {
            let recommendations = try await source()
            recommendationsBatch = recommendations
            var pages = flattenRecommendations(recommendations: recommendations)
            if let itemID, let index = pages.firstIndex(where: { $0.item.id.rawValue == itemID }) {
                let page = pages.remove(at: index)
                pages.insert(page, at: 0)
            }
            flatPages = pages
            previews.setEnabled(!previewMuted)
            focusPreviews()
        } catch let error as MusicTokenRequestError {
            isError = true
            musicTokenRequestError = error
        } catch {
            isError = true
            errorMessage = error.localizedDescription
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
