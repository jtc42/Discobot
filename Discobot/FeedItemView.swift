//
//  FeedItemView.swift
//  Discobot
//
//  Created by Joel Collins on 19/03/2023.
//

import AVFoundation
import MusicKit
import SwiftUI

struct FeedItemView: View {
    // MARK: - Environment

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    /// Incremented on taps, to trigger haptic feedback only for user actions (the mute and
    /// play states can also change on their own, e.g. auto-unmuting or playback ending)
    @State private var muteTapCount = 0
    @State private var playTapCount = 0
    @State private var skipTapCount = 0
    /// Width of the track progress view, used to split taps into back and forward regions
    @State private var trackProgressWidth: CGFloat = 0
    // MARK: - Initialisation

    /// Album object for this view instance
    var item: MusicPersonalRecommendation.Item
    /// Page index of this instance
    let pageIndex: Int

    /// Recommendation info
    let recommendationTitle: String?
    let recommendationReason: String?

    /// Binding to the parent view's currently active item ID
    @Binding public var nowPlayingID: MusicItemID?

    /// Binding to the parent view's currently in-view page index
    @Binding public var currentIndex: Int

    /// Binding to whether the preview is muted or not
    @Binding public var previewMuted: Bool

    /// Preview player progress. A plain value (not a binding) so that only the current card,
    /// which receives the live value, re-renders as playback progresses.
    let trackProgress: TrackProgress
    var isPreviewPlaying = false

    /// Move the feed to the next or previous card (used by VoiceOver actions)
    var onNextCard: () -> Void = {}
    var onPreviousCard: () -> Void = {}

    // MARK: - Colours, UI etc

    private var artworkPlaceholderColor: Color {
        guard let background = item.artwork?.backgroundColor else { return Color(uiColor: .systemGray6) }
        return Color(cgColor: background)
    }

    // MARK: - Display state

    /// How many pages either side of the current one render their content. The current index only
    /// updates once scrolling settles, so this reaches one card beyond the immediate neighbours: the
    /// card that scrolls into view while moving to a neighbour is then already drawn (with its
    /// artwork loading) instead of popping in afterwards. Audio is only preloaded for direct neighbours.
    private static let renderRadius = 2

    var isNearby: Bool {
        return abs(pageIndex - currentIndex) <= Self.renderRadius
    }

    // MARK: - System music playback

    /// The state of the MusicKit player to use for Apple Music playback.
    @ObservedObject private var playerState = SystemMusicPlayer.shared.state

    /// `true` when the player is playing.
    private var isPlaying: Bool {
        return playerState.playbackStatus == .playing
    }

    /// Display name for the kind of item
    private var itemTypeName: String {
        switch item {
        case .album: return "Album"
        case .playlist: return "Playlist"
        case .station: return "Station"
        @unknown default: return "Unknown"
        }
    }

    /// Everything the card says about the item, read by VoiceOver as one element
    private var accessibilitySummary: String {
        [item.title, item.subtitle, itemTypeName, recommendationTitle, recommendationReason]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// Extra text about the item, for pages with room to show it
    private var details: (summary: String?, description: String?) {
        var summaryParts: [String] = []
        var description: String?

        switch item {
        case .album(let album):
            // "Music" is on every album, so says nothing
            if let genre = album.genreNames.first(where: { $0 != "Music" }) {
                summaryParts.append(genre)
            }
            if let releaseDate = album.releaseDate {
                summaryParts.append(releaseDate.formatted(.dateTime.year()))
            }
            summaryParts.append(String(localized: "\(album.trackCount) tracks"))
            description = album.editorialNotes?.standard ?? album.editorialNotes?.short
        case .playlist(let playlist):
            // The curator is usually already shown as the subtitle
            if let curator = playlist.curatorName, curator != item.subtitle {
                summaryParts.append(curator)
            }
            if let modified = playlist.lastModifiedDate {
                summaryParts.append(String(localized: "Updated \(modified.formatted(.dateTime.month(.abbreviated).year()))"))
            }
            description = playlist.standardDescription ?? playlist.shortDescription
        case .station(let station):
            description = station.editorialNotes?.standard ?? station.editorialNotes?.short
        @unknown default:
            break
        }

        return (
            summaryParts.isEmpty ? nil : summaryParts.joined(separator: " · "),
            description.map(Self.plainText).flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    /// Editorial text can contain simple markup, which would otherwise show as literal tags.
    private static func plainText(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `true` when this card's preview is the one currently audible
    private var isPreviewAudible: Bool {
        !previewMuted && pageIndex == currentIndex
    }

    /// `true` when this album is currently active (may be paused).
    private var nowPlayingThisAlbum: Bool {
        return nowPlayingID == item.id
    }

    /// `true` when this album is currently active  and playing
    private var isPlayingThisAlbum: Bool {
        return isPlaying && nowPlayingThisAlbum
    }

    /// Apple Music URL for this item, if it has one
    private var appleMusicURL: URL? {
        switch item {
        case .album(let album):
            return album.url
        case .playlist(let playlist):
            return playlist.url
        case .station(let station):
            return station.url
        @unknown default:
            return nil
        }
    }

    /// Playback and Open actions share a glass container so their effects can interact.
    private func primaryButtons(palette: ArtworkPalette.Foreground) -> some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                // Open in Apple Music button, hidden if the item has no URL so Play fills the width
                if let url = appleMusicURL {
                    Button(action: {
                        UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    }) {
                        HStack {
                            Image(systemName: "arrow.up.forward.app")
                            Text("Open")
                        }
                        .frame(maxWidth: .infinity, minHeight: 18)
                        .padding(8)
                    }
                    .buttonStyle(.glass)
                }

                // Play button
                Button(action: {
                    playTapCount += 1
                    handlePlayButtonSelected()
                }) {
                    HStack {
                        Image(systemName: isPlayingThisAlbum ? "pause.fill" : "play.fill")
                            .contentTransition(.symbolEffect(.replace))
                            .symbolEffect(.bounce, value: playTapCount)
                        Text(isPlayingThisAlbum ? "Pause" : "Play")
                    }
                    .frame(maxWidth: .infinity, minHeight: 18)
                    .padding(8)
                    .foregroundStyle(palette.playLabel)
                }
                .buttonStyle(.glassProminent)
                .tint(palette.playFill)
                .animation(.easeInOut(duration: 0.1), value: isPlayingThisAlbum)
                .sensoryFeedback(.impact(weight: .medium), trigger: playTapCount)
            }
        }
    }

    /// A small glass badge with an animated waveform, shown while this item plays in Apple Music
    private var nowPlayingBadge: some View {
        Label("Now Playing", systemImage: "waveform")
            .symbolEffect(.variableColor.iterative, isActive: !reduceMotion)
            .font(.caption.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(height: 36)
            // Matches the mute button's tinted glass
            .glassEffect(.regular.tint(.black.opacity(0.25)), in: .capsule)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Now playing in Apple Music")
    }

    /// Stories-style track segments, or a live indicator for stations.
    @ViewBuilder
    private func previewProgressView(palette: ArtworkPalette.Foreground) -> some View {
        if case .station = item {
            HStack(spacing: 6) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .symbolEffect(.variableColor.iterative, isActive: isPreviewAudible && !reduceMotion)
                Text("Live")
            }
            .font(.caption.bold())
            .foregroundStyle(palette.secondary)
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .padding(.horizontal, ItemLayout.infoContentInset)
        } else {
            TrackProgressView(
                state: trackProgress,
                color: palette.primary,
                trackColor: palette.progressTrack,
                isPlaying: isPreviewAudible && isPreviewPlaying
            )
                .padding(.horizontal, ItemLayout.infoContentInset)
                // Keep the tap target wider than the visible progress segments.
                .padding(.vertical, 16)
                .contentShape(Rectangle())
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { trackProgressWidth = $0 }
                // Like Stories: tap the left third to go back, anywhere else to skip forward
                .onTapGesture { location in
                    if location.x < trackProgressWidth / 3 {
                        previousTrack()
                    } else {
                        skipTrack()
                    }
                }
                .accessibilityAction(named: "Previous track", previousTrack)
                .accessibilityAction(named: "Next track", skipTrack)
                // Only the current page can skip tracks
                .allowsHitTesting(pageIndex == currentIndex)
                .sensoryFeedback(.selection, trigger: skipTapCount)
        }
    }

    private func skipTrack() {
        skipTapCount += 1
        PreviewPlayer.shared.skipToNext()
    }

    /// Restarts the current track, or goes to the previous one if near its start
    private func previousTrack() {
        skipTapCount += 1
        PreviewPlayer.shared.skipToPrevious()
    }

    /// The action to perform when the user taps the Play/Pause button.
    private func handlePlayButtonSelected() {
        // If this album isn't actively playing
        if !isPlayingThisAlbum {
            // If this album isn't active
            if !nowPlayingThisAlbum {
                // Set this item as the queue and start playing
                switch item {
                case .album(let album):
                    SystemMusicPlayer.shared.queue = [album]
                case .playlist(let playlist):
                    SystemMusicPlayer.shared.queue = [playlist]
                case .station(let station):
                    SystemMusicPlayer.shared.queue = [station]
                @unknown default:
                    break
                }

                beginPlaying()
            } else { // If this album is active, but not playing right now
                // Resume
                Task {
                    do {
                        try await SystemMusicPlayer.shared.play()
                    } catch {
                        print("Failed to resume playing with error: \(error).")
                    }
                }
            }
        } else {
            SystemMusicPlayer.shared.pause()
        }
    }

    /// A convenience method for beginning music playback and setting the nowPlayingId.
    ///
    /// Call this instead of `MusicPlayer`’s `play()`
    /// method whenever the playback queue is reset.
    private func beginPlaying() {
        Task {
            do {
                // Try playing with the system music player
                try await SystemMusicPlayer.shared.play()
                // Mute previews now something is actually playing
                previewMuted = true
                // Update the shared state for which item is playing
                nowPlayingID = item.id
            } catch {
                print("Failed to prepare to play with error: \(error).")
            }
        }
    }

    // MARK: - View body

    var body: some View {
        GeometryReader { geometry in
            let layout = ItemLayout(size: geometry.size)

            Group {
                // Only render the page's content if it's nearby
                if isNearby {
                    let palette = ArtworkPalette(artwork: item.artwork, colorScheme: colorScheme).foreground
                    if layout.isHorizontal {
                        // Wide pages: artwork on the left, info alongside
                        HStack(spacing: ItemLayout.spacing) {
                            artworkView(side: layout.artworkSide, haloColor: palette.playFill)
                            infoPanel(showsDetails: layout.showsDetails, palette: palette)
                                .frame(width: layout.infoSize.width, height: layout.infoSize.height)
                        }
                    } else {
                        // Tall pages: artwork on top, info below
                        VStack(spacing: 0) {
                            artworkView(side: layout.artworkSide, haloColor: palette.playFill)
                            infoPanel(showsDetails: layout.showsDetails, palette: palette)
                                .frame(width: layout.infoSize.width, height: layout.infoSize.height)
                        }
                    }
                }
            }
            // Centred in the page, so any spare space is shared evenly around the content
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        // Pages have a fixed height, so cap text at the first accessibility size to keep content fitting
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Square artwork under a sheet of Liquid Glass, with the Now Playing badge and mute button overlaid.
    private func artworkView(side: CGFloat, haloColor: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: ItemLayout.artworkCornerRadius, style: .continuous)

        // Use MusicKit's ArtworkImage rather than AsyncImage: some artwork (e.g. personal
        // mixes like "Get Up Mix") uses URLs only MusicKit can load. It also handles
        // display scale and shows the artwork's background colour while loading.
        return Group {
            if let artwork = item.artwork {
                ArtworkImage(artwork, width: side, height: side)
            } else {
                Rectangle().fill(artworkPlaceholderColor)
            }
        }
        .frame(width: side, height: side)
        .background(artworkPlaceholderColor)
        #if DEBUG
        .overlay {
            if let image = SampleFeed.screenshotArtwork(for: item.id) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .onAppear(perform: SampleFeed.markScreenshotReady)
            }
        }
        #endif
        .clipShape(shape)
        // Decorative for VoiceOver: the page's text already names the item
        .accessibilityHidden(true)
        // Marks the item actively playing in Apple Music, so it's easy to find again.
        // Hidden once Apple Music pauses, e.g. when previews take the audio back.
        .overlay(alignment: .topLeading) {
            if isPlayingThisAlbum {
                nowPlayingBadge
                    .padding(12)
                    .transition(.scale(scale: 0.8, anchor: .topLeading).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0.3), value: isPlayingThisAlbum)
        // Bottom corner, as Apple's own playlist artwork puts its logo at the top
        .overlay(alignment: .bottomTrailing) {
            muteButton
                .padding(12)
        }
        // The artwork is the glass's content, so it stays sharp and edge to edge while picking up the
        // glass's edge highlights and flexing when touched. (Glass laid over the artwork instead
        // blurs the whole image.)
        .glassEffect(.clear.interactive(), in: shape)
        .background {
            ArtworkPlaybackHalo(
                shape: shape,
                color: haloColor,
                isPlaying: isPlayingThisAlbum || (isPreviewAudible && isPreviewPlaying),
                reduceMotion: reduceMotion
            )
        }
    }

    private var muteButton: some View {
        Button(action: {
            muteTapCount += 1
            previewMuted = !previewMuted
        }) {
            Image(systemName: previewMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                // Morph between muted and unmuted rather than swapping instantly
                .contentTransition(.symbolEffect(.replace))
                // Pulse the waves while this card's preview is audible
                .symbolEffect(.variableColor.iterative, isActive: isPreviewAudible && !reduceMotion)
                .animation(.default, value: previewMuted)
                .frame(width: 20, height: 20)
                .padding(8)
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        // A single glass circle, lightly darkened so the white icon stays legible on light artwork
        .glassEffect(.regular.tint(.black.opacity(0.25)).interactive(), in: .circle)
        .accessibilityLabel(previewMuted ? "Unmute previews" : "Mute previews")
        .sensoryFeedback(.impact(weight: .light), trigger: muteTapCount)
    }

    /// Progress and recommendation info at the top, buttons at the bottom, and the title and artist
    /// centred between them. Sized by `ItemLayout`.
    private func infoPanel(showsDetails: Bool, palette: ArtworkPalette.Foreground) -> some View {
        let details: (summary: String?, description: String?) = showsDetails ? details : (nil, nil)
        return VStack(alignment: .leading, spacing: 16.0) {
            // Preview progress
            previewProgressView(palette: palette)

            // Recommendation info
            HStack {
                // Just the group name, on one line, so the layout is consistent across cards
                if let recommendationTitle = recommendationTitle {
                    Text(recommendationTitle)
                        .font(Font.system(.caption))
                        .lineLimit(1)
                        .foregroundStyle(palette.secondary)
                }

                Spacer()

                Text(itemTypeName)
                    .font(Font.system(.caption).bold())
                    .foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, ItemLayout.infoContentInset)
            // Read as part of the item summary below
            .accessibilityHidden(true)

            // Centre the item info between the header and the buttons
            Spacer(minLength: 8.0)

            // Item info
            VStack(alignment: .leading, spacing: 8.0) {
                Text(item.title)
                    .font(Font.system(.headline))
                    .lineLimit(2)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.system(.subheadline))
                        .lineLimit(2)
                        .foregroundStyle(palette.secondary)
                }
                // Only on pages with plenty of room, so smaller layouts stay as they are
                if let summary = details.summary {
                    Text(summary)
                        .font(.caption)
                        .lineLimit(1)
                        .foregroundStyle(palette.secondary)
                        .padding(.top, 4.0)
                }
                if let description = details.description {
                    Text(description)
                        .font(.footnote)
                        .lineLimit(3)
                        .foregroundStyle(palette.secondary)
                }
            }
            // Long names are cut off with a trailing ellipsis (SwiftUI's default truncation),
            // and large text sizes may shrink slightly to fit the fixed-height page
            .minimumScaleFactor(0.8)
            .foregroundStyle(palette.primary)
            .padding(.horizontal, ItemLayout.infoContentInset)
            // One VoiceOver element for the whole item's description, with page navigation
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilitySummary)
            .accessibilityAction(named: "Next card", onNextCard)
            .accessibilityAction(named: "Previous card", onPreviousCard)

            Spacer(minLength: 0)

            primaryButtons(palette: palette)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ArtworkPlaybackHalo: View {
    let shape: RoundedRectangle
    let color: Color
    let isPlaying: Bool
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            if isPlaying {
                if reduceMotion {
                    glow.opacity(0.14)
                } else {
                    glow.phaseAnimator([false, true]) { content, expanded in
                        content
                            .scaleEffect(expanded ? 1.025 : 1.005)
                            .opacity(expanded ? 0.18 : 0.10)
                    } animation: { _ in
                        .easeInOut(duration: 3.5)
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: isPlaying)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var glow: some View {
        shape.fill(color)
            .blur(radius: 8)
    }
}

/// How a page arranges its artwork and info for the space it's given. Decided purely from the
/// page's own size (not the device or orientation), so pages adapt to any window size.
private struct ItemLayout {
    /// Minimum space around the content
    static let margin: CGFloat = 20
    /// Space between the artwork and the info when side by side
    static let spacing: CGFloat = 32
    /// Height the info panel needs (progress, text, buttons)
    static let minInfoHeight: CGFloat = 260
    /// Tallest the info panel grows, so it stays together when there's lots of space
    static let maxInfoHeight: CGFloat = 360
    /// Narrowest the info panel gets below the artwork, so text doesn't wrap early on short windows
    static let minInfoWidth: CGFloat = 340
    /// Widest the info panel gets beside the artwork
    static let maxInfoWidth: CGFloat = 480
    /// Page height at which the side-by-side layout has room for the item's description as well,
    /// without anything feeling cramped
    static let detailsMinHeight: CGFloat = 520
    /// Height of the info panel when it shows the description
    static let detailsInfoHeight: CGFloat = 440
    /// Largest the artwork gets, so big windows get well-proportioned content rather than huge art
    static let maxArtworkSide: CGFloat = 600
    static let artworkCornerRadius: CGFloat = 24
    /// Align the text and progress optically with the rounded artwork and buttons.
    static let infoContentInset: CGFloat = 6

    /// Artwork beside the info (wide pages) rather than above it
    let isHorizontal: Bool
    /// Side length of the square artwork
    let artworkSide: CGFloat
    let infoSize: CGSize
    /// Whether there's room for extra text about the item (its description) in the info panel
    let showsDetails: Bool

    init(size: CGSize) {
        let width = max(size.width - Self.margin * 2, 0)
        let height = max(size.height - Self.margin * 2, 0)

        // Largest artwork each arrangement allows while leaving room for the info
        let stackedArtworkSide = min(width, Self.maxArtworkSide, height - Self.minInfoHeight)
        let sideBySideArtworkSide = min(height, Self.maxArtworkSide, width - Self.minInfoWidth - Self.spacing)

        if sideBySideArtworkSide >= stackedArtworkSide {
            // Wide (landscape, or nearly square like an unfolded iPhone Duo): artwork on the left
            // makes better use of the width, with the info alongside matching its height
            isHorizontal = true
            artworkSide = max(sideBySideArtworkSide, 0)
            showsDetails = height >= Self.detailsMinHeight
            infoSize = CGSize(
                width: min(width - artworkSide - Self.spacing, Self.maxInfoWidth),
                height: min(height, max(artworkSide, showsDetails ? Self.detailsInfoHeight : Self.minInfoHeight))
            )
        } else {
            // Tall: artwork as wide as the page allows while leaving room for the info below
            isHorizontal = false
            artworkSide = max(stackedArtworkSide, 0)
            // Stacked pages are as tall as the phone allows, and stay compact
            showsDetails = false
            infoSize = CGSize(
                width: min(width, max(artworkSide, Self.minInfoWidth)),
                height: min(height - artworkSide, Self.maxInfoHeight)
            )
        }
    }
}

#if DEBUG
/// A sample feed item on its background, for checking the layout at different window sizes
private struct SampleItemPreview: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var scroll = FeedScrollState()
    @State private var nowPlayingID: MusicItemID?
    @State private var currentIndex = 0
    @State private var previewMuted = true

    var body: some View {
        if let page = try? SampleFeed.load().first, let item = page.items.first {
            FeedItemView(
                item: item,
                pageIndex: 0,
                recommendationTitle: page.title,
                recommendationReason: page.reason,
                nowPlayingID: $nowPlayingID,
                currentIndex: $currentIndex,
                previewMuted: $previewMuted,
                trackProgress: TrackProgress(count: 8)
            )
            .background {
                FeedBackgroundView(
                    palettes: [ArtworkPalette(artwork: item.artwork, colorScheme: colorScheme).background],
                    scroll: scroll,
                    speed: 0.1
                )
            }
        }
    }
}

#Preview("Unfolded", traits: .fixedLayout(width: 760, height: 640)) {
    SampleItemPreview()
}

#Preview("Landscape", traits: .fixedLayout(width: 790, height: 330)) {
    SampleItemPreview()
}

#Preview("Portrait Light", traits: .fixedLayout(width: 402, height: 680)) {
    SampleItemPreview()
        .preferredColorScheme(.light)
}

#Preview("Portrait Dark", traits: .fixedLayout(width: 402, height: 680)) {
    SampleItemPreview()
        .preferredColorScheme(.dark)
}
#endif
