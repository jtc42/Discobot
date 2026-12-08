//
//  AlbumCardView.swift
//  Discobot
//
//  Created by Joel Collins on 19/03/2023.
//

import AVFoundation
import FluidGradient
import MusicKit
import SkeletonUI
import SwiftUI
import SwiftUIPageView

let cardCornerRadius = 30.0

struct FeedItemCardView: View {
    // MARK: - Environment

    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.displayScale) var displayScale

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

    /// Binding to the preview player progress
    @Binding public var previewProgress: Float

    /// Binding to the preview player item index
    @Binding public var previewIndex: Int

    // MARK: - Colours, UI etc

    private var cardCgColor: CGColor {
        return item.artwork?.backgroundColor ?? UIColor.systemGray6.cgColor
    }

    var cardColour: Color {
        return Color(cardCgColor)
    }

    var primaryTextColor: Color {
        return Color(item.artwork?.primaryTextColor ?? UIColor.black.cgColor)
    }

    var secondaryTextColor: Color {
        return Color(item.artwork?.tertiaryTextColor ?? UIColor.gray.cgColor)
    }

    private var backgroundGradientColors: [Color] {
        let colors: [UIColor] =
            [
                UIColor(cgColor: cardCgColor).shiftHSB(hueBy: 0.12, saturationBy: 0.2, brightnessBy: -0.1),
                UIColor(cgColor: cardCgColor).shiftHSB(hueBy: 0.05, saturationBy: -0.1, brightnessBy: 0.0),
                UIColor(cgColor: cardCgColor).shiftHSB(hueBy: -0.05, saturationBy: 0.1, brightnessBy: 0.0),
                UIColor(cgColor: cardCgColor).shiftHSB(hueBy: -0.12, saturationBy: 0.2, brightnessBy: 0.1),
            ]

        return colors.map { uiColor in
            Color(cgColor: uiColor.cgColor)
        }
    }

    // MARK: - Display state

    var isNearby: Bool {
        return pageIndex == currentIndex || pageIndex == currentIndex + 1 || pageIndex == currentIndex - 1
    }

    // MARK: - System music playback

    /// The state of the MusicKit player to use for Apple Music playback.
    @ObservedObject private var playerState = SystemMusicPlayer.shared.state

    /// `true` when the player is playing.
    private var isPlaying: Bool {
        return playerState.playbackStatus == .playing
    }

    /// `true` when this album is currently active (may be paused).
    private var nowPlayingThisAlbum: Bool {
        return nowPlayingID == item.id
    }

    /// `true` when this album is currently active  and playing
    private var isPlayingThisAlbum: Bool {
        return isPlaying && nowPlayingThisAlbum
    }

    /// A declaration of the Play/Pause button, and (if appropriate) the Join button, side by side.
    private var primaryButtons: some View {
        HStack {
            // Open in Apple Music button
            Button(action: {
                switch item {
                case .album(let album):
                    if let url = album.url {
                        UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    }
                case .playlist(let playlist):
                    if let url = playlist.url {
                        UIApplication.shared.open(url, options: [:], completionHandler: nil)
                    }
                case .station: break
                @unknown default: break
                }
            }) {
                HStack {
                    Image(systemName: "arrow.up.forward.app")
                    Text("Open")
                }
                .frame(maxWidth: .infinity, maxHeight: 18)
                .padding(8)
            }
            .buttonStyle(.glass)

            // Play button
            Button(action: handlePlayButtonSelected) {
                HStack {
                    Image(systemName: isPlayingThisAlbum ? "pause.fill" : "play.fill")
                    Text(isPlayingThisAlbum ? "Pause" : "Play")
                }
                .frame(maxWidth: .infinity, maxHeight: 18)
                .padding(8)
            }
            .buttonStyle(.glass)
            .animation(.easeInOut(duration: 0.1), value: isPlayingThisAlbum)
        }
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
            // Height of VStack is determined by it's children, and the height of the children
            // are in turn determined by the available height set by the frame of this view (measured by GeometryReader)
            VStack(alignment: .leading, spacing: 0.0) {
                // Get art size from the parent geometry multiplied by display scale.
                // (`UIScreen()` creates a detached screen with scale 1, giving low-res artwork.)
                let artSize = geometry.size.width * displayScale
                // Only render stuff inside the card if it's nearby
                if isNearby {
                    AsyncImage(
                        url: item.artwork?.url(width: Int(artSize), height: Int(artSize)),
                        content: { image in
                            image.resizable().aspectRatio(contentMode: .fit)
                        },
                        placeholder: {
                            Rectangle()
                                .fill(cardColour)
                                .frame(width: geometry.size.width, height: geometry.size.width)
                        }
                    )
                    .frame(width: geometry.size.width)
                    .background(cardColour)
                    .overlay(alignment: .topTrailing) {
                        Button(action: {
                            previewMuted = !previewMuted
                        }) {
                            Image(systemName: previewMuted ? "speaker.slash.fill" : "speaker.wave.1.fill")
                                .frame(width: 20, height: 20)
                                .padding(8)
                                .background(.black.opacity(0.5))
                                .foregroundColor(.white)
                                .clipShape(Circle())
                        }.glassEffect(.regular.interactive()).padding(12)
                    }

                    // Everything other than album art
                    ZStack {
                        // Only show gradient if page is in view
                        if !reduceMotion {
                            FluidGradient(blobs: self.backgroundGradientColors,
                                          // Faster animation if this card is active and the preview is unmuted
                                          speed: currentIndex == pageIndex && !previewMuted ? 0.4 : 0.1,
                                          blur: 0.85).ignoresSafeArea()
                        }

                        VStack(alignment: .leading, spacing: 16.0) {
                            // Preview progress
                            HStack {
                                // Current actual player progress
                                ProgressView(value: currentIndex == pageIndex ? previewProgress : 0.0, total: 1.0)
                                    .progressViewStyle(LinearProgressViewStyle())
                                    .tint(self.secondaryTextColor)
                                    .foregroundColor(.gray)
                                // Decorative skip forward bar
                                ProgressView(value: 0.0, total: 1.0)
                                    .progressViewStyle(LinearProgressViewStyle())
                                    .tint(self.secondaryTextColor)
                                    .foregroundColor(.gray)
                                    // Skip bar is smaller
                                    .frame(width: geometry.size.width / 8)
                                    // Pad the tap target
                                    .padding(.vertical, 16.0)
                                    // Make into a tappable content shape
                                    .contentShape(Rectangle())
                                    // Skip to next preview on tap
                                    .onTapGesture {
                                        PreviewPlayer.shared.player.advanceToNextItem()
                                    }
                            }

                            // Recommendation info
                            HStack {
                                VStack(alignment: .leading, spacing: 6.0) {
                                    if let recommendationTitle = recommendationTitle {
                                        Text(recommendationTitle)
                                            .font(Font.system(.caption))
                                    }
                                    if let recommendationReason = recommendationReason {
                                        Text(recommendationReason)
                                            .font(.system(.caption2))
                                    }
                                }.foregroundColor(self.secondaryTextColor)

                                Spacer()

                                VStack {
                                    switch item {
                                    case .album:
                                        Text("Album")
                                    case .playlist:
                                        Text("Playlist")
                                    case .station:
                                        Text("Station")
                                    @unknown default:
                                        Text("Unknown")
                                    }
                                }
                                .font(Font.system(.caption).bold())
                                .foregroundColor(self.secondaryTextColor)
                            }

                            // Item info
                            VStack(alignment: .leading, spacing: 8.0) {
                                Text(item.title)
                                    .font(Font.system(.headline))
                                Text(item.subtitle)
                                    .font(.system(.subheadline))
                            }
                            .foregroundColor(self.primaryTextColor)
                            .padding(.top, 8.0)

                            // Push all remaining content to the bottom of the available space
                            Spacer()

                        }.padding([.horizontal], 20.0)
                        VStack {
                            // Push primary buttons to bottom
                            Spacer()
                            primaryButtons.frame(maxWidth: .infinity, alignment: .center)
                        }.padding([.horizontal, .bottom], 20.0)
                    }
                    // Lock height as the difference between the artwork height and the full available height
                    .frame(width: geometry.size.width, height: geometry.size.height - geometry.size.width, alignment: .topLeading)
                    // Apply a gradient background to the bottom half of the card
                    .background(cardColour)
                }
            }
            .cornerRadius(cardCornerRadius)
            .overlay( /// Rounded border
                RoundedRectangle(cornerRadius: cardCornerRadius).stroke(Color(UIColor.systemGray4), lineWidth: 0.5)
            )
            .shadow(radius: 16.0)
        }
    }
}
